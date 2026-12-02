import Foundation

/// TKL-1174 (first launch v3, the TKL-1173 design): the four answer screens of the "train on your own" door. Only what
/// program generation reads: goal lifts and style, a recent set per lift, body weight and age, the training days and
/// session length, the equipment and anything that hurts. Pure, so the picks and the paywall's goal line are tested;
/// `save(to:in:)` writes them to the profile.
struct StartAnswers: Codable, Equatable, Sendable {
    /// The goal screen's style.
    enum Style: String, Codable, CaseIterable, Sendable {
        case strengthAndSize, maxStrength, size

        var training: TrainingStyle {
            switch self {
            case .strengthAndSize: .powerbuilding
            case .maxStrength: .powerlifting
            case .size: .hypertrophy
            }
        }

        var title: String {
            switch self {
            case .strengthAndSize: "Strength and size"
            case .maxStrength: "Max strength"
            case .size: "Size"
            }
        }
    }

    /// The gym screen's equipment preset.
    enum Gym: String, Codable, CaseIterable, Sendable {
        case full, homeBarbell, dumbbells, none

        var equipment: [String] {
            switch self {
            case .full: Profile.allEquipment
            case .homeBarbell: ["barbell", "rack", "bench", "dumbbells", "pull_up_bar"]
            case .dumbbells: ["dumbbells"]
            case .none: []
            }
        }

        var title: String {
            switch self {
            case .full: "Full gym"
            case .homeBarbell: "Home: barbell and rack"
            case .dumbbells: "Dumbbells only"
            case .none: "No equipment"
            }
        }
    }

    /// A goal lift and its recent set; `never` is "Never done it" (week 1 finds the start).
    struct Lift: Codable, Equatable, Sendable {
        var slug: String
        var weight: Double?
        var reps: Double?
        var never = false

        init(slug: String, weight: Double? = nil, reps: Double? = nil, never: Bool = false) {
            self.slug = slug
            self.weight = weight
            self.reps = reps
            self.never = never
        }

        /// TKL-1175: a pull-up's set is its reps alone; every other lift needs a weight too.
        var hasSet: Bool { !never && (reps ?? 0) > 0 && (StartAnswers.isReps(slug) || (weight ?? 0) > 0) }
        var isAnswered: Bool { never || hasSet }

        /// The recent set's estimated max, nil without one (and for pull-ups, counted in reps).
        var estimatedMax: Double? {
            guard hasSet, !StartAnswers.isReps(slug), let weight, let reps else { return nil }
            return ProgramPlan.estimatedMax(load: weight, reps: reps)
        }

        /// TKL-1175 (the prototype's steppers): where a goal lift's set starts when it's picked.
        static func starting(_ slug: String) -> Lift {
            switch slug {
            case "back-squat": Lift(slug: slug, weight: 185, reps: 5)
            case "bench-press": Lift(slug: slug, weight: 155, reps: 5)
            case "deadlift": Lift(slug: slug, weight: 225, reps: 5)
            case "standing-military-press": Lift(slug: slug, weight: 95, reps: 5)
            case "pull-up": Lift(slug: slug, reps: 6)
            default: Lift(slug: slug, weight: 45, reps: 5)
            }
        }

        /// The live line under the steppers: "≈ 180 lb max", "≈ 6 strict reps", or week 1 finding the start.
        var estimate: String? {
            if never { return "Week 1 finds your start." }
            if StartAnswers.isReps(slug) { return (reps ?? 0) > 0 ? "≈ \(Int(reps ?? 0)) strict reps" : nil }
            return estimatedMax.map { "≈ \(Int(TrainingGenerator.roundTo5($0))) lb max" }
        }
    }

    /// TKL-1175: what the week screen says under the days.
    static func dayHint(_ count: Int) -> String {
        switch count {
        case 0: "Pick at least two days."
        case 1: "Two or more moves you faster."
        default: "\(count) days: \(count >= 5 ? "two of them lighter" : count == 4 ? "upper and lower" : "full body")."
        }
    }

    /// TKL-1175: "We’ll train around your knee.", the areas in the screen's order; nil for nothing.
    var hurtHint: String? {
        let names = Self.areas.filter { hurts.contains($0.key) }.map { $0.name.lowercased() }
        return names.isEmpty ? nil : "We’ll train around your \(names.joined(separator: " and "))."
    }

    /// The goal screen's lifts, in this order.
    static let goalLifts: [(slug: String, name: String)] = [
        ("back-squat", "Back Squat"), ("bench-press", "Bench Press"), ("deadlift", "Deadlift"),
        ("standing-military-press", "Overhead Press"), ("pull-up", "Pull-up"),
    ]
    static let maxLifts = 2
    static let minuteChoices = [30, 45, 60, 75, 90]
    /// The gym screen's areas, as `BodyArea` keys.
    static let areas: [(key: String, name: String)] = [
        ("shoulders", "Shoulder"), ("lower_back", "Lower back"), ("knees", "Knee"), ("hips", "Hip"), ("elbows", "Elbow"),
        ("wrists", "Wrist"),
    ]

    /// "Back Squat"; a lift off the goal screen by its slug's words ("goblet-squat" → "Goblet Squat").
    static func name(_ slug: String) -> String {
        goalLifts.first { $0.slug == slug }?.name ?? slug.split(separator: "-").map { $0.capitalized }.joined(separator: " ")
    }

    var lifts: [Lift] = []
    var style: Style = .strengthAndSize
    var bodyWeight: Double?
    /// Nil until they've said it.
    var age: Int?
    /// 0 = Monday.
    var days: [Int] = [0, 2, 4]
    var minutes = 60
    var gym: Gym = .full
    /// `BodyArea` keys; empty is "nothing".
    var hurts: Set<String> = []

    /// Picks or unpicks a goal lift; a third is ignored.
    mutating func toggle(_ slug: String) {
        if let index = lifts.firstIndex(where: { $0.slug == slug }) {
            lifts.remove(at: index)
        } else if lifts.count < Self.maxLifts {
            lifts.append(Lift.starting(slug))
        }
    }

    var hasGoal: Bool { !lifts.isEmpty }
    var hasNumbers: Bool { lifts.allSatisfy(\.isAnswered) && (bodyWeight ?? 0) > 0 && (13...90).contains(age ?? 0) }
    var hasWeek: Bool { !days.isEmpty }

    /// Pull-ups are counted in reps, not a max.
    static func isReps(_ slug: String) -> Bool { slug == "pull-up" }

    // MARK: The program

    /// The ready program that fits: their equipment and number of days, their style, and whether they've lifted.
    func program(in programs: [ReadyProgram] = ReadyProgram.all) -> ReadyProgram? {
        let lifted: Bool? = lifts.contains(where: \.hasSet) ? true : nil
        let goal: ReadyProgram.Goal = style == .size ? .muscle : .strength
        return ReadyProgram.matches(have: Set(gym.equipment), days: max(days.count, 1), goal: goal, lifted: lifted, in: programs).first
            ?? programs.first
    }

    /// Recent sets, as the program's first sessions are dosed from (`Profile.starts`).
    var starts: [StartingSet] {
        lifts.filter(\.hasSet).map { lift in
            Self.isReps(lift.slug)
                ? StartingSet(exercise: lift.slug, measurements: [Measurement(metric: "reps", value: lift.reps ?? 0, unit: "reps")])
                : StartingSet.recent(lift.slug, weight: lift.weight ?? 0, reps: lift.reps ?? 0, perHand: false)
        }
    }

    /// The program's deload weeks at their age, as `Profile.program` will have them.
    func deloads(_ program: ReadyProgram) -> Set<Int> {
        let plan = ProgramPlan.weeks(count: program.weeks, deloadEvery: AgeTier.of(age: age ?? 0).deloadEveryWeeks)
        return Set(plan.indices.filter { plan[$0].kind == .deload })
    }

    /// The program's last day when it starts `now`, as `Planner.start` sets `Profile.targetDate`.
    static func end(of program: ReadyProgram, now: Date, calendar: Calendar) -> Date {
        calendar.date(byAdding: .day, value: 7 * program.weeks - 1, to: Week.start(of: now, calendar: calendar))!
    }

    // MARK: The paywall's goal

    /// "Back Squat 250 lb by Mar 1" ("… lb/hand …" for dumbbells): the ready program's projection (`ReadyProgram.projection`) for the first goal lift
    /// it trains as a main lift, else for its own main lift. Nil for a program with no load to promise.
    struct GoalLine: Codable, Equatable, Sendable {
        var exercise: String
        var lift: String
        var from: Double
        var target: Double
        var date: Date
        /// TKL-1183: a dumbbell program's load is a hand's ("55 lb/hand").
        var perHand = false

        init(exercise: String, lift: String, from: Double, target: Double, date: Date, perHand: Bool = false) {
            self.exercise = exercise
            self.lift = lift
            self.from = from
            self.target = target
            self.date = date
            self.perHand = perHand
        }

        /// A line saved before TKL-1183 has no `perHand`: it was a barbell's.
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            exercise = try container.decode(String.self, forKey: .exercise)
            lift = try container.decode(String.self, forKey: .lift)
            from = try container.decode(Double.self, forKey: .from)
            target = try container.decode(Double.self, forKey: .target)
            date = try container.decode(Date.self, forKey: .date)
            perHand = try container.decodeIfPresent(Bool.self, forKey: .perHand) ?? false
        }

        /// "lb", or "lb/hand" for a dumbbell program.
        var unit: String { perHand ? "lb/hand" : "lb" }

        func sentence(calendar: Calendar = .current) -> String {
            "A plan that adapts until you hit \(phrase(calendar: calendar)), for under $1 a week."
        }

        /// "Back Squat 250 lb by Mar 1", the part of the sentence in the plate colour (TKL-1175).
        func phrase(calendar: Calendar = .current) -> String {
            "\(lift) \(Int(target.rounded())) \(unit) by \(dateText(calendar: calendar))"
        }

        func dateText(calendar: Calendar = .current) -> String {
            var style = Date.FormatStyle.dateTime.month(.abbreviated).day()
            style.calendar = calendar
            style.timeZone = calendar.timeZone
            return date.formatted(style)
        }
    }

    func goalLine(now: Date = .now, calendar: Calendar = .current) -> GoalLine? {
        guard let program = program(), let projection = projection(program) else { return nil }
        return GoalLine(exercise: projection.exercise, lift: Self.name(projection.exercise), from: projection.from, target: projection.end,
                        date: Self.end(of: program, now: now, calendar: calendar), perHand: projection.perHand)
    }

    private func projection(_ program: ReadyProgram) -> ReadyProgram.Projection? {
        let recents = starts
        for lift in lifts where program.mainItem(lift.slug) != nil {
            if let projection = program.projection(days: days.count, deloads: deloads(program),
                                                   recent: recents.first { $0.exercise == lift.slug }, lift: lift.slug) {
                return projection
            }
        }
        let main = program.mainLift?.exercise
        return program.projection(days: days.count, deloads: deloads(program), recent: recents.first { $0.exercise == main })
    }

    // MARK: Goals

    /// A goal per lift: its max from the recent set, and a target. The projected lift's target is the projection's gain
    /// on that max; the others gain 1% a week of the program (at most 25%), or start from the age tier's multiple of
    /// body weight when never done.
    func goals(now: Date = .now, calendar: Calendar = .current) -> [(metric: String, unit: String, baseline: Double?, target: Double)] {
        guard let program = program() else { return [] }
        let line = goalLine(now: now, calendar: calendar)
        let tier = GoalSuggestions.tier(age: age ?? 35)
        let gain = min(1.25, 1 + 0.01 * Double(program.weeks))
        return lifts.compactMap { lift in
            if Self.isReps(lift.slug) {
                let start = lift.hasSet ? lift.reps : nil
                let target = start.map { min($0 * 2, $0 + (Double(program.weeks) / 2).rounded(.down)) } ?? Double(tier.pullUps)
                return ("\(lift.slug).reps", "reps", start, target)
            }
            let max = lift.estimatedMax?.rounded()
            var target: Double?
            if let line, line.exercise == lift.slug, line.target > 0 {
                target = max.map { $0 * line.target / Swift.max(line.from, 1) }
                    ?? ProgramPlan.estimatedMax(load: line.target, reps: 5)
            } else if let max {
                target = max * gain
            } else if let weight = bodyWeight {
                let multiple = switch lift.slug {
                case "back-squat": tier.squat
                case "deadlift": tier.hinge
                default: tier.push
                }
                target = weight * multiple
            }
            guard let target else { return nil }
            let rounded = TrainingGenerator.roundTo5(target)
            return ("\(lift.slug).1rm_lb", "lb", max, Swift.max(rounded, (max ?? 0) + 5))
        }
    }
}
