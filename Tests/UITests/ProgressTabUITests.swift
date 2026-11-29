import XCTest

/// TKL-1100 (TKL-1089 design): Progress has one row of tabs, the goals as a deck with Your week under it, Wins without a
/// counter, History's workouts on the first screen, and the weekly review's Lifter Pro row.
/// Screenshots go to build/screens/progress-*-<appearance>[-xl].png. `APPEARANCE=dark` names the dark run (set the
/// simulator's appearance with `xcrun simctl ui <device> appearance dark` first); `TEXT=xl` runs at accessibility XL.
/// Scheme `ReviewDemo`.
final class ProgressTabUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private var appearance: String { ProcessInfo.processInfo.environment["APPEARANCE"] ?? "light" }
    private var xl: Bool { ProcessInfo.processInfo.environment["TEXT"] == "xl" }
    private let note = "Knee sore on squats. Stopped the last set at 3."

    @MainActor func testProgressMatchesTheDesign() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-uiTesting", "YES", "-role", "solo", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
                                "-units", try units()]
        if xl { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"] }
        app.launch()

        let progress = app.tabBars.buttons["Progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 30), "No Progress tab")
        progress.tap()

        // Goals: one row of tabs, no Overview chip; the goals are cards with Your week under them.
        XCTAssertTrue(app.buttons["Goals"].firstMatch.waitForExistence(timeout: 10), "No Goals tab")
        XCTAssertFalse(app.buttons["Overview"].exists, "Goals still has the chip row's Overview")
        let week = app.buttons["progress.yourWeek"]
        XCTAssertTrue(week.waitForExistence(timeout: 10), "Goals has no Your week row")
        save("progress-goals")

        // Your week opens the weekly review; a free lifter sees the written review as Lifter Pro's.
        reveal(week, in: app)
        week.tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "A written review of this week")).firstMatch
        if row.waitForExistence(timeout: 10) {
            XCTAssertTrue(row.label.contains("Lifter Pro"), "The review's Pro row doesn't name Lifter Pro")
        }
        XCTAssertFalse(app.staticTexts["Your coach's take on this week"].exists, "The review still sells a coach's take")
        save("progress-review")
        app.buttons["Done"].firstMatch.tap()

        // Wins: no counter.
        app.buttons["Wins"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'WEEK' OR label == 'EARLIER' OR label == 'No wins yet'")).firstMatch
            .waitForExistence(timeout: 10), "Wins shows neither wins nor its empty state")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'so far'")).firstMatch.exists, "Wins still counts \"so far\"")
        let first = app.buttons.matching(NSPredicate(format: "label CONTAINS 'lb' OR label CONTAINS 'week'")).firstMatch
        if first.exists && first.isHittable { first.tap() }
        save("progress-wins")

        // History: the workouts start on the first screen, a note quoted in its row.
        app.buttons["History"].firstMatch.tap()
        let heading = app.staticTexts["WORKOUTS"]
        XCTAssertTrue(heading.waitForExistence(timeout: 10), "History has no Workouts list")
        if !xl { XCTAssertTrue(heading.isHittable, "History's workouts start below the fold") }
        let quoted = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", note)).firstMatch
        XCTAssertTrue(quoted.waitForExistence(timeout: 5), "History doesn't show the workout's note")
        save("progress-history")
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<6 where !element.isHittable { app.swipeUp() }
    }

    /// progress-units.json with a note on Oct 14's workout.
    private func units() throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appending(path: "Fixtures/progress-units.json"))
        var units = try XCTUnwrap((try JSONSerialization.jsonObject(with: data) as? [String: Any])?["units"] as? [String: Any])
        units["log#2026-10-14"] = (units["log#2026-10-14"] as! [[String: Any]]).map { row in
            var row = row
            if row["kind"] as? String == "workout" && row["template"] == nil { row["note"] = note }
            return row
        }
        let url = FileManager.default.temporaryDirectory.appending(path: "progress-tab-units.json")
        try JSONSerialization.data(withJSONObject: units).write(to: url)
        return url.path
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
