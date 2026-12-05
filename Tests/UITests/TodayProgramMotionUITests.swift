import XCTest

/// TKL-935: Motion pass 2 — Today, Program and shared editing on the real app and store.
/// Captures comparison screenshots against the approved Today & Program prototype when TEST_RUNNER_SHOT_DIR is set.
/// Run: `xcodebuild -scheme ReviewDemo -only-testing:AICoachUITests/TodayProgramMotionUITests test`.
final class TodayProgramMotionUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor func testTodayStripCheckOffMoveAndRest() {
        let appearance = ProcessInfo.processInfo.environment["TEST_RUNNER_APPEARANCE"] ?? "light"
        let outDir = ProcessInfo.processInfo.environment["TEST_RUNNER_SHOT_DIR"]
        launch("-role", "soloPro")

        let checkOff = app.buttons["Check off as done"].firstMatch
        XCTAssertTrue(checkOff.waitForExistence(timeout: 25), "Today has no session")
        Thread.sleep(forTimeInterval: 0.4)
        saveShot("strip-\(appearance)", to: outDir)

        // Check off a lift: circle fills, check draws, Save bar slides up and count rolls on a second check.
        checkOff.tap()
        let saveBar = app.buttons["today.save"]
        XCTAssertTrue(saveBar.waitForExistence(timeout: 5), "Save bar did not slide up")
        Thread.sleep(forTimeInterval: 0.35)
        saveShot("check-\(appearance)", to: outDir)

        let secondCheck = app.buttons["Check off as done"].firstMatch
        if secondCheck.exists {
            secondCheck.tap()
            Thread.sleep(forTimeInterval: 0.25)
        }
        // Uncheck both so More menu is reachable.
        while app.buttons["Done"].firstMatch.exists {
            app.buttons["Done"].firstMatch.tap()
            Thread.sleep(forTimeInterval: 0.15)
        }

        // Open MoveSheet from More menu and preview moving to another day.
        let more = app.buttons["More"]
        if more.waitForExistence(timeout: 5) {
            more.tap()
            let moveItem = app.buttons["Move to Another Day"]
            if moveItem.waitForExistence(timeout: 5) {
                moveItem.tap()
                let title = app.staticTexts["Move to another day"]
                XCTAssertTrue(title.waitForExistence(timeout: 5), "MoveSheet did not open")
                let targetDay = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'move.day.'")).allElementsBoundByIndex.first { $0.isEnabled }
                if let targetDay {
                    targetDay.tap()
                    Thread.sleep(forTimeInterval: 0.45)
                }
                saveShot("move-\(appearance)", to: outDir)
                app.swipeDown()
                Thread.sleep(forTimeInterval: 0.35)
            }
        }

        // Page to another day (rest day or next day) so the strip ink circle and day name push play.
        let otherDays = app.buttons.matching(identifier: "today.otherDay")
        for i in 0..<otherDays.count {
            let candidate = otherDays.element(boundBy: i)
            if candidate.isHittable {
                candidate.tap()
                Thread.sleep(forTimeInterval: 0.45)
                if app.staticTexts["Rest day"].exists {
                    saveShot("rest-\(appearance)", to: outDir)
                    break
                }
            }
        }
        if !app.staticTexts["Rest day"].exists {
            saveShot("rest-\(appearance)", to: outDir)
        }
    }

    @MainActor func testProgramBarsScrubWholeProgramAndPin() {
        let appearance = ProcessInfo.processInfo.environment["TEST_RUNNER_APPEARANCE"] ?? "light"
        let outDir = ProcessInfo.processInfo.environment["TEST_RUNNER_SHOT_DIR"]
        launch("-role", "soloPro")

        let programTab = app.tabBars.buttons["Program"]
        XCTAssertTrue(programTab.waitForExistence(timeout: 25))
        programTab.tap()
        Thread.sleep(forTimeInterval: 0.7)
        saveShot("bars-\(appearance)", to: outDir)

        // Pin / unpin bounce on a session row.
        let pin = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pin ' OR label BEGINSWITH 'Unpin '")).firstMatch
        if pin.waitForExistence(timeout: 5) {
            pin.tap()
            Thread.sleep(forTimeInterval: 0.35)
            pin.tap()
            Thread.sleep(forTimeInterval: 0.25)
        }

        // Open WholeProgramSheet via zoom and tap a week to dismiss back into its bar.
        let whole = app.buttons["Whole program"]
        if whole.waitForExistence(timeout: 5) {
            whole.tap()
            XCTAssertTrue(app.navigationBars["Your program"].waitForExistence(timeout: 5))
            let week2 = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Week 2' OR label CONTAINS '2  '")).firstMatch
            if week2.waitForExistence(timeout: 3) {
                week2.tap()
            } else {
                app.navigationBars.buttons["Done"].tap()
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
    }

    @MainActor func testSharedEditorExpandStepAddRemoveAndUndo() {
        let appearance = ProcessInfo.processInfo.environment["TEST_RUNNER_APPEARANCE"] ?? "light"
        let outDir = ProcessInfo.processInfo.environment["TEST_RUNNER_SHOT_DIR"]
        launch("-role", "soloPro")

        let lifts = app.buttons.matching(identifier: "session.lift")
        XCTAssertTrue(lifts.firstMatch.waitForExistence(timeout: 25))
        let liftCountBefore = lifts.count

        // Expand first lift in place into BlockEditor.
        let firstLift = lifts.element(boundBy: 0)
        let firstLiftName = firstLift.label
        firstLift.tap()
        let firstLoad = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'set.0.1.load'")).firstMatch
        XCTAssertTrue(firstLoad.waitForExistence(timeout: 5), "BlockEditor did not expand")
        Thread.sleep(forTimeInterval: 0.45)
        saveShot("edit-\(appearance)", to: outDir)

        // Tap weight cell → SetStepper rolls up, +5, Done.
        firstLoad.tap()
        let plus = app.buttons["stepper.plus"]
        XCTAssertTrue(plus.waitForExistence(timeout: 5))
        plus.tap()
        app.buttons["stepper.done"].tap()
        Thread.sleep(forTimeInterval: 0.3)

        // + Set grows from the row above.
        app.buttons["session.addSet"].tap()
        Thread.sleep(forTimeInterval: 0.3)

        // Remove lift and tap Undo in the draining toast.
        app.buttons["session.more"].tap()
        let remove = app.buttons["Remove \(firstLiftName)"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        remove.tap()
        Thread.sleep(forTimeInterval: 0.45)
        XCTAssertLessThan(lifts.count, liftCountBefore)

        let undo = app.buttons["Undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 4), "Draining Undo toast did not appear")
        undo.tap()
        Thread.sleep(forTimeInterval: 0.45)
        XCTAssertEqual(lifts.count, liftCountBefore, "Undo did not restore the removed lift")
    }

    @MainActor private func launch(_ extra: String...) {
        app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + extra
        app.launch()
    }

    @MainActor private func saveShot(_ name: String, to dir: String?) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let dir {
            let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? shot.pngRepresentation.write(to: url)
        }
    }
}
