import SwiftUI
import SwiftData

/// TKL-1174 (first launch v3, approved prototype TKL-1173: https://tkl-prototypes.vercel.app/tkl-1173-first-launch-v3-8dd72f9b/):
/// the "train on your own" door after Welcome's promises. Four answer screens, only what program generation reads
/// (goal, your numbers, your week, gym and body), then one paywall with their own goal from the real projection. No
/// sign-in anywhere in it. The program and goals are saved before the paywall, so a relaunch returns to it (RootView)
/// without asking again. TKL-1175 gives it the prototype's look, copy and motion: the three promises first, then the
/// questions (no animated transitions between them), then the paywall.
struct StartFlow: View {
    @Environment(\.modelContext) private var context
    @Query private var profiles: [Profile]
    var onDone: () -> Void
    /// Have a coach? on the promises: back to Welcome's coach door.
    var onCoach: (() -> Void)?

    @State private var answers = StartAnswers()
    @State private var step: Step = .promises
    @State private var failure: String?

    enum Step: Int, CaseIterable {
        case promises, goal, numbers, week, gym, paywall
    }

    /// The prototype's five-segment bar: the promises light the first, the four questions the second.
    private var litSegments: Int { step == .promises ? 1 : 2 }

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
        HStack(spacing: 12) {
            Button { back() } label: {
                Image(systemName: "chevron.left").font(.body.weight(.semibold)).foregroundStyle(Color.ink)
                    .frame(width: 36, height: 36).background(Color.fill, in: .circle)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .opacity(step == .promises ? 0 : 1)
            .disabled(step == .promises)
            .accessibilityLabel("Back")
            .accessibilityIdentifier("start.back")
            HStack(spacing: 4) {
                ForEach(0..<5, id: \.self) { index in
                    Capsule().fill(index < litSegments ? Plate.current.accent : Color.fillStrong).frame(height: 4)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(step == .promises ? "Getting started" : "Question \(step.rawValue) of 4")
            if step == .promises, let onCoach {
                Button("Have a coach?", action: onCoach)
                    .font(.subheadline).foregroundStyle(Color.inkMuted)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("start.coach")
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 20)
    }

    @ViewBuilder private var screen: some View {
        switch step {
        case .promises: StartPromises { go(.goal) }
        case .goal: GoalStep(answers: $answers) { go(.numbers) }
        case .numbers: NumbersStep(answers: $answers) { go(.week) }
        case .week: WeekStep(answers: $answers) { go(.gym) }
        case .gym: GymStep(answers: $answers, failure: failure) { finish() }
        case .paywall: StartPaywall(goal: answers.goalLine(), onDone: onDone)
        }
    }

    private func go(_ next: Step) { step = next }

    /// The promises have nothing before them, and the paywall can't be gone back from: the plan is made by then.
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

/// A question: its eyebrow ("1 of 4 · Goal"), title and line, then its answers or inputs.
struct StartQuestion<Content: View>: View {
    let eyebrow: String
    let question: String
    var detail: String?
    @ViewBuilder var content: Content

    init(_ eyebrow: String, _ question: String, detail: String? = nil, @ViewBuilder content: () -> Content) {
        self.eyebrow = eyebrow
        self.question = question
        self.detail = detail
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                StartEyebrow(eyebrow)
                Text(question).font(.display(24, weight: .bold, relativeTo: .title)).tracking(-0.4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                    .accessibilityAddTraits(.isHeader)
                if let detail {
                    Text(detail).font(.body).foregroundStyle(Color.inkMuted).padding(.top, 8)
                }
                VStack(alignment: .leading, spacing: 0) { content }.padding(.top, 16)
            }
            .padding(.horizontal, 22)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

/// A small heading over a group of answers: "Your goal", "How long?".
struct StartLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.footnote.weight(.semibold)).foregroundStyle(Color.inkMuted)
            .padding(.top, 18).padding(.bottom, 8)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A one-tap answer as a chip: white with a soft shadow, outlined in the plate colour when picked.
struct StartChip: View {
    let title: String
    var on = false
    var small = false
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    init(_ title: String, on: Bool = false, small: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.on = on
        self.small = small
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title).font(small ? .footnote.weight(.medium) : .subheadline.weight(.medium)).foregroundStyle(Color.ink)
                .padding(.horizontal, small ? 10 : 14).padding(.vertical, small ? 6 : 11)
                .background {
                    RoundedRectangle(cornerRadius: 14)
                        .fill(scheme == .dark ? Color.fill : Color.surface)
                        .overlay { if on { RoundedRectangle(cornerRadius: 14).fill(Plate.current.accent.opacity(0.16)) } }
                        .shadow(color: .black.opacity(scheme == .dark || small ? 0 : 0.08), radius: 12, y: 6)
                }
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(on ? Plate.current.accent : .clear, lineWidth: 2) }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A number with − and + under its name, as the prototype's steppers.
struct StartStepper: View {
    let title: String
    let value: Int
    let id: String
    var flat = false
    let change: (Int) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(Color.inkMuted)
            HStack {
                button("minus", -1)
                Text("\(value)").font(.title3.weight(.bold)).monospacedDigit().frame(maxWidth: .infinity)
                    .accessibilityIdentifier(id)
                button("plus", 1)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background {
            RoundedRectangle(cornerRadius: 18).fill(flat || scheme == .dark ? Color.fill : Color.surface)
                .shadow(color: .black.opacity(flat || scheme == .dark ? 0 : 0.08), radius: 12, y: 6)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: change(1)
            case .decrement: change(-1)
            @unknown default: break
            }
        }
    }

    private func button(_ name: String, _ direction: Int) -> some View {
        Button { change(direction) } label: {
            Image(systemName: name).font(.body.weight(.semibold)).foregroundStyle(Color.ink)
                .frame(width: 34, height: 34)
                .background(flat || scheme == .dark ? Color.fillStrong : Color.fill, in: .rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(direction > 0 ? "More \(title)" : "Less \(title)")
        .accessibilityIdentifier("\(id).\(name)")
    }
}

/// The primary button at the foot of a screen, and an optional quiet one under it.
struct StartBar: View {
    let title: String
    var enabled = true
    var id = "start.continue"
    let action: () -> Void
    var secondary: (title: String, action: () -> Void)?
    /// Keeps the quiet button's room, so the primary one doesn't jump when it goes.
    var secondaryHidden = false

    var body: some View {
        VStack(spacing: 6) {
            Button(action: action) { Text(title) }
                .buttonStyle(.primary)
                .disabled(!enabled)
                .accessibilityIdentifier(id)
            if let secondary {
                Button(secondary.title, action: secondary.action)
                    .font(.subheadline.weight(.medium)).foregroundStyle(Color.inkMuted)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .opacity(secondaryHidden ? 0 : 1)
                    .disabled(secondaryHidden)
                    .accessibilityHidden(secondaryHidden)
                    .accessibilityIdentifier("start.skip")
            }
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 8)
    }
}

// MARK: - The four answer screens

/// 1. Goal: up to two lifts, and the style.
private struct GoalStep: View {
    @Binding var answers: StartAnswers
    let next: () -> Void
    @Environment(\.colorScheme) private var scheme

    private static let about: [String: (glyph: String, detail: String)] = [
        "back-squat": ("⬇︎", "Legs, the big one"), "bench-press": ("▭", "Chest and arms"), "deadlift": ("⬆︎", "Back and hips"),
        "standing-military-press": ("△", "Shoulders"), "pull-up": ("∩", "Measured in reps"),
    ]

    var body: some View {
        StartQuestion("1 of 4 · Goal", "What do you want to lift more?", detail: "Pick up to two.") {
            VStack(spacing: 8) {
                ForEach(StartAnswers.goalLifts, id: \.slug) { lift in
                    row(lift.slug, lift.name)
                }
            }
            StartLabel("Your goal")
            Flow(spacing: 8) {
                ForEach(StartAnswers.Style.allCases, id: \.self) { style in
                    StartChip(style.title, on: answers.style == style) { answers.style = style }
                        .accessibilityIdentifier("start.style.\(style.rawValue)")
                }
            }
        }
        .safeAreaBar(edge: .bottom) { StartBar(title: "Continue", enabled: answers.hasGoal, action: next) }
    }

    private func row(_ slug: String, _ name: String) -> some View {
        let on = answers.lifts.contains { $0.slug == slug }
        let about = Self.about[slug]
        return Button { answers.toggle(slug) } label: {
            HStack(spacing: 12) {
                Text(about?.glyph ?? "").font(.title3).foregroundStyle(Color.ink)
                    .frame(width: 40, height: 40)
                    .background(scheme == .dark ? Color.fillStrong : Color.fill, in: .rect(cornerRadius: 12))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.body.weight(.semibold)).foregroundStyle(Color.ink)
                    if let detail = about?.detail { Text(detail).font(.footnote).foregroundStyle(Color.inkMuted) }
                }
                Spacer(minLength: 8)
                ZStack {
                    Circle().strokeBorder(on ? Plate.current.accent : Color.fillStrong, lineWidth: 2)
                    if on {
                        Circle().fill(Plate.current.accent)
                        Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Plate.current.onAccent)
                    }
                }
                .frame(width: 24, height: 24)
            }
            .padding(14)
            .background {
                RoundedRectangle(cornerRadius: 18).fill(scheme == .dark ? Color.fill : Color.surface)
                    .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.08), radius: 12, y: 6)
            }
            .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(on ? Plate.current.accent : .clear, lineWidth: 2) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("start.lift.\(slug)")
    }
}

/// 2. Where you are: a recent set per goal lift (or Never done it) on steppers, with the max it works out to, then body
/// weight and age.
private struct NumbersStep: View {
    @Binding var answers: StartAnswers
    let next: () -> Void

    var body: some View {
        StartQuestion("2 of 4 · Where you are", "Your heaviest recent set", detail: "From the last month. We’ll work out your max.") {
            VStack(spacing: 8) {
                ForEach(answers.lifts.indices, id: \.self) { index in
                    liftCard(index)
                }
            }
            .padding(.top, -4)
            StartLabel("You").padding(.top, -8)
            HStack(spacing: 8) {
                StartStepper(title: "Body weight (lb)", value: Int(answers.bodyWeight ?? 180), id: "start.bodyWeight") { direction in
                    answers.bodyWeight = max(60, (answers.bodyWeight ?? 180) + Double(direction * 5))
                }
                StartStepper(title: "Age", value: answers.age ?? 34, id: "start.age") { direction in
                    answers.age = min(90, max(13, (answers.age ?? 34) + direction))
                }
            }
        }
        .safeAreaBar(edge: .bottom) { StartBar(title: "Continue", enabled: answers.hasNumbers, action: next) }
        // The steppers' starting values are answers as they stand.
        .onAppear {
            if answers.bodyWeight == nil { answers.bodyWeight = 180 }
            if answers.age == nil { answers.age = 34 }
        }
    }

    private func liftCard(_ index: Int) -> some View {
        let lift = answers.lifts[index]
        let reps = StartAnswers.isReps(lift.slug)
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(StartAnswers.name(lift.slug)).font(.body.weight(.bold))
                Spacer()
                StartChip("Never done it", on: lift.never, small: true) { answers.lifts[index].never.toggle() }
                    .accessibilityIdentifier("start.\(lift.slug).never")
            }
            if !lift.never {
                HStack(spacing: 8) {
                    if !reps {
                        StartStepper(title: "Weight (lb)", value: Int(lift.weight ?? 0), id: "start.\(lift.slug).weight", flat: true) { direction in
                            answers.lifts[index].weight = max(0, (answers.lifts[index].weight ?? 0) + Double(direction * 5))
                        }
                    }
                    StartStepper(title: "Reps", value: Int(lift.reps ?? 0), id: "start.\(lift.slug).reps", flat: true) { direction in
                        answers.lifts[index].reps = max(1, (answers.lifts[index].reps ?? 0) + Double(direction))
                    }
                }
                .padding(.top, 8)
            }
            if let estimate = lift.estimate {
                Text(estimate).font(.footnote.weight(.semibold)).foregroundStyle(Color.good).padding(.top, 6)
                    .accessibilityIdentifier("start.\(lift.slug).estimate")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground()
    }
}

/// 3. Your week: the training days (Sunday first, as the prototype), then the session length.
private struct WeekStep: View {
    @Binding var answers: StartAnswers
    let next: () -> Void
    @Environment(\.colorScheme) private var scheme
    /// 0 = Monday in the answers; shown Sunday first.
    private static let order = [6, 0, 1, 2, 3, 4, 5]
    private static let names = ["M", "T", "W", "T", "F", "S", "S"]
    private static let full = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]

    var body: some View {
        StartQuestion("3 of 4 · Your week", "Which days?", detail: "Hard days get spaced apart.") {
            HStack(spacing: 6) {
                ForEach(Self.order, id: \.self) { day in
                    let on = answers.days.contains(day)
                    Button {
                        if on { answers.days.removeAll { $0 == day } } else { answers.days = (answers.days + [day]).sorted() }
                    } label: {
                        Text(Self.names[day]).font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 56)
                            .foregroundStyle(on ? Plate.current.onAccent : Color.ink)
                            .background {
                                RoundedRectangle(cornerRadius: 14).fill(on ? Plate.current.accent : scheme == .dark ? Color.fill : Color.surface)
                                    .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.08), radius: 12, y: 6)
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Self.full[day])
                    .accessibilityIdentifier("start.day.\(day)")
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            Text(StartAnswers.dayHint(answers.days.count)).font(.footnote).foregroundStyle(Color.inkMuted)
                .frame(minHeight: 18).padding(.top, 8)
            StartLabel("How long?")
            Flow(spacing: 8) {
                ForEach(StartAnswers.minuteChoices, id: \.self) { minutes in
                    StartChip(minutes == StartAnswers.minuteChoices[0] ? "\(minutes) min" : "\(minutes)", on: answers.minutes == minutes) {
                        answers.minutes = minutes
                    }
                    .accessibilityLabel("\(minutes) minutes")
                    .accessibilityIdentifier("start.minutes.\(minutes)")
                }
            }
        }
        .safeAreaBar(edge: .bottom) { StartBar(title: "Continue", enabled: answers.hasWeek, action: next) }
    }
}

/// 4. Your gym and body: the equipment, then anything that hurts.
private struct GymStep: View {
    @Binding var answers: StartAnswers
    let failure: String?
    let next: () -> Void

    var body: some View {
        StartQuestion("4 of 4 · Your gym and body", "Where do you train?") {
            Flow(spacing: 8) {
                ForEach(StartAnswers.Gym.allCases, id: \.self) { gym in
                    StartChip(gym.title, on: answers.gym == gym) { answers.gym = gym }
                        .accessibilityIdentifier("start.gym.\(gym.rawValue)")
                }
            }
            .padding(.top, -2)
            StartLabel("Anything hurt?")
            Flow(spacing: 8) {
                StartChip("Nothing", on: answers.hurts.isEmpty) { answers.hurts = [] }
                    .accessibilityIdentifier("start.hurt.nothing")
                ForEach(StartAnswers.areas, id: \.key) { area in
                    let on = answers.hurts.contains(area.key)
                    StartChip(area.name, on: on) {
                        if on { answers.hurts.remove(area.key) } else { answers.hurts.insert(area.key) }
                    }
                    .accessibilityIdentifier("start.hurt.\(area.key)")
                }
            }
            Text(answers.hurtHint ?? "").font(.footnote).foregroundStyle(Color.inkMuted)
                .frame(minHeight: 18).padding(.top, 8)
            if let failure {
                Text(failure).font(.footnote).foregroundStyle(Color.pain).padding(.top, 8)
            }
        }
        .safeAreaBar(edge: .bottom) { StartBar(title: "Continue", action: next) }
    }
}
