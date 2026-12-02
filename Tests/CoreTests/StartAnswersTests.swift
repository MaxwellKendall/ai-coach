import Foundation
import Testing
import SwiftData
@testable import AICoach

/// TKL-1174: first launch v3's four answer screens are saved where program generation reads them, and the paywall's
/// goal line is the ready program's own projection for those answers.
struct StartAnswersTests {
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }

    /// Wednesday 2 Dec 2026, noon.
    private static let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 12))!

    /// Squat 225 × 5 and a bench never done, max strength, 3 days, 60 minutes, a full gym, a sore knee.
    private static var fixture: StartAnswers {
        var answers = StartAnswers()
        answers.lifts = [StartAnswers.Lift(slug: "back-squat", weight: 225, reps: 5), StartAnswers.Lift(slug: "bench-press")]
        answers.style = .maxStrength
        answers.bodyWeight = 185
        answers.age = 34
        answers.days = [4, 0, 2]
        answers.minutes = 60
        answers.gym = .full
        answers.hurts = ["knees"]
        return answers
    }

    @MainActor @Test func eachAnswerIsSavedWhereProgramGenerationReadsIt() throws {
        let context = ModelContext(try AppSchema.container(inMemory: true))
        let profile = Profile(age: 30, weightLb: 0)
        context.insert(profile)
        try context.save()
        let answers = Self.fixture
        let program = try #require(answers.program())

        try answers.save(to: profile, in: context, now: Self.now, calendar: Self.calendar)

        #expect(profile.programSlug == program.slug)
        let settings = profile.trainingSettings
        #expect(settings.style == .powerlifting)
        #expect(settings.trainingDays == [0, 2, 4])
        #expect(settings.sessionMinutes == 60)
        #expect(settings.equipment == Set(Profile.allEquipment))
        #expect(profile.injuredAreas == ["knees"])
        #expect(settings.injuredAreas == BodyArea.muscles(for: ["knees"]))
        #expect(settings.age == 34)
        #expect(settings.bodyWeight == 185)
        // Only the lift with a recent set has a start; "Never done it" lets week 1 find it.
        #expect(profile.starts.map(\.exercise) == ["back-squat"])
        #expect(profile.starts.first?.value("load_lb") == 225)
        #expect(profile.starts.first?.value("reps") == 5)

        let goals = try context.fetch(FetchDescriptor<Goal>()).sorted { $0.metric < $1.metric }
        #expect(goals.map(\.metric) == ["back-squat.1rm_lb", "bench-press.1rm_lb"])
        let squat = goals[0], bench = goals[1]
        #expect(squat.baseline == ProgramPlan.estimatedMax(load: 225, reps: 5).rounded())
        #expect(squat.target > squat.baseline!)
        #expect(squat.deadline == profile.targetDate)
        #expect(bench.baseline == nil)
        #expect(bench.target > 0)
        #expect(goals.allSatisfy { $0.status == .active && $0.kind == .training })
    }

    @MainActor @Test func savingTwiceKeepsOneGoalPerLift() throws {
        let context = ModelContext(try AppSchema.container(inMemory: true))
        let profile = Profile(age: 30, weightLb: 0)
        context.insert(profile)
        try Self.fixture.save(to: profile, in: context, now: Self.now, calendar: Self.calendar)
        try Self.fixture.save(to: profile, in: context, now: Self.now, calendar: Self.calendar)
        #expect(try context.fetch(FetchDescriptor<Goal>()).count == 2)
    }

    @Test func thePaywallsGoalLineIsTheProjection() throws {
        let answers = Self.fixture
        let program = try #require(answers.program())
        let recent = StartingSet.recent("back-squat", weight: 225, reps: 5, perHand: false)
        let projection = try #require(program.projection(days: 3, deloads: answers.deloads(program), recent: recent, lift: "back-squat"))
        let line = try #require(answers.goalLine(now: Self.now, calendar: Self.calendar))
        #expect(line.exercise == "back-squat")
        #expect(line.lift == "Back Squat")
        #expect(line.target == projection.end)
        let end = Self.calendar.date(byAdding: .day, value: 7 * program.weeks - 1, to: Week.start(of: Self.now, calendar: Self.calendar))!
        #expect(line.date == end)
        #expect(line.sentence(calendar: Self.calendar) == "A plan that adapts until you hit Back Squat \(Int(projection.end)) lb by \(end.formatted(.dateTime.month(.abbreviated).day())), for under $1 a week.")
    }

    @Test func theGoalLineFollowsTheFirstGoalLiftTheProgramHas() throws {
        var answers = Self.fixture
        answers.lifts = [StartAnswers.Lift(slug: "deadlift", weight: 315, reps: 3)]
        let line = try #require(answers.goalLine(now: Self.now, calendar: Self.calendar))
        #expect(line.exercise == "deadlift")
        let program = try #require(answers.program())
        let projection = program.projection(days: 3, deloads: answers.deloads(program),
                                            recent: StartingSet.recent("deadlift", weight: 315, reps: 3, perHand: false), lift: "deadlift")
        #expect(line.target == projection?.end)
    }

    @Test func answersPickTheEquipmentAndStyle() {
        #expect(StartAnswers.Gym.full.equipment == Profile.allEquipment)
        #expect(StartAnswers.Gym.homeBarbell.equipment == ["barbell", "rack", "bench", "dumbbells", "pull_up_bar"])
        #expect(StartAnswers.Gym.dumbbells.equipment == ["dumbbells"])
        #expect(StartAnswers.Gym.none.equipment == [])
        #expect(StartAnswers.Style.strengthAndSize.training == .powerbuilding)
        #expect(StartAnswers.Style.maxStrength.training == .powerlifting)
        #expect(StartAnswers.Style.size.training == .hypertrophy)
    }

    @Test func upToTwoGoalLifts() {
        var answers = StartAnswers()
        answers.toggle("back-squat")
        answers.toggle("bench-press")
        answers.toggle("deadlift")
        #expect(answers.lifts.map(\.slug) == ["back-squat", "bench-press"])
        answers.toggle("back-squat")
        #expect(answers.lifts.map(\.slug) == ["bench-press"])
    }

    @Test func answersAreReady() {
        var answers = StartAnswers()
        #expect(!answers.hasGoal)
        answers.toggle("deadlift")
        #expect(answers.hasGoal)
        // TKL-1175: a picked lift starts with a set on its steppers; without one it isn't answered.
        answers.lifts[0] = StartAnswers.Lift(slug: "deadlift")
        #expect(!answers.hasNumbers)
        answers.bodyWeight = 180
        #expect(!answers.hasNumbers, "the deadlift needs a set or Never done it")
        answers.lifts[0].never = true
        #expect(!answers.hasNumbers, "no age yet")
        answers.age = 34
        #expect(answers.hasNumbers)
        answers.days = []
        #expect(!answers.hasWeek)
    }

    // MARK: TKL-1175: the prototype's copy and steppers

    @Test func pullUpsAreAnsweredInRepsAlone() {
        var answers = StartAnswers()
        answers.toggle("pull-up")
        answers.lifts[0].reps = 6
        #expect(answers.lifts[0].hasSet)
        #expect(answers.lifts[0].estimatedMax == nil)
        #expect(answers.lifts[0].estimate == "≈ 6 strict reps")
        #expect(answers.starts.first?.exercise == "pull-up")
    }

    @Test func steppersStartFromThePrototypesSets() {
        #expect(StartAnswers.Lift.starting("back-squat") == StartAnswers.Lift(slug: "back-squat", weight: 185, reps: 5))
        #expect(StartAnswers.Lift.starting("bench-press") == StartAnswers.Lift(slug: "bench-press", weight: 155, reps: 5))
        #expect(StartAnswers.Lift.starting("deadlift") == StartAnswers.Lift(slug: "deadlift", weight: 225, reps: 5))
        #expect(StartAnswers.Lift.starting("standing-military-press") == StartAnswers.Lift(slug: "standing-military-press", weight: 95, reps: 5))
        #expect(StartAnswers.Lift.starting("pull-up") == StartAnswers.Lift(slug: "pull-up", reps: 6))
        var answers = StartAnswers()
        answers.toggle("deadlift")
        #expect(answers.lifts[0] == StartAnswers.Lift.starting("deadlift"))
    }

    @Test func estimatesReadAsThePrototype() {
        let squat = StartAnswers.Lift(slug: "back-squat", weight: 155, reps: 5)
        #expect(squat.estimate == "≈ \(Int(TrainingGenerator.roundTo5(squat.estimatedMax!))) lb max")
        #expect(StartAnswers.Lift(slug: "deadlift", never: true).estimate == "Week 1 finds your start.")
    }

    @Test func dayHints() {
        #expect(StartAnswers.dayHint(0) == "Pick at least two days.")
        #expect(StartAnswers.dayHint(1) == "Two or more moves you faster.")
        #expect(StartAnswers.dayHint(3) == "3 days: full body.")
        #expect(StartAnswers.dayHint(4) == "4 days: upper and lower.")
        #expect(StartAnswers.dayHint(5) == "5 days: two of them lighter.")
    }

    @Test func hurtHintNamesTheAreas() {
        var answers = StartAnswers()
        #expect(answers.hurtHint == nil)
        answers.hurts = ["knees"]
        #expect(answers.hurtHint == "We’ll train around your knee.")
        answers.hurts = ["knees", "shoulders"]
        #expect(answers.hurtHint == "We’ll train around your shoulder and knee.")
    }

    // MARK: TKL-1183: verify follow-ups from TKL-1174

    @MainActor @Test func anOverheadPressGoalIsAGoalOption() throws {
        let option = try #require(GoalOption.all.first { $0.metric == "standing-military-press.1rm_lb" })
        #expect(option.exercise == "standing-military-press")
        #expect(option.measure == .load)
        #expect(option.unit == "lb")
        #expect(option.name == "Overhead press max")
        #expect(option.title(target: 135) == "Press 135")
        let goal = Goal(kind: .training, metric: "standing-military-press.1rm_lb", target: 135, unit: "lb")
        #expect(Planner.goalLines([goal]) == ["Press 135"])
    }

    @MainActor @Test func aPullUpSetIsSavedAsRepsWithoutAWeight() throws {
        let context = ModelContext(try AppSchema.container(inMemory: true))
        let profile = Profile(age: 30, weightLb: 0)
        context.insert(profile)
        try context.save()
        var answers = Self.fixture
        answers.lifts = [StartAnswers.Lift(slug: "pull-up", reps: 8)]
        #expect(answers.lifts[0].hasSet, "no weight needed")
        #expect(answers.lifts[0].estimate == "≈ 8 strict reps")
        #expect(answers.hasNumbers)

        try answers.save(to: profile, in: context, now: Self.now, calendar: Self.calendar)

        #expect(profile.starts.map(\.exercise) == ["pull-up"])
        #expect(profile.starts.first?.value("reps") == 8)
        #expect(profile.starts.first?.value("load_lb") == nil)
        let goals = try context.fetch(FetchDescriptor<Goal>())
        #expect(goals.map(\.metric) == ["pull-up.reps"])
        #expect(goals.first?.baseline == 8)
        #expect(goals.first?.unit == "reps")
    }

    @Test func aDumbbellProgramsGoalLineIsPerHand() throws {
        var answers = Self.fixture
        answers.gym = .dumbbells
        answers.lifts = [StartAnswers.Lift(slug: "bench-press", never: true)]
        let program = try #require(answers.program())
        let line = try #require(answers.goalLine(now: Self.now, calendar: Self.calendar))
        let projection = try #require(program.projection(days: answers.days.count, deloads: answers.deloads(program)))
        #expect(line.exercise == projection.exercise)
        #expect(projection.perHand)
        #expect(line.perHand)
        #expect(line.phrase(calendar: Self.calendar).contains("\(Int(line.target.rounded())) lb/hand by "))
    }

    @Test func aGoalLinesUnitIsPerHandOnlyWhenTheProjectionIs() throws {
        let date = Self.now
        let barbell = StartAnswers.GoalLine(exercise: "back-squat", lift: "Back Squat", from: 200, target: 250, date: date)
        #expect(!barbell.perHand)
        #expect(barbell.phrase(calendar: Self.calendar).hasPrefix("Back Squat 250 lb by "))
        let dumbbell = StartAnswers.GoalLine(exercise: "dumbbell-bench-press", lift: "Dumbbell Bench Press", from: 40, target: 55,
                                             date: date, perHand: true)
        #expect(dumbbell.phrase(calendar: Self.calendar).hasPrefix("Dumbbell Bench Press 55 lb/hand by "))
        // A goal line saved before TKL-1183 (no perHand key) still decodes, as lb.
        let old = try JSONEncoder().encode(barbell)
        var json = try #require(JSONSerialization.jsonObject(with: old) as? [String: Any])
        json.removeValue(forKey: "perHand")
        let decoded = try JSONDecoder().decode(StartAnswers.GoalLine.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded == barbell)
        let roundTrip = try JSONDecoder().decode(StartAnswers.GoalLine.self, from: JSONEncoder().encode(dumbbell))
        #expect(roundTrip.perHand)
    }
}
