import StoreKitTest
import XCTest

/// FIT-445: what each role sees: its tabs, and that its key screens open with something on them. Each test launches
/// with `-uiTesting YES -role …` (App/DebugRole.swift): an empty in-memory store, signed out, nothing from the server.
/// With SCREENS_DIR in the test runner's environment (TEST_RUNNER_SCREENS_DIR for xcodebuild), each screen is saved
/// there as after-<name>.png.
final class RoleUITests: XCTestCase {
    private let athlete = ["Today", "Program", "Progress"]

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testCoachSeesClientsAlone() {
        let app = launch("coach")
        XCTAssertTrue(app.navigationBars["Clients"].waitForExistence(timeout: 30), "Clients did not open")
        // TKL-1100 (TKL-1089 design): Clients alone, so no tab bar of one tab.
        XCTAssertFalse(app.tabBars.firstMatch.exists, "Coach mode shows a tab bar with one tab")
        let mike = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Mike Torres'")).firstMatch
        XCTAssertTrue(mike.waitForExistence(timeout: 10), "The roster has no clients")
        shot(app, "coach-clients")
        mike.tap()
        XCTAssertTrue(app.navigationBars["Mike Torres"].waitForExistence(timeout: 10), "A client's screen did not open")
        shot(app, "coach-client-detail")
        app.navigationBars.buttons.firstMatch.tap()
        openYou(app)
        shot(app, "coach-you")
        // FIT-437: Coach Pro, in coach mode only; no Lifter Pro.
        XCTAssertFalse(app.buttons["you.lifterPro"].exists, "A coach is offered Lifter Pro")
        XCTAssertFalse(app.otherElements["paywall.lifter"].exists, "A coach saw Lifter Pro's paywall")
    }

    /// FIT-437: in coach mode, You's Coach from Claude (Coach Pro's MCP) opens Coach Pro's paywall.
    @MainActor
    func testCoachReachesTheCoachProPaywall() throws {
        let session = try storeKit()
        defer { _ = session }
        let app = launch("coach")
        XCTAssertEqual(tabs(app), ["Clients"])
        openYou(app)
        let row = app.buttons["you.coachPro"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "You has no Coach Pro for a coach")
        shot(app, "coach-you-plans")
        row.tap()
        assertPaywall(app, "Coach Pro", prices: ["$19.99/month", "$199.00/year"], trial: false)
        shot(app, "coach-coach-pro-paywall")
    }

    @MainActor
    func testClientSeesTheirCoachesWeekAndNoClients() {
        let app = launch("client")
        XCTAssertEqual(tabs(app), athlete)
        XCTAssertFalse(app.tabBars.buttons["Clients"].exists)
        XCTAssertFalse(app.navigationBars["Clients"].exists)
        // Sam's session for today, to log.
        let check = app.buttons["Check off as done"].firstMatch
        XCTAssertTrue(check.waitForExistence(timeout: 15), "Today has no session from the coach")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Squat'")).firstMatch.exists,
                      "Sam's Back Squat isn't on Today")
        shot(app, "client-today")
        tap(check)
        XCTAssertTrue(app.buttons["today.save"].waitForExistence(timeout: 8), "Checking a lift off did not offer Save workout")
        openTab(app, "Program")
        XCTAssertFalse(app.buttons["program.planNextWeek"].exists, "A coach's client was offered Plan my next week")
        shot(app, "client-program")
        openTab(app, "Progress")
        shot(app, "client-progress")
        openTab(app, "Today")
        openYou(app)
        // A coach's client picks no program of their own, and has a coach already.
        XCTAssertFalse(app.buttons["you.program"].exists, "You offers a client a program of their own")
        XCTAssertFalse(app.buttons["you.joinCoach"].exists, "You offers a client Join Your Coach")
        // FIT-437: a coach's client never sees a paywall, nor a way to one.
        XCTAssertFalse(app.buttons["you.lifterPro"].exists, "You offers a client Lifter Pro")
        XCTAssertFalse(app.buttons["you.coachPro"].exists, "You offers a client Coach Pro")
        XCTAssertFalse(app.otherElements["paywall.lifter"].exists || app.otherElements["paywall.coach"].exists, "A client saw a paywall")
        shot(app, "client-you")
    }

    /// The bug: a sample roster (the server's Mike, before FIT-445) made a coached client a coach, opening on Clients.
    @MainActor
    func testClientWithASampleRosterHasNoClientsTab() {
        let app = launch("client", ["-sampleClients", "YES"])
        XCTAssertEqual(tabs(app), athlete)
        XCTAssertFalse(app.tabBars.buttons["Clients"].exists)
        XCTAssertTrue(app.tabBars.buttons["Today"].isSelected, "A client didn't open on Today")
        shot(app, "client-sample-regression-tabs")
    }

    @MainActor
    func testSoloLifterHasAWeekPlannedAndCanFindACoach() {
        let app = launch("solo")
        XCTAssertEqual(tabs(app), athlete)
        XCTAssertTrue(app.buttons["Check off as done"].firstMatch.waitForExistence(timeout: 15), "Today has no session")
        XCTAssertFalse(app.buttons["today.pickProgram"].exists, "A lifter with a program is asked to pick one")
        shot(app, "solo-free-today")
        openTab(app, "Program")
        shot(app, "solo-free-program")
        openTab(app, "Progress")
        shot(app, "solo-free-progress")
        openTab(app, "Today")
        openYou(app)
        XCTAssertTrue(app.buttons["you.program"].waitForExistence(timeout: 5), "You has no Program for a lifter on their own")
        XCTAssertTrue(app.buttons["you.joinCoach"].exists, "You has no Join Your Coach")
        shot(app, "solo-free-you")
    }

    @MainActor
    func testSoloLifterWithNoProgramIsOfferedOne() {
        let app = launch("solo", ["-noProgram", "YES"])
        XCTAssertEqual(tabs(app), athlete)
        // Today renders the days beside it too, so the button is there for each: today's is the one on screen.
        XCTAssertTrue(app.buttons["today.pickProgram"].firstMatch.waitForExistence(timeout: 10), "Today doesn't offer a program")
        let pick = app.buttons.matching(identifier: "today.pickProgram").allElementsBoundByIndex.first { $0.isHittable }!
        shot(app, "solo-noprogram-today")
        pick.tap()
        XCTAssertTrue(app.staticTexts["What’s your goal?"].waitForExistence(timeout: 10), "Pick a program did not open the picker")
    }

    /// FIT-437: a free lifter meets Lifter Pro only by asking for AI planning: Program's "Plan my next week", or You's row.
    /// Never by itself on Today. The paywall is the approved copy, with the renewal terms, Restore, Terms and Privacy.
    @MainActor
    func testSoloFreeMeetsLifterProOnlyWhenPlanning() throws {
        let session = try storeKit()
        defer { _ = session }
        let app = launch("solo", ["-trialEligible", "YES"])
        XCTAssertTrue(app.buttons["Check off as done"].firstMatch.waitForExistence(timeout: 15), "Today has no session")
        XCTAssertFalse(app.buttons["paywall.buy"].exists, "A paywall showed by itself")
        // Program: Plan my next week.
        openTab(app, "Program")
        // The button is on the Next week card, behind this week's in the deck.
        let plan = app.buttons["program.planNextWeek"]
        for _ in 0..<3 where !plan.isHittable {
            app.swipeLeft()
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertTrue(plan.waitForExistence(timeout: 10) && plan.isHittable, "Program's Next week has no Plan my next week")
        shot(app, "program-plan-next-week")
        plan.tap()
        assertLifterPaywall(app)
        shot(app, "lifter-paywall-light")
        app.buttons["paywall.close"].tap()
        // You: the second way in.
        openTab(app, "Today")
        openYou(app)
        let row = app.buttons["you.lifterPro"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "You has no Lifter Pro for a lifter on their own")
        XCTAssertFalse(app.buttons["you.coachPro"].exists, "A lifter is offered Coach Pro")
        shot(app, "solo-free-you-plans")
        row.tap()
        assertLifterPaywall(app)
        shot(app, "solo-free-lifter-pro-paywall")
    }

    /// TKL-1266: a coach who also trains gets AI planning in their own Program. Coach mode used to hide Lifter Pro from
    /// them entirely, so the dearer plan had less AI planning for its own training than the cheaper one.
    @MainActor
    func testCoachWhoTrainsIsOfferedAIPlanning() {
        let app = launch("solo", ["-sampleClients", "YES", "-coachPro", "YES"])
        XCTAssertEqual(tabs(app), ["Clients"] + athlete, "Not a coach who also trains")
        openTab(app, "Program")
        let plan = app.buttons["program.planNextWeek"]
        for _ in 0..<3 where !plan.isHittable {
            app.swipeLeft()
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertTrue(plan.waitForExistence(timeout: 10), "A coach who trains has no AI planning in their own Program")
        shot(app, "coach-who-trains-program")
        // You offers both plans, and Lifter Pro is held, not sold: Coach Pro includes it.
        openTab(app, "Today")
        openYou(app)
        let row = app.buttons["you.lifterPro"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "You hides Lifter Pro from a coach who trains")
        XCTAssertTrue(app.buttons["you.coachPro"].exists, "You hides Coach Pro from a coach")
        XCTAssertTrue(row.label.contains("Lifter Pro"), "Coach Pro isn't shown as including Lifter Pro: \(row.label)")
        for offer in ["Upgrade", "Try Free"] {
            XCTAssertFalse(row.label.contains(offer), "A Coach Pro coach is still sold Lifter Pro: \(row.label)")
        }
        shot(app, "coach-who-trains-you-plans")
    }

    /// TKL-1263: Coach Pro entails Lifter Pro. A Coach Pro subscriber training themselves has AI-designed weeks: You's
    /// row says Lifter Pro rather than offering an upgrade, and opening it says which plan includes it.
    @MainActor
    func testCoachProIncludesLifterPro() {
        let app = launch("solo", ["-coachPro", "YES"])
        openYou(app)
        let row = app.buttons["you.lifterPro"]
        XCTAssertTrue(row.waitForExistence(timeout: 10), "You has no Lifter Pro row")
        XCTAssertTrue(row.label.contains("Lifter Pro"), "Coach Pro isn't shown as including Lifter Pro: \(row.label)")
        for offer in ["Upgrade", "Try Free"] {
            XCTAssertFalse(row.label.contains(offer), "Coach Pro is still offered Lifter Pro: \(row.label)")
        }
        shot(app, "coachpro-you-plans")
        row.tap()
        XCTAssertTrue(app.staticTexts["You have Lifter Pro"].waitForExistence(timeout: 10), "The paywall still sells Lifter Pro")
        XCTAssertTrue(app.staticTexts["Coach Pro includes Lifter Pro."].exists, "The paywall doesn't say which plan includes it")
        XCTAssertFalse(app.buttons["paywall.buy"].exists, "Coach Pro is asked to buy Lifter Pro again")
        shot(app, "coachpro-lifter-pro-included")
    }

    /// FIT-437: a Pro lifter sees no paywall and no Plan my next week: You says Lifter Pro, and opening it says they have it.
    @MainActor
    func testSoloProSeesNoPaywall() {
        let app = launch("soloPro")
        XCTAssertEqual(tabs(app), athlete)
        XCTAssertTrue(app.buttons["Check off as done"].firstMatch.waitForExistence(timeout: 15), "Today has no session")
        XCTAssertFalse(app.buttons["paywall.buy"].exists, "A paywall showed")
        shot(app, "solo-pro-today")
        openTab(app, "Program")
        shot(app, "solo-pro-program")
        // FIT-426: Lifter Pro has the AI design next week: Plan my next week, on the Next week card, with no paywall.
        let plan = app.buttons["program.planNextWeek"]
        for _ in 0..<3 where !plan.isHittable {
            app.swipeLeft()
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertTrue(plan.waitForExistence(timeout: 10) && plan.isHittable, "A Pro lifter has no Plan my next week")
        XCTAssertFalse(app.buttons["paywall.buy"].exists, "A paywall showed")
        openTab(app, "Today")
        openYou(app)
        let row = app.buttons["you.lifterPro"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), "You has no Lifter Pro row")
        XCTAssertTrue(row.label.contains("Lifter Pro"), "You doesn't say they have Lifter Pro: \(row.label)")
        shot(app, "solo-pro-you")
        row.tap()
        XCTAssertTrue(app.staticTexts["You have Lifter Pro"].waitForExistence(timeout: 10), "Lifter Pro isn't shown as theirs")
        XCTAssertFalse(app.buttons["paywall.buy"].exists, "A Pro lifter was offered Lifter Pro")
        XCTAssertFalse(app.buttons["paywall.monthly"].exists, "A Pro lifter was shown the prices")
        shot(app, "subscribed")
    }

    // MARK: TKL-846: redo a week with AI

    /// A Lifter Pro with no program plans this week with the AI (the stub), then redoes it twice: each redo drops the
    /// count, and at three designs the card says there are none left instead of a button. Light, then dark.
    @MainActor
    func testProRedoesThisWeekUntilTheCap() {
        for appearance in ["light", "dark"] {
            let app = launch("soloPro", ["-noProgram", "YES", "-lifterProfile", "YES", "-aiWeeks", "YES", "-appearance", appearance])
            XCTAssertEqual(tabs(app), athlete)
            openTab(app, "Program")
            let button = app.buttons["program.planThisWeek"]
            // TKL-1100: the row says what the AI uses, and its dots what's left; its caption is the row's value.
            XCTAssertTrue(button.waitForExistence(timeout: 10), "This week's card has no Plan this week with AI")
            XCTAssertEqual(button.label, "Plan this week with AI")
            XCTAssertEqual(button.value as? String, "From what you logged, your goal and your gym")
            shot(app, "redo-plan-\(appearance)")
            button.tap()
            XCTAssertTrue(waitFor(button, value: "2 redos left · logged days stay"), "Planning didn't leave 2 redos: \(String(describing: button.value))")
            XCTAssertEqual(button.label, "Redo this week with AI")
            XCTAssertFalse(app.buttons["paywall.buy"].exists, "A Pro lifter saw the paywall")
            XCTAssertTrue(app.buttons["program.day"].firstMatch.exists, "The planned week shows no days")
            shot(app, "redo-two-left-\(appearance)")
            button.tap()
            XCTAssertTrue(waitFor(button, value: "1 redo left · logged days stay"), "A redo didn't drop the count: \(String(describing: button.value))")
            shot(app, "redo-one-left-\(appearance)")
            button.tap()
            let capped = app.staticTexts["program.planThisWeek.capped"]
            XCTAssertTrue(capped.waitForExistence(timeout: 15), "At the cap the card doesn't say so")
            XCTAssertEqual(capped.label, "No redos left this week. Three AI designs a week is the most; this one stays as planned.")
            XCTAssertFalse(button.exists, "At the cap the button is still there")
            shot(app, "redo-capped-\(appearance)")
            app.terminate()
        }
    }

    /// Next week's card has its own count: with a program, next week isn't saved or designed until it's asked for.
    @MainActor
    func testProRedoesNextWeekWithAProgram() {
        let app = launch("soloPro", ["-aiWeeks", "YES"])
        XCTAssertEqual(tabs(app), athlete)
        openTab(app, "Program")
        let button = app.buttons["program.planNextWeek"]
        for _ in 0..<3 where !button.isHittable {
            app.swipeLeft()
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertTrue(button.waitForExistence(timeout: 10) && button.isHittable, "Next week's card has no AI button")
        XCTAssertEqual(button.label, "Plan next week with AI")
        XCTAssertEqual(button.value as? String, "From what you logged, your goal and your gym")
        button.tap()
        XCTAssertTrue(waitFor(button, value: "2 redos left · logged days stay"), "Next week: \(String(describing: button.value))")
        XCTAssertEqual(button.label, "Redo next week with AI")
        button.tap()
        XCTAssertTrue(waitFor(button, value: "1 redo left · logged days stay"), "A redo didn't drop the count: \(String(describing: button.value))")
        shot(app, "redo-next-week")
    }

    /// A free lifter sees the row with a Lifter Pro pill; tapping it opens Lifter Pro's paywall, and no model is asked.
    @MainActor
    func testFreeLifterRedoOpensTheLifterProPaywall() throws {
        let session = try storeKit()
        defer { _ = session }
        for appearance in ["light", "dark"] {
            let app = launch("solo", ["-noProgram", "YES", "-lifterProfile", "YES", "-aiWeeks", "YES", "-appearance", appearance])
            XCTAssertEqual(tabs(app), athlete)
            openTab(app, "Program")
            let button = app.buttons["program.planThisWeek"]
            XCTAssertTrue(button.waitForExistence(timeout: 10), "A free lifter has no Plan this week with AI")
            // TKL-1100: what it uses, and a Lifter Pro pill.
            XCTAssertEqual(button.value as? String, "From what you logged, your goal and your gym, Lifter Pro")
            shot(app, "redo-free-\(appearance)")
            button.tap()
            XCTAssertTrue(app.otherElements["paywall.lifter"].waitForExistence(timeout: 10), "Tapping it didn't open Lifter Pro's paywall")
            app.terminate()
        }
    }

    /// A coach's client never sees it, on this week's card or the next.
    @MainActor
    func testCoachedClientHasNoRedo() {
        let app = launch("client")
        XCTAssertEqual(tabs(app), athlete)
        XCTAssertTrue(app.buttons["Check off as done"].firstMatch.waitForExistence(timeout: 15), "Today has no session from the coach")
        openTab(app, "Program")
        for _ in 0..<2 {
            XCTAssertFalse(app.buttons["program.planThisWeek"].exists, "A coach's client was offered Plan this week with AI")
            XCTAssertFalse(app.buttons["program.planNextWeek"].exists, "A coach's client was offered Plan next week with AI")
            XCTAssertFalse(app.staticTexts["program.planThisWeek.capped"].exists || app.staticTexts["program.planNextWeek.capped"].exists)
            app.swipeLeft()
            Thread.sleep(forTimeInterval: 1)
        }
        shot(app, "redo-coached")
    }

    /// Waits for an element's value, which changes in place.
    @MainActor
    private func waitFor(_ element: XCUIElement, value: String, timeout: TimeInterval = 15) -> Bool {
        let done = expectation(for: NSPredicate(format: "value == %@", value), evaluatedWith: element)
        return XCTWaiter.wait(for: [done], timeout: timeout) == .completed
    }

    /// Waits for a text's label, which changes in place.
    @MainActor
    private func waitFor(_ element: XCUIElement, label: String, timeout: TimeInterval = 15) -> Bool {
        let done = expectation(for: NSPredicate(format: "label == %@", label), evaluatedWith: element)
        return XCTWaiter.wait(for: [done], timeout: timeout) == .completed
    }

    @MainActor
    func testFirstLaunchOpensOnWelcome() {
        let app = launch(nil, ["-welcomed", "NO"])
        XCTAssertTrue(app.buttons["welcome.join"].waitForExistence(timeout: 30), "Welcome did not show Join them")
        // Its splash hands over to the doors.
        Thread.sleep(forTimeInterval: 2)
        shot(app, "first-launch-welcome")
    }

    /// TKL-1174 (first launch v3): Welcome's promises, the four answer screens (goal, your numbers, your week, gym and
    /// body), then the one paywall with their own goal. No sign-in on the way. In hard mode nothing on the paywall enters
    /// the app without a purchase or a restore (no Not Now, no back, swipe-down does nothing); buying opens Today with
    /// Lifter Pro.
    @MainActor
    func testFirstLaunchV3FourAnswerScreensThenTheHardPaywall() throws {
        let session = try storeKit()
        defer { _ = session }
        // `-demo YES`: SKTestSession can't complete a purchase in a UI-test process (DemoModeUITests), so the buy goes
        // through Pro.buy's local demo branch; the products and the trial still come from AICoach.storekit.
        let app = launch("new", ["-trialEligible", "YES", "-monetization", "hard", "-demo", "YES"])
        let start = app.buttons["welcome.own"]
        XCTAssertTrue(start.waitForExistence(timeout: 30), "Welcome has no Start My Transformation")
        XCTAssertTrue(app.buttons["welcome.join"].exists && app.buttons["welcome.coach"].exists, "The coach doors left the first screen")
        Thread.sleep(forTimeInterval: 2)
        start.tap()

        // TKL-1175: the three promise cards, each played once when shown, then Build my plan.
        promises(app, shots: true)

        // 1. Goal.
        tapID(app, "start.lift.back-squat")
        tapID(app, "start.lift.bench-press")
        tapID(app, "start.style.maxStrength")
        shot(app, "v3-goal")
        next(app)
        // 2. Your numbers: a squat set, the bench never done, body weight and age.
        tapID(app, "start.bench-press.never")
        XCTAssertTrue(app.buttons["start.bench-press.never"].isSelected, "Never done it didn't stick")
        // The steppers start from 185 × 5, 180 lb and 34: squat 225 × 5, 185 lb.
        step(app, "start.back-squat.weight.plus", 8)
        XCTAssertEqual(app.staticTexts["start.back-squat.weight"].label, "225")
        step(app, "start.bodyWeight.plus", 1)
        XCTAssertEqual(app.staticTexts["start.bodyWeight"].label, "185")
        XCTAssertEqual(app.staticTexts["start.age"].label, "34")
        XCTAssertTrue(app.staticTexts["start.back-squat.estimate"].label.hasSuffix(" lb max"))
        shot(app, "v3-numbers")
        next(app)
        // 3. Your week: Mon, Wed, Fri are picked; 60 min.
        XCTAssertTrue(app.buttons["start.day.0"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["start.day.0"].isSelected)
        tapID(app, "start.minutes.60")
        shot(app, "v3-week")
        next(app)
        // 4. Gym and body.
        tapID(app, "start.gym.full")
        tapID(app, "start.hurt.knees")
        XCTAssertTrue(app.staticTexts["We’ll train around your knee."].exists, "No knee hint")
        shot(app, "v3-gym")
        next(app)

        // The paywall.
        assertStartPaywall(app)
        let headline = app.staticTexts["paywall.headline"].label
        XCTAssertTrue(headline.hasPrefix("A plan that adapts until you hit Back Squat "), headline)
        XCTAssertTrue(headline.hasSuffix(", for under $1 a week."), headline)
        XCTAssertTrue(app.descendants(matching: .any)["paywall.goal"].exists, "No goal card")
        XCTAssertTrue(app.staticTexts["paywall.yearly.trial"].exists || app.buttons["paywall.yearly"].label.contains("14 days free, then $39.99/yr"),
                      app.buttons["paywall.yearly"].label)
        XCTAssertEqual(app.buttons["paywall.buy"].label, "Try it free for 14 days")
        shot(app, "v3-paywall")
        // No way in without paying: no back, and swiping down leaves it in place.
        XCTAssertFalse(app.buttons["start.back"].exists, "The paywall can go back")
        app.swipeDown(velocity: .fast)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(app.buttons["paywall.buy"].exists, "Swiping down left the paywall")
        XCTAssertFalse(app.tabBars.firstMatch.exists && app.tabBars.firstMatch.isHittable, "The app is reachable behind the paywall")

        // Buying (AICoach.storekit) opens Today with Lifter Pro.
        app.buttons["paywall.buy"].tap()
        // TKL-1175: Week 1 is ready, then into the app.
        let ready = app.buttons["start.done"]
        XCTAssertTrue(ready.waitForExistence(timeout: 30), "No done screen after buying")
        XCTAssertTrue(app.staticTexts["Your trial has started."].exists, "The done screen's headline")
        XCTAssertTrue(app.staticTexts["Week 1 is ready. Next week adapts to how it goes."].exists, "The done screen's line")
        shot(app, "v3-done")
        ready.tap()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 15) && app.tabBars.firstMatch.isHittable, "Buying didn't open the app")
        XCTAssertTrue(app.buttons["Check off as done"].firstMatch.waitForExistence(timeout: 15) || app.staticTexts["Today"].exists)
        shot(app, "v3-today")
        openYou(app)
        let row = app.buttons["you.lifterPro"]
        XCTAssertTrue(row.waitForExistence(timeout: 10), "You has no Lifter Pro row")
        row.tap()
        XCTAssertTrue(app.staticTexts["You have Lifter Pro"].waitForExistence(timeout: 10), "No Lifter Pro after buying")
    }

    /// TKL-1175: with Reduce Motion each promise card and the paywall's goal card are at their end state as they show,
    /// with nothing animated (`-startReduceMotion YES` stands in for the setting, which a UI test can't turn on).
    @MainActor
    func testFirstLaunchV3ReduceMotionShowsEndStates() throws {
        let session = try storeKit()
        defer { _ = session }
        let app = launch("new", ["-trialEligible", "YES", "-monetization", "hard", "-startReduceMotion", "YES"])
        let start = app.buttons["welcome.own"]
        XCTAssertTrue(start.waitForExistence(timeout: 30), "Welcome has no Start My Transformation")
        Thread.sleep(forTimeInterval: 2)
        start.tap()
        for index in 0..<3 {
            let card = app.descendants(matching: .any)["promise.card.\(index)"]
            XCTAssertTrue(card.waitForExistence(timeout: 5), "No promise card \(index)")
            XCTAssertEqual(card.value as? String, "end, still", "Promise card \(index) animated with Reduce Motion")
            app.buttons["start.continue"].tap()
        }
        tapID(app, "start.lift.deadlift")
        next(app)
        next(app)
        next(app)
        next(app)
        let goal = app.descendants(matching: .any)["paywall.goal"]
        XCTAssertTrue(goal.waitForExistence(timeout: 10), "No goal card")
        XCTAssertEqual(goal.value as? String, "end, still", "The paywall's goal card animated with Reduce Motion")
    }

    /// TKL-1174: hard mode leaves the App Review demo path alone: the demo account, coached by the demo coach, enters.
    @MainActor
    func testDemoAccountStillEntersInHardMode() {
        let app = launch("client", ["-demo", "YES", "-monetization", "hard"])
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30), "The demo account didn't enter")
        XCTAssertFalse(app.buttons["paywall.buy"].exists, "The demo account met the paywall")
    }

    // MARK: Helpers

    /// TKL-1175: the three promise cards: each ends where the prototype does, Next, then Build my plan on the last.
    @MainActor
    private func promises(_ app: XCUIApplication, shots: Bool = false) {
        let next = app.buttons["start.continue"]
        XCTAssertTrue(app.staticTexts["Your number, by a date."].waitForExistence(timeout: 5), "No first promise")
        XCTAssertTrue(app.buttons["start.skip"].exists && app.buttons["start.skip"].label == "Skip to my plan")
        XCTAssertTrue(app.buttons["start.coach"].exists, "No Have a coach? on the promises")
        let number = app.descendants(matching: .any)["promise.card.0"]
        XCTAssertTrue(waitFor(number, value: "end", timeout: 5), "The number didn't count up")
        XCTAssertTrue(number.label.contains("from 185 to 225 lb by "), number.label)
        if shots { shot(app, "v3-promise-1") }
        XCTAssertEqual(next.label, "Next")
        next.tap()
        XCTAssertTrue(app.staticTexts["Today’s workout, already written."].waitForExistence(timeout: 5), "No second promise")
        let workout = app.descendants(matching: .any)["promise.card.1"]
        XCTAssertTrue(waitFor(workout, value: "end", timeout: 5), "The workout card didn't tick off its sets")
        if shots { shot(app, "v3-promise-2") }
        next.tap()
        XCTAssertTrue(app.staticTexts["Your plan adapts to how you actually lift."].waitForExistence(timeout: 5), "No third promise")
        let weeks = app.descendants(matching: .any)["promise.card.2"]
        XCTAssertTrue(waitFor(weeks, value: "end", timeout: 5), "Next week didn't fill in")
        XCTAssertTrue(weeks.label.contains("Bench: 5×5 at 155, missed 2 reps, next week 155, held"), weeks.label)
        if shots { shot(app, "v3-promise-3") }
        XCTAssertEqual(next.label, "Build my plan")
        XCTAssertFalse(app.buttons["start.skip"].exists && app.buttons["start.skip"].isHittable, "Skip shows on the last promise")
        next.tap()
    }

    @MainActor
    private func step(_ app: XCUIApplication, _ id: String, _ times: Int) {
        let button = app.buttons[id]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "No \(id)")
        for _ in 0..<3 where !button.isHittable { app.scrollViews.firstMatch.swipeUp() }
        for _ in 0..<times { button.tap() }
    }

    @MainActor
    private func next(_ app: XCUIApplication) {
        let button = app.buttons["start.continue"]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "No Continue")
        assertNoSignIn(app)
        button.tap()
    }

    @MainActor
    private func type(_ app: XCUIApplication, _ id: String, _ text: String) {
        let field = app.textFields[id]
        XCTAssertTrue(field.waitForExistence(timeout: 5), "No field \(id)")
        // Below the keyboard or the button bar, a tap would land on what covers it.
        for _ in 0..<3 where !field.isHittable { app.scrollViews.firstMatch.swipeUp() }
        field.tap()
        field.typeText(text)
    }

    @MainActor
    private func assertNoSignIn(_ app: XCUIApplication) {
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Sign in with' OR label CONTAINS[c] 'Continue with'")).firstMatch.exists,
                       "Sign-in showed during onboarding")
    }

    /// TKL-1174: the first launch's hard paywall: yearly picked with the trial, monthly, the renewal terms, Restore
    /// Purchases, Terms and Privacy, and no close button, Not Now or tab bar behind it.
    @MainActor
    private func assertStartPaywall(_ app: XCUIApplication) {
        let yearly = app.buttons["paywall.yearly"]
        XCTAssertTrue(yearly.waitForExistence(timeout: 30), "The paywall's products didn't load")
        XCTAssertTrue(yearly.isSelected, "Yearly isn't picked")
        XCTAssertTrue(yearly.label.contains("Best value"), "No Best value: \(yearly.label)")
        XCTAssertTrue(yearly.label.contains("remind you 2 days before it ends"), yearly.label)
        XCTAssertTrue(app.buttons["paywall.monthly"].label.contains("$5.99/mo"))
        let terms = app.staticTexts["paywall.terms.renewal"]
        XCTAssertTrue(terms.label.localizedCaseInsensitiveContains("renews automatically"), terms.label)
        XCTAssertTrue(app.buttons["paywall.restore"].exists, "No Restore Purchases")
        XCTAssertTrue(app.buttons["paywall.terms"].exists || app.links["paywall.terms"].exists, "No Terms of Use link")
        XCTAssertTrue(app.buttons["paywall.privacy"].exists || app.links["paywall.privacy"].exists, "No Privacy Policy link")
        XCTAssertFalse(app.buttons["paywall.close"].exists, "The paywall has a close button")
        XCTAssertFalse(app.buttons["paywall.notNow"].exists, "The hard paywall can be skipped")
        XCTAssertFalse(app.tabBars.firstMatch.exists && app.tabBars.firstMatch.isHittable, "The app is reachable behind the paywall")
        assertNoSignIn(app)
    }

    @MainActor
    private func tapID(_ app: XCUIApplication, _ id: String) {
        let button = app.buttons[id]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "No \(id)")
        for _ in 0..<3 where !button.isHittable { app.scrollViews.firstMatch.swipeUp() }
        assertNoSignIn(app)
        button.tap()
    }

    /// The App Store's products from AICoach.storekit, for as long as the returned session lives.
    private func storeKit() throws -> SKTestSession {
        let session = try SKTestSession(configurationFileNamed: "AICoach")
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
        return session
    }

    /// FIT-437: Lifter Pro's approved paywall, once its products load.
    @MainActor
    private func assertLifterPaywall(_ app: XCUIApplication) {
        let buy = app.buttons["paywall.buy"]
        XCTAssertTrue(buy.waitForExistence(timeout: 30), "Lifter Pro's products didn't load")
        XCTAssertTrue(app.staticTexts["A week designed around how last week went."].exists, "No headline")
        XCTAssertEqual(buy.label, "Start 14-day free trial")
        XCTAssertEqual(app.staticTexts["paywall.yearly.price"].label, "$39.99/yr after (about $3.33/mo)")
        XCTAssertEqual(app.buttons["paywall.monthly"].label, "Monthly, $5.99/mo")
        let terms = app.staticTexts["paywall.terms.renewal"]
        XCTAssertTrue(terms.exists, "No renewal terms")
        XCTAssertTrue(terms.label.localizedCaseInsensitiveContains("renew"), "The terms don't say it renews: \(terms.label)")
        XCTAssertTrue(app.buttons["paywall.restore"].exists, "No Restore Purchases")
        XCTAssertTrue(app.buttons["paywall.terms"].exists || app.links["paywall.terms"].exists, "No Terms of Use link")
        XCTAssertTrue(app.buttons["paywall.privacy"].exists || app.links["paywall.privacy"].exists, "No Privacy Policy link")
    }

    /// What App Review looks for on a paywall (guideline 3.1.2), once its products load.
    @MainActor
    private func assertPaywall(_ app: XCUIApplication, _ name: String, prices: [String], trial: Bool) {
        XCTAssertTrue(app.buttons["paywall.yearly"].waitForExistence(timeout: 30), "\(name)'s products didn't load")
        XCTAssertTrue(app.staticTexts[name].exists, "No \(name) title")
        for price in prices {
            XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", price)).firstMatch.exists,
                          "No price \(price)")
        }
        // The yearly option says its free trial ("2 weeks free"), and only Lifter Pro has one.
        let yearly = app.buttons["paywall.yearly"].label
        XCTAssertEqual(yearly.contains(" free"), trial, trial ? "No free trial shown: \(yearly)" : "A free trial shown for a plan without one")
        let terms = app.staticTexts["paywall.terms.renewal"]
        XCTAssertTrue(terms.exists, "No renewal terms")
        XCTAssertTrue(terms.label.localizedCaseInsensitiveContains("renew"), "The terms don't say it renews: \(terms.label)")
        XCTAssertTrue(app.buttons["paywall.buy"].exists, "No buy button")
        XCTAssertTrue(app.buttons["paywall.restore"].exists, "No Restore Purchases")
        XCTAssertTrue(app.buttons["paywall.terms"].exists || app.links["paywall.terms"].exists, "No Terms of Use link")
        XCTAssertTrue(app.buttons["paywall.privacy"].exists || app.links["paywall.privacy"].exists, "No Privacy Policy link")
    }

    /// FIT-453: a swipe that starts on a day pages the week and never opens the day; a clean tap still opens it.
    @MainActor
    func testSwipingWeeksFromADayNeverOpensIt() {
        let app = launch("solo")
        XCTAssertEqual(tabs(app), athlete)
        openTab(app, "Program")
        let this = week(app, "This week"), next = week(app, "Next week")
        XCTAssertTrue(this.waitForExistence(timeout: 15), "Program has no This week")
        for round in 1...3 {
            drag(from: day(app), by: -1)
            XCTAssertTrue(next.waitForExistence(timeout: 5), "Round \(round): swiping left from a day didn't page to Next week")
            XCTAssertTrue(app.tabBars.buttons["Program"].isSelected)
            XCTAssertFalse(this.exists, "Round \(round): This week is still showing")
            drag(from: day(app), by: 1)
            // The deck keeps the next card under the top one, so Next week stays in the tree; This week coming back is the check.
            XCTAssertTrue(this.waitForExistence(timeout: 5), "Round \(round): swiping right from a day opened it instead of paging back")
        }
        // A tap is still a tap: it opens the day, which covers the weeks.
        day(app).tap()
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: this)
        waitForExpectations(timeout: 5)
    }

    /// TKL-845: a lifter on their own with sessions but no program sees "No goal yet" with Set a goal above this week and
    /// next; next week, with nothing in it, says so. Set a goal, a target and a date make it the program.
    @MainActor
    func testLifterWithoutAProgramIsAskedForAGoalAboveThisWeekAndNext() throws {
        let app = launch("solo", ["-noProgram", "YES", "-skipSeedGoals", "YES", "-units", try noProgramUnits()])
        XCTAssertEqual(tabs(app), athlete)
        openTab(app, "Program")
        XCTAssertTrue(app.staticTexts["No goal yet"].waitForExistence(timeout: 10), "No goal card")
        XCTAssertTrue(app.staticTexts["Set a goal and a date, and the weeks build around it."].exists, "The goal card has no line")
        let set = app.buttons["program.setGoal"]
        XCTAssertTrue(set.exists, "No Set a goal button")
        XCTAssertEqual(set.label, "Set a goal")
        XCTAssertFalse(app.staticTexts["No program"].exists, "A lifter on their own got the No program empty view")
        let this = week(app, "This week"), next = week(app, "Next week")
        XCTAssertTrue(this.exists, "No This week card")
        XCTAssertTrue(app.buttons.matching(identifier: "program.day").firstMatch.exists, "This week lists no sessions")
        shot(app, "noprogram-this-week")
        drag(from: day(app), by: -1)
        XCTAssertTrue(next.waitForExistence(timeout: 5), "Swiping didn't page to Next week")
        XCTAssertTrue(app.staticTexts["Nothing planned yet"].exists, "An empty next week doesn't say Nothing planned yet")
        shot(app, "noprogram-next-week")
        // The goal flow: a goal, its target and a date, then the tab is the program.
        set.tap()
        XCTAssertTrue(app.navigationBars["Set a goal"].waitForExistence(timeout: 5), "Set a goal did not open the goal flow")
        // The list loads its rows as they scroll in: the first goal on it.
        let option = app.cells.buttons.firstMatch
        XCTAssertTrue(option.waitForExistence(timeout: 5), "The goal flow lists no goals")
        shot(app, "noprogram-goal-list")
        option.tap()
        let build = app.buttons["goal.build"]
        XCTAssertTrue(build.waitForExistence(timeout: 5), "The goal flow has no Build my weeks")
        shot(app, "noprogram-goal-date")
        XCTAssertTrue(app.datePickers.firstMatch.exists, "The goal flow asks no date")
        build.tap()
        XCTAssertTrue(app.buttons["Whole program"].waitForExistence(timeout: 10), "A goal and a date didn't make a program")
        XCTAssertFalse(app.staticTexts["No goal yet"].exists, "The goal card stayed once there's a program")
        shot(app, "noprogram-after-goal")
    }

    @MainActor
    func testExistingGoalCanBuildAProgram() throws {
        let app = launch("solo", ["-noProgram", "YES", "-skipSeedGoals", "YES", "-units", try noProgramUnits(activeGoal: true)])
        openTab(app, "Program")
        XCTAssertTrue(app.staticTexts["Squat more"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["No goal yet"].exists)
        let set = app.buttons["program.setGoal"]
        XCTAssertEqual(set.label, "Set a date")
        shot(app, "noprogram-existing-goal")
        set.tap()
        // TKL-927: the chooser and the date step show the target, so two goals on one lift read apart.
        app.buttons["Squat more · 245 lb"].tap()
        XCTAssertTrue(app.datePickers.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Squat more · 245 lb"].exists, "The date step doesn't name the goal's target")
        shot(app, "noprogram-existing-goal-date")
        app.buttons["goal.build"].tap()
        XCTAssertTrue(app.buttons["Whole program"].waitForExistence(timeout: 10))
    }

    /// TKL-845: a coach's client gets no goal card: the coach writes the program.
    @MainActor
    func testCoachedClientSeesNoGoalCard() {
        let app = launch("client")
        XCTAssertEqual(tabs(app), athlete)
        openTab(app, "Program")
        XCTAssertTrue(week(app, "This week").waitForExistence(timeout: 10), "A client's Program has no This week")
        XCTAssertFalse(app.staticTexts["No goal yet"].exists, "A coach's client sees the goal card")
        XCTAssertFalse(app.buttons["program.setGoal"].exists, "A coach's client is offered Set a goal")
        shot(app, "noprogram-client")
    }

    /// Sync units for a lifter with a profile but no program, two sessions this week (today and the day after) and none
    /// next week, as `-units` reads them. Written each run, so the sessions fall in this week.
    private func noProgramUnits(activeGoal: Bool = false) throws -> String {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        func key(_ date: Date) -> String {
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            return String(format: "plan#%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
        }
        func rows(_ date: Date, _ slot: String, _ lifts: [(String, Double)]) -> [[String: Any]] {
            lifts.enumerated().map { index, lift in
                ["id": UUID().uuidString, "kind": "workout", "at": date.timeIntervalSince1970 + 18 * 3600 + Double(index), "slot": slot,
                 "template": lift.0, "note": "", "main": index == 0, "pinned": false,
                 "targets": [["metric": "sets", "value": 3, "unit": "sets"], ["metric": "reps", "value": 5, "unit": "reps"],
                             ["metric": "load_lb", "value": lift.1, "unit": "lb"]]]
            }
        }
        // The day after today, unless that's next week: then the day before.
        let other = calendar.date(byAdding: .day, value: calendar.component(.weekday, from: today) == 7 ? -1 : 1, to: today)!
        let profile: [String: Any] = [
            "age": 34, "weightLb": 180, "daysPerWeek": 3, "sessionMinutes": 45, "trainingDays": [0, 2, 4], "workoutTime": 18,
            "equipment": ["barbell", "rack", "bench", "dumbbells", "pull_up_bar"], "injuredAreas": [], "fineAreas": [:],
            "avoidExercises": [], "maxWeeklySets": 20, "style": "powerbuilding", "warmups": false, "cookWindows": [],
            "travelWeeks": [], "starts": []]
        var units: [String: Any] = ["profile": profile,
                                    key(today): rows(today, "Lower A", [("back-squat", 185), ("bench-press", 135)]),
                                    key(other): rows(other, "Upper A", [("deadlift", 225), ("barbell-shoulder-press", 95)])]
        if activeGoal {
            units["goal#\(UUID().uuidString)"] = [
                "kind": "training", "metric": "back-squat.1rm_lb", "target": 245, "unit": "lb", "status": "active"
            ]
        }
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "noprogram-units.json")
        try JSONSerialization.data(withJSONObject: units).write(to: url)
        return url.path
    }

    /// The week card's header: "This week · Nov 9 – Nov 15".
    @MainActor
    private func week(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "\(name) ·")).firstMatch
    }

    /// A day row on the week card on top (the card underneath isn't hittable).
    @MainActor
    private func day(_ app: XCUIApplication) -> XCUIElement {
        let days = app.buttons.matching(identifier: "program.day")
        let row = days.allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(row, "The week card has no day to start a swipe on")
        return row ?? days.firstMatch
    }

    /// Presses on the element and drags most of the screen's width, left (-1) or right (1), then lets go.
    @MainActor
    private func drag(from element: XCUIElement, by direction: CGFloat) {
        let start = element.coordinate(withNormalizedOffset: CGVector(dx: direction < 0 ? 0.85 : 0.15, dy: 0.5))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: direction * 260, dy: 0)))
        Thread.sleep(forTimeInterval: 1)
    }

    @MainActor
    private func launch(_ role: String?, _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-uiTesting", "YES", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            + (role.map { ["-role", $0] } ?? []) + extra
        app.launch()
        return app
    }

    /// The tab bar's buttons, in order, once it's there.
    @MainActor
    private func tabs(_ app: XCUIApplication) -> [String] {
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30), "No tab bar")
        return app.tabBars.firstMatch.buttons.allElementsBoundByIndex.map(\.label)
    }

    @MainActor
    private func openTab(_ app: XCUIApplication, _ name: String) {
        app.tabBars.buttons[name].tap()
        XCTAssertTrue(app.tabBars.buttons[name].isSelected)
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'couldn’t' OR label CONTAINS[c] 'error'")).firstMatch.exists,
                       "\(name) shows an error")
    }

    @MainActor
    private func openYou(_ app: XCUIApplication) {
        let you = app.buttons["Account and library"]
        XCTAssertTrue(you.waitForExistence(timeout: 10), "No account button")
        you.tap()
        XCTAssertTrue(app.staticTexts["You"].waitForExistence(timeout: 10), "You did not open")
    }

    /// The check-off circle is a plain button that XCTest often reports as not hittable while it's on screen.
    @MainActor
    private func tap(_ element: XCUIElement) {
        if element.isHittable { element.tap() } else { element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
    }

    @MainActor
    private func shot(_ app: XCUIApplication, _ name: String) {
        Thread.sleep(forTimeInterval: 0.8)
        let screenshot = app.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let dir = ProcessInfo.processInfo.environment["SCREENS_DIR"] else { return }
        try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appending(path: "after-\(name).png"))
    }
}
