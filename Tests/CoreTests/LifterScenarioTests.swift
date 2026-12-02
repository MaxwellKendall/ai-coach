import Foundation
import SwiftData
import Testing
@testable import AICoach

/// TKL-751: a Lifter Pro's weeks, driven end to end through the app's own store and `Planner`, one test per scenario,
/// so "what happens when…" has an answer that runs. No network and no model: the week's designer is `StubDesigner`,
/// which records every prompt it is sent; each test attaches what the designer was told, so a run's results show it.
/// How a live model answers the same notes is the week eval's job (`scripts/week-eval.sh`, WeekDesignEvals).
///
/// Run just these: `npm run scenarios` (or `-only-testing:AICoachTests/LifterScenarioTests`).
///
/// The lifter: 36, 200 lb, three full-gym days a week, goal "Bench 225" (started at 185). Last week was planned by
/// code and logged set by set, with a twist per scenario and a note on the lift it's about; this week is then
/// designed for Lifter Pro the way the app does it.
@MainActor
struct LifterScenarioTests {
    /// The context doesn't retain its container, so the test keeps it.
    private let container = try! AppSchema.container(inMemory: true)
    private let calendar = Calendar.current
    /// The week being designed: this one (weeks run Sunday to Saturday), so last week's logs and notes are past.
    private var week: Date { Week.start(of: .now, calendar: calendar) }
    private var lastWeek: Date { calendar.date(byAdding: .day, value: -7, to: week)! }

    enum Twist {
        /// Every set as planned at RPE 8.
        case typical
        /// Bench's last two sets two reps short at RPE 10, in its last session of the week.
        case benchTooHard
        /// The same in both of the week's bench sessions.
        case benchTooHardTwice
        /// Bench two reps over on every set at RPE 6.
        case benchTooEasy
        /// Everything as planned; squats hurt the knee.
        case kneeHurts
    }

    struct Lifter {
        let context: ModelContext
        let templates: [Template]
        /// Last week as code planned it, warm-ups left out.
        let lastWeek: [PlannedWorkout]

        func template(_ slug: String) throws -> Template { try #require(templates.first { $0.slug == slug }) }
    }

    // MARK: Driving the app

    /// A complete profile with a bench goal, last week planned and logged with `twist` and `note` (on that lift's
    /// last session), and this week planned by code, not yet designed.
    private func lifter(_ twist: Twist, note: (lift: String, text: String)? = nil) throws -> Lifter {
        let context = container.mainContext
        try Seeder.seed(context)
        context.insert(Profile(age: 36, weightLb: 200))
        // The seed brings the author's goals; this lifter has one.
        for goal in try context.fetch(FetchDescriptor<Goal>()) { context.delete(goal) }
        let goal = Goal(kind: .training, metric: "bench-press.1rm_lb", target: 225, unit: "lb")
        goal.baseline = 185
        context.insert(goal)
        try context.save()
        let templates = try context.fetch(FetchDescriptor<Template>())
        let last = try #require(try Planner.generate(weekOf: lastWeek, in: context))
        let planned = Planner.workouts(last, templates: templates).filter { $0.note != TrainingGenerator.warmupNote }
        let ids = Dictionary(templates.map { ($0.slug, $0.id) }, uniquingKeysWith: { first, _ in first })
        let lastBench = planned.filter { $0.exercise == "bench-press" }.map(\.date).max()
        // The note goes on the lift's last session of the week, where it's freshest.
        let noteDay = planned.filter { $0.exercise == note?.lift }.map(\.date).max()
        var noted = false
        for row in planned {
            let sets = Int(row.target("sets") ?? 0)
            for set in 0..<sets {
                var reps = row.target("reps") ?? 5
                var rpe = 8.0
                switch twist {
                case .benchTooHard where row.exercise == "bench-press" && row.date == lastBench && set >= sets - 2,
                     .benchTooHardTwice where row.exercise == "bench-press" && set >= sets - 2:
                    reps = max(1, reps - 2); rpe = 10
                case .benchTooEasy where row.exercise == "bench-press": reps += 2; rpe = 6
                default: break
                }
                var measurements = [Measurement(metric: "reps", value: reps, unit: "reps"), Measurement(metric: "rpe", value: rpe, unit: "RPE")]
                if let load = row.target("load_lb") { measurements.insert(Measurement(metric: "load_lb", value: load, unit: "lb"), at: 0) }
                let text = !noted && row.exercise == note?.lift && row.date == noteDay ? note?.text ?? "" : ""
                if !text.isEmpty { noted = true }
                context.insert(LogEntry(kind: .workout, timestamp: row.date.addingTimeInterval(3600 + Double(set) * 180),
                                        templateRef: ids[row.exercise], measurements: measurements, note: text))
            }
        }
        if let note { #expect(noted, "last week had no \(note.lift) to write the note on") }
        try context.save()
        #expect(try Planner.generate(weekOf: week, in: context) != nil)
        return Lifter(context: context, templates: templates, lastWeek: planned)
    }

    /// This week designed as Lifter Pro's is (`Planner.design`), and what the designer was told: the request, each
    /// main lift's decided step, and the prompt, attached to the test.
    private func design(_ lifter: Lifter, scenario: String) async throws
        -> (request: ProgramDesigner.Request, steps: [String: Progression.Step], prompt: String) {
        let stub = StubDesigner.week(of: week, in: lifter.context)
        #expect(await Planner.design(weekOf: week, in: lifter.context, model: stub))
        let prompt = try #require(stub.calls.prompts.withLock { $0 }.last)
        var request = try #require(Planner.designRequest(weekOf: week, in: lifter.context))
        let rules = Progression.Rules(tier: AgeTier.of(age: 36))
        request.progression = await Progression.decided(request, by: rules)
        let steps = Dictionary(Progression.lifts(request).map { ($0.exercise, rules.step($0)) }, uniquingKeysWith: { first, _ in first })
        Attachment.record(prompt, named: "\(scenario) - designer prompt.txt")
        return (request, steps, prompt)
    }

    private func topSet(_ request: ProgramDesigner.Request, _ exercise: String) -> Progression.Decision? {
        request.progression.first { $0.exercise == exercise }
    }

    private func lastLoad(_ lifter: Lifter, _ exercise: String) -> Double? {
        lifter.lastWeek.filter { $0.exercise == exercise }.compactMap { $0.target("load_lb") }.max()
    }

    // MARK: 1. How a new week gets generated

    /// 1.4: notes are typical. Every main lift did its reps under the effort cap, so each adds load (more when it's
    /// behind its goal's line), the designer is told the goal and the notes, and the model's week lands.
    @Test func typicalNotesProgressEveryMainLiftTowardTheGoals() async throws {
        let lifter = try lifter(.typical, note: ("bench-press", "Felt solid, good bar speed"))
        let (request, steps, prompt) = try await design(lifter, scenario: "1.4 typical")
        #expect(!steps.isEmpty)
        for (lift, step) in steps { #expect([.add, .addMore].contains(step), "\(lift) was \(step)") }
        let bench = try #require(topSet(request, "bench-press"))
        let last = try #require(lastLoad(lifter, "bench-press"))
        #expect(ProgramPlan.estimatedMax(load: bench.load, reps: bench.reps) > ProgramPlan.estimatedMax(load: last, reps: 5) - 1)
        #expect(prompt.contains("Goals: Bench 225."))
        #expect(prompt.contains("Bench Press: Felt solid, good bar speed"))
        #expect(prompt.contains("Main lifts' top sets this week, decided from how they went"))
        let plan = try #require(try Planner.plan(weekOf: week, in: lifter.context))
        #expect(plan.designedBy == "model" && plan.designs == 1)
    }

    /// 1.1: a note says bench was too hard, and the log agrees (Friday's last two sets short at RPE 10). Bench holds
    /// its load; the other lifts still go up; the note reaches the designer next to bench's held top set.
    @Test func benchTooHardHoldsBenchAndTellsTheDesignerWhy() async throws {
        let lifter = try lifter(.benchTooHard, note: ("bench-press", "Way too heavy, couldn't finish the last two sets"))
        let (request, steps, prompt) = try await design(lifter, scenario: "1.1 bench too hard")
        #expect(steps["bench-press"] == .hold)
        for (lift, step) in steps where lift != "bench-press" { #expect([.add, .addMore].contains(step), "\(lift) was \(step)") }
        let bench = try #require(topSet(request, "bench-press"))
        #expect(bench.step == .hold)
        #expect(prompt.contains("Bench Press: hold → top set"))
        #expect(prompt.contains("Bench Press: Way too heavy, couldn't finish the last two sets"))
        let last = try #require(lastLoad(lifter, "bench-press"))
        #expect(prompt.contains("Bench Press planned \(Coach.number(last)) × 5, did \(Coach.number(last)) × 3 at RPE 10."))
    }

    /// 1.1, twice running: short in both of the week's bench sessions backs bench off 10%.
    @Test func benchTooHardTwiceRunningBacksBenchOff() async throws {
        let lifter = try lifter(.benchTooHardTwice, note: ("bench-press", "Way too heavy again"))
        let (request, steps, prompt) = try await design(lifter, scenario: "1.1b bench too hard twice")
        #expect(steps["bench-press"] == .backOff)
        let bench = try #require(topSet(request, "bench-press"))
        let last = try #require(lastLoad(lifter, "bench-press"))
        #expect(bench.load < last)
        #expect(prompt.contains("Bench Press: back off → top set"))
    }

    /// 1.2: a note says bench was too easy, and the log agrees (two reps over at RPE 6). Bench goes up.
    @Test func benchTooEasyAddsToBench() async throws {
        let lifter = try lifter(.benchTooEasy, note: ("bench-press", "Felt easy, could have done more"))
        let (request, steps, prompt) = try await design(lifter, scenario: "1.2 bench too easy")
        #expect([.add, .addMore].contains(steps["bench-press"]))
        let bench = try #require(topSet(request, "bench-press"))
        let last = try #require(lastLoad(lifter, "bench-press"))
        #expect(bench.estimatedMax > ProgramPlan.estimatedMax(load: last, reps: 5))
        #expect(prompt.contains("Bench Press: Felt easy, could have done more"))
    }

    /// 1.2, the other half: the note alone doesn't move the load. "Felt easy" on a week logged as planned at RPE 8 is
    /// the same step as a typical week; the rule table reads reps and effort, and only the designer reads the words.
    @Test func aTooEasyNoteWithoutTheLogToShowItIsAnOrdinaryAdd() async throws {
        let lifter = try lifter(.typical, note: ("bench-press", "Felt easy, could have done more"))
        let (_, steps, prompt) = try await design(lifter, scenario: "1.2b too easy, note only")
        #expect([.add, .addMore].contains(steps["bench-press"]))
        #expect(prompt.contains("Bench Press: Felt easy, could have done more"))
    }

    /// 1.3: a note says squats hurt the knee. Squat's decided top set no longer binds the week (the designer is told
    /// to hold or ease a lift whose notes report pain, and says so); bench is still held to its own. Asking for the
    /// knee directly (Adjust › injury, or a redo "my knee hurts") swaps the squat out.
    @Test func aKneeNoteFreesSquatFromItsTopSetAndAnInjurySwapsItOut() async throws {
        let lifter = try lifter(.kneeHurts, note: ("back-squat", "Knee hurts at the bottom, worse on the last set"))
        let (request, _, prompt) = try await design(lifter, scenario: "1.3 knee hurts")
        #expect(ProgramDesigner.sore("back-squat", request))
        #expect(!ProgramDesigner.sore("bench-press", request))
        let held = Set(ProgramDesigner.decisions(request).map(\.exercise))
        #expect(!held.contains("back-squat"))
        #expect(held.contains("bench-press"))
        #expect(prompt.contains("Back Squat: Knee hurts at the bottom"))
        // Bench keeps its top set in the prompt; squat's is left out, so the designer chooses how to ease it.
        #expect(prompt.contains("Bench Press: add → top set") || prompt.contains("Bench Press: add more → top set"))
        #expect(!prompt.contains("Back Squat: add"))
        #expect(prompt.contains("unless their notes report pain in that lift: then hold it or ease it"))

        // The code path the app's Adjust › "Something hurts" › Knees runs on this week.
        let plan = try #require(try Planner.plan(weekOf: week, in: lifter.context))
        let week = TrainingWeek(workouts: Planner.workouts(plan, templates: lifter.templates), deload: false, warnings: [])
        #expect(week.workouts.contains { $0.exercise == "back-squat" })
        let profile = try #require(try lifter.context.fetch(FetchDescriptor<Profile>()).first)
        let eased = TrainingAdjuster.injury(week, areas: BodyArea.muscles(for: ["knees"]), label: "knee",
                                            settings: profile.trainingSettings, catalog: Planner.catalog(lifter.templates))
        #expect(!eased.workouts.contains { $0.exercise == "back-squat" })
        #expect(eased.workouts.contains { $0.adjustedReason?.hasPrefix("knee injury") == true })
    }

    // MARK: 2. How goals get updated

    /// 2.1: "Bench 225". A goal stores only where it started and its target; where it is now is read from the log, so
    /// an ordinary heavier session moves it, and so does a test from the goal card's Update (a log row marked as a
    /// test, kept out of the day's session). The target changes only when they change it.
    /// 2.2: a solo lifter gets no notification for either; there's no local one for goals. Only a coach is told, when
    /// a client records a test ("Sam recorded a test", infra/lambda/push.ts, covered by infra/test/push.test.ts).
    @Test func aBenchGoalMovesWithTheLogAndATest() async throws {
        let lifter = try lifter(.typical)
        func current() throws -> Double? {
            let entries = try lifter.context.fetch(FetchDescriptor<LogEntry>())
            return GoalProgress.current("bench-press.1rm_lb", sets: Planner.loggedSets(entries, templates: lifter.templates),
                                        weighIns: [], since: .distantPast)
        }
        let fromSessions = try #require(try current())
        let last = try #require(lastLoad(lifter, "bench-press"))
        #expect(fromSessions >= ProgramPlan.estimatedMax(load: last, reps: 1).rounded())

        let option = try #require(GoalOption.all.first { $0.metric == "bench-press.1rm_lb" })
        try GoalUpdate.save(option, .lift(load: 210, reps: 3), note: "Tested after warm-ups", in: lifter.context)
        let tested = try #require(try current())
        #expect(tested == ProgramPlan.estimatedMax(load: 210, reps: 3).rounded())
        #expect(tested > fromSessions)
        let test = try #require(try lifter.context.fetch(FetchDescriptor<LogEntry>()).first { GoalUpdate.isTest($0.measurements) })
        #expect(test.templateRef == (try lifter.template("bench-press")).id)
        let goal = try #require(try lifter.context.fetch(FetchDescriptor<Goal>()).first)
        #expect(goal.target == 225 && goal.baseline == 185 && goal.status == .active)
        #expect(Planner.goalLines([goal]) == ["Bench 225"])
    }

    // MARK: 3. Reorganizing a week

    /// 3.1: they missed Monday. Today offers "Train this today" on the missed card: the session as it is, today,
    /// nothing else moves (TodayScreen.pastActions). Adjust › Move puts a session on another day only when it lands 48 h
    /// or more from every other session sharing a movement, accessories included. This lifter's Mon/Wed/Fri full-body
    /// week has a dumbbell row and core work in every session, so a missed Monday fits nowhere else this week: every
    /// move is refused and the plan stays as it was.
    @Test func aMissedMondayCantMoveInAFullBodyWeekSoItsTrainedToday() throws {
        let lifter = try lifter(.typical)
        let plan = try #require(try Planner.plan(weekOf: week, in: lifter.context))
        let catalog = Dictionary(Planner.catalog(lifter.templates).map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
        let rows = Planner.workouts(plan, templates: lifter.templates)
        #expect(Set(rows.map { Week.day(of: $0.date, calendar: calendar) }) == [0, 2, 4])
        let monday = Week.date(0, in: week, calendar: calendar)
        let missed = try #require(rows.first { calendar.isDate($0.date, inSameDayAs: monday) }?.date)
        let before = plan.items.map(\.id)
        // Tuesday to Saturday (day numbers 1–5), at the session's usual time.
        for day in 1...5 {
            let time = calendar.dateComponents([.hour, .minute], from: missed)
            let target = calendar.date(bySettingHour: time.hour ?? 7, minute: time.minute ?? 0, second: 0,
                                       of: Week.date(day, in: week, calendar: calendar))!
            let moved = Planner.adjust(plan, templates: lifter.templates, today: monday, calendar: calendar) { week in
                TrainingAdjuster.reschedule(week, from: missed, to: target) { catalog[$0]?.pattern }
            }
            #expect(moved == nil, "Monday's session moved to day \(day)")
        }
        #expect(plan.items.map(\.id) == before)

        // The rule itself: without the shared accessories, Monday's squat day moves to Tuesday, a day clear of Wednesday's
        // bench and deadlift, and its rows say where they came from.
        let mains = TrainingWeek(workouts: rows.filter { $0.main }, deload: false, warnings: [])
        let tuesday = calendar.date(byAdding: .day, value: 1, to: missed)!
        let rescheduled = try #require(TrainingAdjuster.reschedule(mains, from: missed, to: tuesday) { catalog[$0]?.pattern })
        let onTuesday = rescheduled.workouts.filter { $0.date == tuesday }
        #expect(!onTuesday.isEmpty && onTuesday.allSatisfy { $0.adjustedReason == "moved from Monday" })
    }
}
