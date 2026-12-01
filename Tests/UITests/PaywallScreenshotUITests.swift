import XCTest

/// FIT-386, FIT-437: the paywall review screenshots, one per plan, saved where `npm run release` uploads them from
/// (appstore/subscriptions.json: appstore/screenshots/lifter-pro.png and coach-pro.png). `-paywall lifter|coach`
/// (Debug) opens that plan's paywall alone. Each is checked for what App Review looks for (guideline 3.1.2): both
/// prices, the renewal terms, Restore Purchases, and the terms and privacy links.
/// TKL-772: run through `npm run paywall-shots`, which pins the status bar (9:41, full bars) around this test. The
/// test itself starts from the Home Screen and fails if the status bar shows a "◀ App" link back to another app.
final class PaywallScreenshotUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor func testLifterProPaywall() throws { try capture("lifter", to: "lifter-pro.png") }

    @MainActor func testCoachProPaywall() throws { try capture("coach", to: "coach-pro.png") }

    @MainActor
    private func capture(_ plan: String, to name: String) throws {
        let app = XCUIApplication()
        app.launchArguments += ["-paywall", plan, "-trialEligible", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        // An app opened from another app shows that app's name as a back link in the status bar. Terminating and
        // launching from the Home Screen starts a fresh scene with none.
        app.terminate()
        XCUIDevice.shared.press(.home)
        app.launch()

        // The App Store's products, with their prices, once loaded.
        // TKL-1099: both plans share one picker (yearly with its saving, monthly) and a pinned buy button.
        XCTAssertTrue(app.buttons["paywall.yearly"].waitForExistence(timeout: 30), "The \(plan) paywall's products didn't load.")
        XCTAssertTrue(app.buttons["paywall.monthly"].exists)
        XCTAssertTrue(app.buttons["paywall.buy"].isEnabled)
        XCTAssertTrue(app.staticTexts["paywall.headline"].exists)
        if plan == "lifter" {
            XCTAssertTrue(app.buttons["paywall.yearly"].label.contains("14 days free"))
            XCTAssertTrue(app.descendants(matching: .any)["paywall.timeline"].exists)
        }
        XCTAssertTrue(app.staticTexts["paywall.terms.renewal"].exists)
        XCTAssertTrue(app.staticTexts[plan == "lifter" ? "Lifter Pro" : "Coach Pro"].exists)
        XCTAssertTrue(app.buttons["paywall.restore"].exists)
        XCTAssertTrue(app.buttons["paywall.terms"].exists || app.links["paywall.terms"].exists)
        XCTAssertTrue(app.buttons["paywall.privacy"].exists || app.links["paywall.privacy"].exists)

        // A simulator with no sandbox Apple Account gets the App Store's own sign-in over the app (it's StoreKit's,
        // in its own process); the screenshot is of the paywall, so it's dismissed.
        for owner in [app, XCUIApplication(bundleIdentifier: "com.apple.springboard")] {
            let cancel = owner.alerts.buttons["Cancel"]
            if cancel.waitForExistence(timeout: 2) { cancel.tap() }
        }
        XCTAssertFalse(app.alerts.firstMatch.waitForExistence(timeout: 1))
        // TKL-1099: the proof card leads, so scroll to where both prices, the renewal terms and the links are on
        // screen together with the pinned buy button: that's what App Review needs to see.
        for _ in 0..<3 where !app.buttons["paywall.restore"].isHittable { app.swipeUp() }
        XCTAssertTrue(app.buttons["paywall.yearly"].isHittable, "The prices aren't on screen in the \(plan) screenshot.")
        XCTAssertTrue(app.buttons["paywall.monthly"].isHittable)
        XCTAssertTrue(app.buttons["paywall.restore"].isHittable)
        sleep(1)
        XCTAssertFalse(app.statusBars.buttons["breadcrumb"].exists, "The status bar shows a link back to another app.")

        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        // The simulator shares the Mac's disk, so the file lands in the repo for the release command.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appending(path: "appstore/screenshots/\(name)")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try shot.pngRepresentation.write(to: url)
    }
}
