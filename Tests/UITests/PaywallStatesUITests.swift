import XCTest

/// TKL-1099: every state of the one paywall system, light and dark, beside TKL-1089's prototype
/// (https://tkl-prototypes.vercel.app/tkl-1089-pro-c48fccbf/). Screenshots land in build/screens/paywall-*.png.
/// Run with the ReviewDemo scheme (it carries AICoach.storekit, so prices load): `-only-testing:AICoachUITests/PaywallStatesUITests`.
final class PaywallStatesUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor func testLifterAndCoachInDark() throws {
        for plan in ["lifter", "coach"] {
            let app = launch(["-paywall", plan, "-trialEligible", "YES", "-appearance", "dark"])
            XCTAssertTrue(app.buttons["paywall.yearly"].waitForExistence(timeout: 30))
            XCTAssertTrue(app.buttons["paywall.buy"].isEnabled)
            save(app, "paywall-\(plan)-dark")
        }
    }

    /// Not trial-eligible: "Welcome back", no trial, the price on the button.
    @MainActor func testLapsedLifter() throws {
        let app = launch(["-paywall", "lifter", "-trialEligible", "NO"])
        XCTAssertTrue(app.buttons["paywall.yearly"].waitForExistence(timeout: 30))
        XCTAssertEqual(app.staticTexts["paywall.headline"].label, "Welcome back.")
        // Signed out here, so the button asks to sign in (the prototype's Empty state); no option offers the trial.
        XCTAssertFalse(app.buttons["paywall.yearly"].label.contains("free"))
        XCTAssertFalse(app.buttons["paywall.monthly"].label.contains("free"))
        XCTAssertFalse(app.descendants(matching: .any)["paywall.timeline"].exists)
        save(app, "paywall-lifter-lapsed")
    }

    /// With the plan: a status page, not the sales page.
    @MainActor func testSubscribed() throws {
        let lifter = launch(["-paywall", "lifter", "-pro", "YES"])
        XCTAssertTrue(lifter.staticTexts["paywall.status"].waitForExistence(timeout: 15))
        XCTAssertTrue(lifter.descendants(matching: .any)["paywall.redos"].exists)
        XCTAssertTrue(lifter.descendants(matching: .any)["paywall.connect"].exists)
        XCTAssertFalse(lifter.buttons["paywall.buy"].exists)
        save(lifter, "paywall-lifter-active")
        let coach = launch(["-paywall", "coach", "-coachPro", "YES"])
        XCTAssertTrue(coach.staticTexts["paywall.status"].waitForExistence(timeout: 15))
        XCTAssertTrue(coach.descendants(matching: .any)["paywall.connect"].exists)
        save(coach, "paywall-coach-active")
    }

    /// TKL-1099 verify: auto-renew off says nothing is charged; no pending reminder (permission declined) promises none.
    @MainActor func testTrialStatusSaysOnlyWhatsTrue() throws {
        let off = launch(["-paywall", "lifter", "-pro", "YES", "-trialDaysLeft", "5", "-autoRenews", "NO"])
        let offStatus = off.staticTexts["paywall.status"]
        XCTAssertTrue(offStatus.waitForExistence(timeout: 15))
        XCTAssertTrue(offStatus.label.contains("Auto-renew is off, so nothing is charged."), offStatus.label)
        XCTAssertFalse(offStatus.label.contains("Then"), offStatus.label)
        XCTAssertFalse(offStatus.label.contains("remind"), offStatus.label)
        save(off, "paywall-lifter-autorenew-off")
        let on = launch(["-paywall", "lifter", "-pro", "YES", "-trialDaysLeft", "5", "-autoRenews", "YES"])
        let onStatus = on.staticTexts["paywall.status"]
        XCTAssertTrue(onStatus.waitForExistence(timeout: 15))
        XCTAssertTrue(onStatus.label.hasPrefix("Free trial · ends"), onStatus.label)
        // Nothing was scheduled in this run (no permission asked or given), so no reminder is promised.
        XCTAssertFalse(onStatus.label.contains("remind"), onStatus.label)
        save(on, "paywall-lifter-trial")
    }

    /// First launch: freemium's plan is ready and free; hard mode keeps its copy and no way past.
    @MainActor func testFirstLaunch() throws {
        let free = launch(["-paywall", "start", "-monetization", "freemium", "-trialEligible", "YES"])
        XCTAssertTrue(free.buttons["paywall.yearly"].waitForExistence(timeout: 30))
        XCTAssertEqual(free.staticTexts["paywall.headline"].label, "Sam, your plan is ready.")
        XCTAssertEqual(free.buttons["paywall.notNow"].label, "Start with the free plan")
        save(free, "paywall-start-freemium")
        let hard = launch(["-paywall", "start", "-monetization", "hard", "-trialEligible", "YES"])
        XCTAssertTrue(hard.buttons["paywall.yearly"].waitForExistence(timeout: 30))
        XCTAssertEqual(hard.staticTexts["paywall.headline"].label, "Sam, unlock your plan")
        XCTAssertFalse(hard.buttons["paywall.notNow"].exists)
        save(hard, "paywall-start-hard")
    }

    @MainActor private func launch(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += arguments + ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.terminate()
        app.launch()
        for owner in [app, XCUIApplication(bundleIdentifier: "com.apple.springboard")] {
            let cancel = owner.alerts.buttons["Cancel"]
            if cancel.waitForExistence(timeout: 1) { cancel.tap() }
        }
        return app
    }

    @MainActor private func save(_ app: XCUIApplication, _ name: String) {
        sleep(1)
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appending(path: "build/screens/\(name).png")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: url)
    }
}
