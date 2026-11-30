import XCTest

/// TKL-1100 (TKL-1089 design): the coach's roster in "Needs you" and "On track" sections with Coach Pro at its foot
/// and no tab bar, and a client without the initials bubble, a change action that names its day, a rest day's Add a
/// session and Copy a day, and "Plan <client>'s next week from Claude" opening Coach Pro's paywall.
/// Screenshots go to build/screens/coach-*-<appearance>[-xl].png. `APPEARANCE=dark` names the dark run (set the
/// simulator's appearance with `xcrun simctl ui <device> appearance dark` first); `TEXT=xl` runs at accessibility XL.
/// Scheme `ReviewDemo`.
final class CoachScreensUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private var appearance: String { ProcessInfo.processInfo.environment["APPEARANCE"] ?? "light" }
    private var xl: Bool { ProcessInfo.processInfo.environment["TEXT"] == "xl" }

    @MainActor func testCoachScreensMatchTheDesign() {
        let app = XCUIApplication()
        app.launchArguments += ["-uiTesting", "YES", "-role", "coach", "-sampleClients", "YES",
                                "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if xl { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"] }
        app.launch()

        // Roster: sections, no filter, no lone tab bar.
        XCTAssertTrue(app.navigationBars["Clients"].waitForExistence(timeout: 30), "Clients did not open")
        let needs = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH[c] %@", "Needs you · ")).firstMatch
        XCTAssertTrue(needs.waitForExistence(timeout: 10), "The roster has no Needs you section")
        XCTAssertFalse(app.segmentedControls.firstMatch.exists, "The roster still has the All | Needs You filter")
        XCTAssertFalse(app.tabBars.firstMatch.exists, "Coach mode shows a tab bar with one tab")
        save("coach-roster")
        let pro = app.buttons["coach.rosterPro"]
        reveal(pro, in: app)
        XCTAssertTrue(pro.exists, "The roster has no Coach Pro row")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH[c] %@", "On track · ")).firstMatch.exists,
                      "The roster has no On track section")
        save("coach-roster-foot")

        // Client: the note card's action names its day; the Claude row sells Coach Pro.
        app.swipeDown(); app.swipeDown(); app.swipeDown()
        let mike = app.buttons["coach.client.Mike Torres"]
        XCTAssertTrue(mike.waitForExistence(timeout: 10))
        mike.tap()
        let bar = app.navigationBars["Mike Torres"]
        XCTAssertTrue(bar.waitForExistence(timeout: 10), "Mike's screen did not open")
        // The name starts large under the bar (a nav subtitle would pin it inline) and the week's summary is in the page.
        XCTAssertTrue(app.staticTexts["coach.client.summary"].waitForExistence(timeout: 5), "The week's summary is missing")
        let restingTitle = titleHeight("Mike Torres", in: app)
        XCTAssertGreaterThan(restingTitle, 30, "The name doesn't start large (title text \(restingTitle) pt tall)")
        let change = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Change ' AND label ENDSWITH 'session'")).firstMatch
        XCTAssertTrue(change.waitForExistence(timeout: 5), "The note card has no change action")
        XCTAssertFalse(change.label.contains("today") || change.label.contains("tomorrow"), "The change action doesn't name its day: \(change.label)")
        save("coach-client")
        // A rest day from today on: Add a session and Copy a day.
        dayButton(Self.restOffset, in: app).tap()
        XCTAssertTrue(app.staticTexts["Rest day"].waitForExistence(timeout: 5), "That day isn't a rest day")
        XCTAssertTrue(app.buttons["coach.addSession"].exists, "A rest day has no Add a session")
        XCTAssertTrue(app.buttons["coach.copyDay"].exists, "A rest day has no Copy a day")
        save("coach-rest-day")

        // The Claude row sells Coach Pro.
        let claude = app.buttons["coach.planFromClaude"]
        reveal(claude, in: app)
        XCTAssertTrue(claude.label.contains("Plan Mike’s next week from Claude"), claude.label)
        XCTAssertTrue(claude.label.contains("Coach Pro"), "The Claude row has no Coach Pro pill")

        // The client's name moves into the bar as a long day scrolls (a rest day fits the screen, so it can't scroll;
        // a swipe down would close the zoomed screen).
        dayButton(0, in: app).tap()
        XCTAssertTrue(app.staticTexts["Today"].waitForExistence(timeout: 5), "Today's session did not open")
        app.swipeUp()
        let scrolledTitle = titleHeight("Mike Torres", in: app)
        XCTAssertLessThan(scrolledTitle, restingTitle - 10,
                          "The name didn't move into the bar (title text \(restingTitle) → \(scrolledTitle) pt)")
        save("coach-client-scrolled")
        reveal(claude, in: app)

        // The Claude row opens Coach Pro's paywall for a coach without it.
        claude.tap()
        XCTAssertTrue(app.otherElements["paywall.coach"].waitForExistence(timeout: 10)
                      || app.descendants(matching: .any)["paywall.coach"].waitForExistence(timeout: 2), "Coach Pro's paywall did not open")
    }

    /// Mike's sample plan has sessions two days ago and today; the day after today is a rest day.
    private static let restOffset = 1

    @MainActor private func dayButton(_ offset: Int, in app: XCUIApplication) -> XCUIElement {
        let date = Calendar.current.date(byAdding: .day, value: offset, to: .now)!
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        let button = app.buttons[String(format: "coach.day.%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)]
        if !button.exists {
            app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'coach.day.'")).element(boundBy: 3).swipeLeft()
        }
        XCTAssertTrue(button.waitForExistence(timeout: 5))
        return button
    }

    /// The tallest on-screen text with this label: a large title is ~41 pt tall, the inline title in the bar ~20 pt.
    @MainActor private func titleHeight(_ label: String, in app: XCUIApplication) -> CGFloat {
        let window = app.windows.firstMatch.frame
        return app.staticTexts.matching(NSPredicate(format: "label == %@", label)).allElementsBoundByIndex
            .map(\.frame).filter { $0.minY >= window.minY && $0.maxY <= window.maxY && $0.height > 0 }
            .map(\.height).max() ?? 0
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<10 where !element.isHittable { app.swipeUp() }
    }

    @MainActor private func save(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let file = "\(name)-\(appearance)\(xl ? "-xl" : "").png"
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = file
        attachment.lifetime = .keepAlways
        add(attachment)
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let folder = root.appending(path: "build/screens")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: folder.appending(path: file))
    }
}
