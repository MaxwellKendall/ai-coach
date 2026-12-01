import SwiftUI
import SwiftData

/// TKL-1174 (first launch v3, approved prototype TKL-1173: https://tkl-prototypes.vercel.app/tkl-1173-first-launch-v3-8dd72f9b/):
/// the "train on your own" door after Welcome's promises. Four answer screens, only what program generation reads
/// (goal, your numbers, your week, gym and body), then one paywall with their own goal from the real projection. No
/// sign-in anywhere in it. The program and goals are saved before the paywall, so a relaunch returns to it (RootView)
/// without asking again. This is the skeleton; the look comes with TKL-1175.
struct StartFlow: View {
    @Environment(\.modelContext) private var context
    @Query private var profiles: [Profile]
    var onDone: () -> Void

    @State private var answers = StartAnswers()
    @State private var step: Step = .goal
    @State private var failure: String?

    enum Step: Int, CaseIterable {
        case goal, numbers, week, gym, paywall
    }

    private var progress: Double? {
        step == .paywall ? nil : Double(step.rawValue + 1) / Double(Step.paywall.rawValue)
    }

    var body: some View {
        VStack(spacing: 0) {
            if step != .paywall { topBar }
            screen.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .screenBackground()
        .transaction { $0.animation = nil }
        .sensoryFeedback(.selection, trigger: step)
    }

    private var topBar: some View {
        HStack(spacing: 14) {
            Button { back() } label: {
                Image(systemName: "chevron.left").font(.body.weight(.semibold)).frame(width: 44, height: 44)
            }
            .tint(.primary)
            .opacity(step == .goal ? 0 : 1)
            .disabled(step == .goal)
            .accessibilityLabel("Back")
            .accessibilityIdentifier("start.back")
            if let progress { ProgressView(value: progress).tint(Plate.current.mark) }
            Color.clear.frame(width: 44, height: 44)
        }
        .padding(.horizontal, 12)
    }

    @ViewBuilder private var screen: some View {
        switch step {
        case .goal: GoalStep(answers: $answers) { go(.numbers) }
        case .numbers: NumbersStep(answers: $answers) { go(.week) }
        case .week: WeekStep(answers: $answers) { go(.gym) }
        case .gym: GymStep(answers: $answers, failure: failure) { finish() }
        case .paywall: StartPaywall(goal: answers.goalLine(), onDone: onDone)
        }
    }

    private func go(_ next: Step) { step = next }

    /// The paywall can't be gone back from: the plan is made by then.
    private func back() {
        guard step != .paywall, let previous = Step(rawValue: step.rawValue - 1) else { return }
        step = previous
    }

    /// Saves the answers and the plan, then the paywall. Only hard mode owes it (`Monetization`); freemium's has Not Now.
    private func finish() {
        failure = nil
        do {
            let profile = profiles.first ?? {
                let profile = Profile(age: answers.age ?? 30, weightLb: answers.bodyWeight ?? 0)
                context.insert(profile)
                return profile
            }()
            try answers.save(to: profile, in: context)
            UserDefaults.standard.set(try? JSONEncoder().encode(answers.goalLine()), forKey: Self.goalKey)
            UserDefaults.standard.set(Monetization.current == .hard, forKey: Self.needsProKey)
            step = .paywall
        } catch {
            failure = "Your plan couldn’t be made. Try again."
        }
    }

    struct StartFailure: Error {}

    /// Set once the plan's made in hard mode: until Lifter Pro (or a coach), RootView keeps the paywall over the app.
    static let needsProKey = "start.needsPro"
    /// Their goal line as the paywall showed it, so the paywall shown again after a relaunch has the same goal and date.
    static let goalKey = "start.goal"

    /// The saved goal line, for RootView's paywall after a relaunch.
    static func savedGoal() -> StartAnswers.GoalLine? {
        UserDefaults.standard.data(forKey: goalKey).flatMap { try? JSONDecoder().decode(StartAnswers.GoalLine.self, from: $0) }
    }
}

extension StartAnswers {
    /// TKL-1174: every answer where program generation reads it: the ready program started on their days, length and
    /// equipment, with their style, injuries, age, body weight and recent sets on the profile, and a goal per goal lift.
    @MainActor func save(to profile: Profile, in context: ModelContext, now: Date = .now, calendar: Calendar = .current) throws {
        guard let program = program(), hasWeek else { throw StartFlow.StartFailure() }
        if let age { profile.age = age }
        if let bodyWeight { profile.weightLb = bodyWeight }
        profile.style = style.training
        profile.injuredAreas = hurts.sorted()
        try Planner.start(program, days: days, equipment: gym.equipment, starts: starts, minutes: minutes, profile: profile,
                          in: context, now: now, calendar: calendar)
        let existing = try context.fetch(FetchDescriptor<Goal>())
        for goal in goals(now: now, calendar: calendar) {
            let saved = existing.first { $0.metric == goal.metric && $0.status == .active }
            let row = saved ?? Goal(kind: .training, metric: goal.metric, target: goal.target, unit: goal.unit, now: now)
            row.target = goal.target
            row.baseline = goal.baseline
            row.deadline = profile.targetDate
            row.updatedAt = now
            if saved == nil { context.insert(row) }
        }
        try context.save()
    }
}

// MARK: - Pieces every screen shares

/// A question: its title, then its answers or inputs, and a bottom bar when there is one.
struct StartQuestion<Content: View>: View {
    let question: String
    var detail: String?
    @ViewBuilder var content: Content

    init(_ question: String, detail: String? = nil, @ViewBuilder content: () -> Content) {
        self.question = question
        self.detail = detail
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(question).font(.display(30)).fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let detail {
                    Text(detail).font(.body).foregroundStyle(Color.inkMuted).padding(.top, 8)
                }
                VStack(spacing: 10) { content }.padding(.top, 28)
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.immediately)
    }
}

/// A one-tap answer.
struct StartOption: View {
    let title: String
    var on = false
    let action: () -> Void

    init(_ title: String, on: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.on = on
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title).font(.headline).multilineTextAlignment(.leading)
                Spacer(minLength: 12)
                if on { Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(.tint) }
            }
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(Color.fill, in: .rect(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), lineWidth: 2) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The primary button at the foot of a screen, and an optional quiet one under it.
struct StartBar: View {
    let title: String
    var enabled = true
    var id = "start.continue"
    let action: () -> Void
    var secondary: (title: String, action: () -> Void)?

    var body: some View {
        VStack(spacing: 4) {
            Button(action: action) {
                Text(title).font(.headline).frame(maxWidth: .infinity, minHeight: 54)
            }
            .buttonStyle(.primary)
            .disabled(!enabled)
            .accessibilityIdentifier(id)
            if let secondary {
                Button(secondary.title, action: secondary.action)
                    .font(.subheadline).foregroundStyle(Color.inkMuted)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityIdentifier("start.skip")
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 8)
    }
}


// MARK: - The four answer screens

/// 1. Goal: up to two lifts, and the style.
private struct GoalStep: View {
    @Binding var answers: StartAnswers
    let next: () -> Void

    var body: some View {
        StartQuestion("What do you want to lift more?", detail: "Pick up to two.") {
            ForEach(StartAnswers.goalLifts, id: \.slug) { lift in
                StartOption(lift.name, on: answers.lifts.contains { $0.slug == lift.slug }) { answers.toggle(lift.slug) }
                    .accessibilityIdentifier("start.lift.\(lift.slug)")
            }
            Text("Your goal").font(.headline).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 18)
            ForEach(StartAnswers.Style.allCases, id: \.self) { style in
                StartOption(style.title, on: answers.style == style) { answers.style = style }
                    .accessibilityIdentifier("start.style.\(style.rawValue)")
            }
        }
        .safeAreaBar(edge: .bottom) { StartBar(title: "Continue", enabled: answers.hasGoal, action: next) }
    }
}

/// 2. Your numbers: a recent set per goal lift, or Never done it, then body weight and age.
private struct NumbersStep: View {
    @Binding var answers: StartAnswers
    let next: () -> Void

    var body: some View {
        StartQuestion("Your numbers", detail: "From the last month. We’ll work out your max.") {
            ForEach(answers.lifts.indices, id: \.self) { index in
                liftRow(index)
            }
            NumberField(title: "Body weight", unit: "lb", id: "start.bodyWeight", value: $answers.bodyWeight)
            NumberField(title: "Age", unit: "years", id: "start.age",
                        value: Binding(get: { answers.age.map(Double.init) }, set: { answers.age = $0.map { Int($0) } }))
        }
        .safeAreaBar(edge: .bottom) { StartBar(title: "Continue", enabled: answers.hasNumbers, action: next) }
    }

    private func liftRow(_ index: Int) -> some View {
        let lift = answers.lifts[index]
        return VStack(alignment: .leading, spacing: 10) {
            Text(StartAnswers.name(lift.slug)).font(.headline)
            if !lift.never {
                HStack(spacing: 10) {
                    NumberField(title: "Weight", unit: "lb", id: "start.\(lift.slug).weight", value: $answers.lifts[index].weight)
                    NumberField(title: "Reps", unit: "reps", id: "start.\(lift.slug).reps", value: $answers.lifts[index].reps)
                }
                if let max = lift.estimatedMax {
                    Text("≈ \(Int(TrainingGenerator.roundTo5(max))) lb max").font(.subheadline).foregroundStyle(Color.inkMuted)
                }
            } else {
                Text("Week 1 finds your start.").font(.subheadline).foregroundStyle(Color.inkMuted)
            }
            StartOption("Never done it", on: lift.never) { answers.lifts[index].never.toggle() }
                .accessibilityIdentifier("start.\(lift.slug).never")
        }
        .padding(.bottom, 8)
    }
}

/// A number typed in a field with its unit; empty or zero is nil.
private struct NumberField: View {
    let title: String
    let unit: String
    let id: String
    @Binding var value: Double?
    @State private var typed = ""

    var body: some View {
        HStack {
            Text(title).foregroundStyle(Color.inkMuted)
            Spacer(minLength: 8)
            TextField("0", text: $typed)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .font(.title3.weight(.semibold)).monospacedDigit()
                .frame(maxWidth: 90)
                .accessibilityIdentifier(id)
            Text(unit).font(.subheadline).foregroundStyle(Color.inkMuted)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 56)
        .background(Color.fill, in: .rect(cornerRadius: 14))
        .onAppear { if let value, value > 0 { typed = value.formatted() } }
        .onChange(of: typed) { _, now in
            let number = Double(now.replacingOccurrences(of: ",", with: "."))
            value = number.flatMap { $0 > 0 ? $0 : nil }
        }
    }
}

/// 3. Your week: the training days, then the session length.
private struct WeekStep: View {
    @Binding var answers: StartAnswers
    let next: () -> Void
    private static let names = ["M", "T", "W", "T", "F", "S", "S"]
    private static let full = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]

    var body: some View {
        StartQuestion("Which days?", detail: "Hard days get spaced apart.") {
            HStack(spacing: 6) {
                ForEach(0..<7, id: \.self) { day in
                    let on = answers.days.contains(day)
                    Button {
                        if on { answers.days.removeAll { $0 == day } } else { answers.days = (answers.days + [day]).sorted() }
                    } label: {
                        Text(Self.names[day]).font(.headline).frame(maxWidth: .infinity, minHeight: 48)
                            .background(on ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.fill), in: .rect(cornerRadius: 12))
                            .foregroundStyle(on ? AnyShapeStyle(Plate.current.onAccent) : AnyShapeStyle(.primary))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Self.full[day])
                    .accessibilityIdentifier("start.day.\(day)")
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            Text("How long?").font(.headline).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 18)
            ForEach(StartAnswers.minuteChoices, id: \.self) { minutes in
                StartOption("\(minutes) min", on: answers.minutes == minutes) { answers.minutes = minutes }
                    .accessibilityIdentifier("start.minutes.\(minutes)")
            }
        }
        .safeAreaBar(edge: .bottom) { StartBar(title: "Continue", enabled: answers.hasWeek, action: next) }
    }
}

/// 4. Gym and body: the equipment preset, then anything that hurts.
private struct GymStep: View {
    @Binding var answers: StartAnswers
    let failure: String?
    let next: () -> Void

    var body: some View {
        StartQuestion("Where do you train?") {
            ForEach(StartAnswers.Gym.allCases, id: \.self) { gym in
                StartOption(gym.title, on: answers.gym == gym) { answers.gym = gym }
                    .accessibilityIdentifier("start.gym.\(gym.rawValue)")
            }
            Text("Anything hurt?").font(.headline).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 18)
            ForEach(StartAnswers.areas, id: \.key) { area in
                let on = answers.hurts.contains(area.key)
                StartOption(area.name, on: on) {
                    if on { answers.hurts.remove(area.key) } else { answers.hurts.insert(area.key) }
                }
                .accessibilityIdentifier("start.hurt.\(area.key)")
            }
            StartOption("Nothing", on: answers.hurts.isEmpty) { answers.hurts = [] }
                .accessibilityIdentifier("start.hurt.nothing")
            if let failure {
                Text(failure).font(.footnote).foregroundStyle(.red)
            }
        }
        .safeAreaBar(edge: .bottom) { StartBar(title: "Continue", action: next) }
    }
}
