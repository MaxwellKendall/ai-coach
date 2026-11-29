import SwiftUI
import SwiftData

/// The program (FIT-39, FIT-44), and since FIT-64 also the Progress tab (Goals | Wins). The weeks as bars and a deck of week cards; this week and next
/// list their sessions, later weeks are a sketch of where each goal should be. The list button peeks at the whole
/// program, where it can be changed.
struct ProgramScreen: View {
    @Environment(\.modelContext) private var context
    /// FIT-102: signed in, program design uses Claude through our server.
    @Environment(Account.self) private var account
    @Environment(CoachInbox.self) private var coach
    @Environment(Pro.self) private var pro
    @Environment(\.appMode) private var mode
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query private var profiles: [Profile]
    @Query(sort: \Goal.createdAt) private var goals: [Goal]
    @Query private var plans: [Plan]
    @Query(sort: \PlannedActivity.date) private var planned: [PlannedActivity]
    @Query(sort: \LogEntry.timestamp) private var entries: [LogEntry]
    @Query private var templates: [Template]
    @State private var tab: Tab
    /// The views this tab of the app offers; a picker when there's more than one.
    let tabs: [Tab]
    @State private var selected: Int?
    @State private var goalIndex = 0
    /// FIT-453: the week decks tell it when they're swiped, so the day a swipe starts on doesn't open.
    @State private var swipes = SwipeGate()
    /// FIT-233: Add a goal, from Progress › Goals.
    @State private var addingGoal = false
    /// TKL-845: "Set a goal" with no program: the goal flow asks a date too, and the goal and date make the program.
    @State private var settingGoal = false
    /// FIT-343: a goal being updated with a test. FIT-346: a goal being changed.
    @State private var updating: Goal?
    @State private var changing: Goal?
    @State private var nextWeek: [PlannedWorkout] = []
    @State private var regenerating: Regenerate?
    @State private var toast: Toast?
    @State private var voice = VoiceCapture()
    @State private var working: String?
    @State private var message: String?
    @State private var amend: AmendSheet.Amend?
    @State private var peeking = false
    /// The program as it was when the whole-program sheet opened.
    @State private var before: ProgramSettings?
    /// The day whose session is open (FIT-45).
    @State private var opened: Date?
    @State private var programLink: SharedLink?
    /// TKL-846: the Mondays whose redo the model couldn't do; the card says so, with Try again.
    @State private var redoFailed: Set<Date> = []
    /// TKL-745: day currently hovered during a drag-and-drop reorder, and haptic trigger.
    @State private var dropTarget: Date?
    @State private var reorderTick = 0

    struct Regenerate: Identifiable {
        let id = UUID()
        var week: Int
        var days: [RegenerateSheet.Day]
    }

    enum Tab: String, CaseIterable { case program = "Program", goals = "Goals", wins = "Wins", history = "History" }

    init(tabs: [Tab]) {
        self.tabs = tabs
        _tab = State(initialValue: tabs[0])
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
            header
            Group {
                if let profile = profiles.first, let weeks = profile.program, let start = profile.programStart {
                    let current = max(0, min(weeks.count - 1, ProgramPlan.week(of: .now, start: start)))
                    switch tab {
                    case .program:
                        program(weeks, start: start, current: current, profile: profile)
                            .safeAreaInset(edge: .bottom) { if !pro.active { ProOfferBar() } }
                    case .goals:
                        goalList(ProgramSpan(weeks: weeks, start: start, current: current,
                                             end: profile.targetDate ?? ProgramPlan.monday(weeks.count, start: start)))
                    case .wins: WinsScreen()
                    case .history: HistoryScreen()
                    }
                } else if tab == .wins {
                    WinsScreen()
                } else if tab == .history {
                    HistoryScreen()
                } else if tab == .program {
                    // FIT-201: a coach's client, or someone logging on their own, has no program of the app's.
                    plannedWeeks
                } else {
                    // FIT-342: a coach's client gets the same goal cards, each from its own start.
                    goalList(nil)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .overlay(alignment: .bottom) { ToastView(toast: $toast).padding(.bottom, 14) }
            .sheet(isPresented: $addingGoal) {
                NewGoalSheet { goal in
                    goalIndex = programGoals.firstIndex { $0.goal.id == goal.id }.map { $0 + 1 } ?? goalIndex
                    toast = Toast(text: "Added. Your coach sees it too.")
                }
            }
            .sheet(isPresented: $settingGoal) {
                NewGoalSheet(building: true, existingGoals: activeGoals) { _ in
                    // The program's deck opens on this week, not the page the two-week deck was on.
                    selected = nil
                    toast = Toast(text: "Your weeks are built around it.")
                }
            }
            .sheet(item: $updating) { goal in
                if let option = GoalOption.all.first(where: { $0.metric == goal.metric }) {
                    GoalUpdateSheet(goal: goal, option: option) { toast = Toast(text: $0) }
                }
            }
            .sheet(item: $changing) { goal in
                if let option = GoalOption.all.first(where: { $0.metric == goal.metric }) {
                    GoalChangeSheet(goal: goal, option: option) { drop(goal) }
                }
            }
            // FIT-64: program changes said to the coach land here.
            .onChange(of: coach.request) { takeFromCoach() }
            .onAppear { takeFromCoach() }
            .overlay {
                if voice.listening || working != nil {
                    ListeningVeil(voice: voice, working: working, prompt: "“I’m traveling November 9 to 20, hotel gym with dumbbells”")
                }
            }
            .animation(.settle, value: toast)
            .animation(.settle, value: voice.listening || working != nil)
            .navigationDestination(item: $opened, destination: session)
            .alert("Couldn’t do that", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK") {}
            } message: { Text(message ?? "") }
            .onChange(of: voice.problem) { _, problem in if let problem { message = problem } }
            .sheet(item: $amend) { amend in AmendSheet(amend: amend) { applyTravel(amend.travel) } }
            .sheet(item: $programLink) { ActivityView(link: $0).presentationDetents([.medium, .large]) }
            .screenBackground()
            .toolbar(.hidden, for: .navigationBar)
        }
        .sheet(item: $regenerating) { request in
            if let profile = profiles.first {
                RegenerateSheet(week: request.week, days: request.days, catalog: Planner.catalog(templates),
                                settings: profile.trainingSettings, history: Planner.loggedSets(entries, templates: templates),
                                names: names,
                                request: LanguageModel.programs(signedIn: account.user != nil).isAvailable
                                    ? request.days.first.flatMap { Planner.designRequest(weekOf: $0.date, in: context) } : nil,
                                model: LanguageModel.programs(signedIn: account.user != nil)) { changes in
                    apply(changes, week: request.week)
                }
            }
        }
        .sheet(isPresented: $peeking, onDismiss: replanned) {
            if let profile = profiles.first, let weeks = profile.program, let start = profile.programStart {
                let current = max(0, min(weeks.count - 1, ProgramPlan.week(of: .now, start: start)))
                WholeProgramSheet(profile: profile, goals: goals, catalog: Planner.catalog(templates), names: names, current: current,
                                  selected: min(selected ?? current, weeks.count - 1),
                                  line: { line($0, weeks: weeks, start: start, current: current, profile: profile) }) { week in
                    selected = week
                    peeking = false
                }
            }
        }
        .task(refreshNextWeek)
    }

    /// Today's header for these tabs: a large title with the screen's actions beside it, and Goals and Wins under it.
    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(tabs.count > 1 ? "Progress" : tab.rawValue).font(.display(34))
                Spacer()
                // FIT-111: share the program, signed in and once it has a brief.
                if tab == .program, Pilot.groups, account.user != nil, let profile = profiles.first, profile.brief != nil {
                    headerButton("Share Program", "square.and.arrow.up") { pro.gate { shareProgram(profile) } }
                }
                if tab == .program, let profile = profiles.first, profile.programStart != nil, !coached {
                    headerButton("Whole program", "list.bullet") {
                        pro.gate {
                            before = ProgramSettings(profile)
                            peeking = true
                        }
                    }
                }
            }
            if tabs.count > 1 {
                Picker("Show", selection: $tab.animation(.settle)) {
                    ForEach(tabs, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)
            }
        }
        .padding(.horizontal, 22).padding(.top, 4).padding(.bottom, 4)
    }

    private func headerButton(_ label: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 20, weight: .semibold)).foregroundStyle(Color.ink).frame(width: 44, height: 44) // ui-score: allow dynamic-type: glyph sized to its fixed frame
        }
        .accessibilityLabel(label)
    }

    private func refreshNextWeek() {
        nextWeek = (try? Planner.preview(weekOf: Calendar.current.date(byAdding: .day, value: 7, to: .now)!, in: context)) ?? []
    }

    // MARK: Program

    private func program(_ weeks: [ProgramWeek], start: Date, current: Int, profile: Profile) -> some View {
        let index = Binding(get: { min(selected ?? current, weeks.count - 1) }, set: { selected = $0 })
        return VStack(spacing: 0) {
            PhaseBars(weeks: weeks, current: current, selected: index.wrappedValue, tap: { week in
                withAnimation(.settle) { selected = week }
            }, phases: profile.programSlug == nil)
            .padding(.horizontal, 22)
            .padding(.top, 12)
            // TKL-1100: next week peeks at the right edge.
            PeekDeck(index: index, count: weeks.count, gate: swipes) { week in
                weekCard(week, weeks: weeks, start: start, current: current, profile: profile)
            }
            .padding(.top, 18)
            .padding(.bottom, 20)
        }
    }

    private var coached: Bool { !pro.coaches.isEmpty }

    /// FIT-202, FIT-203: without a program of the app's, a coach's client gets the weeks the coach planned, one card
    /// each: past ones with what was done, this one, and any ahead. TKL-845: a lifter on their own gets the goal that
    /// would make the program, then this week and next.
    @ViewBuilder private var plannedWeeks: some View {
        let this = Week.start(of: .now)
        let mondays = PlannedDeck.mondays(planned: planned.filter { $0.kind == .workout }.map(\.date), this: this, coached: coached)
        if mondays.isEmpty {
            // Only a coach's client: on their own, the deck always has this week and next.
            ContentUnavailableView("\(pro.coaches[0].title) writes your program", systemImage: "calendar",
                                   description: Text("Each week shows here once it’s written."))
        } else {
            let current = mondays.firstIndex(of: this) ?? 0
            VStack(spacing: 0) {
                if !coached {
                    goalCard.padding(.horizontal, 22).padding(.top, 12)
                }
                PeekDeck(index: Binding(get: { min(selected ?? current, mondays.count - 1) }, set: { selected = $0 }),
                         count: mondays.count, gate: swipes) { index in
                    plannedWeekCard(mondays[index], this: this)
                }
                .padding(.top, coached ? 18 : 14)
                .padding(.bottom, 20)
            }
        }
    }

    private var activeGoals: [Goal] { goals.filter { $0.status == .active } }

    /// TKL-1100 (TKL-1089 design): goals but no program: how many, their chips and one sentence over Set a date, not
    /// every goal in one bold run-on line. No goal yet: the dashed question mark over Set a goal.
    private var goalCard: some View {
        let hasGoal = !activeGoals.isEmpty
        return VStack(alignment: .leading, spacing: 0) {
            if hasGoal {
                Text(NoProgramGoals.eyebrow(activeGoals.count))
                    .font(.footnote.weight(.semibold)).textCase(.uppercase).foregroundStyle(Color.inkMuted)
                Flow(spacing: 6) {
                    ForEach(activeGoals) { goal in
                        Text(NewGoalSheet.title(for: goal)).font(.subheadline)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(Color.fill, in: .rect(cornerRadius: 12))
                    }
                }
                .padding(.top, 10)
                .accessibilityElement(children: .combine)
                Text("Pick a date and your weeks are built around getting there.")
                    .font(.subheadline).foregroundStyle(Color.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            } else {
                HStack(alignment: .top, spacing: 12) {
                    Text("?").font(.headline).foregroundStyle(Color.inkFaint)
                        .frame(width: 40, height: 40)
                        .overlay(Circle().strokeBorder(Color.inkFaint, style: StrokeStyle(lineWidth: 3, dash: [4, 4])))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("No goal yet").font(.display(20))
                        Text("Set a goal and a date, and the weeks build around it.")
                            .foregroundStyle(Color.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Button { settingGoal = true } label: {
                Text(hasGoal ? "Set a date" : "Set a goal").font(.headline).frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.primary)
            .accessibilityIdentifier("program.setGoal")
            .padding(.top, 16)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground()
    }

    private func plannedWeekCard(_ monday: Date, this: Date) -> some View {
        let sunday = Calendar.current.date(byAdding: .day, value: 6, to: monday)!
        let weeks = Calendar.current.dateComponents([.day], from: this, to: monday).day.map { $0 / 7 } ?? 0
        let eyebrow = switch weeks {
        case 0: "This week"
        case 1: "Next week"
        case -1: "Last week"
        default: "Week of \(monday.formatted(.dateTime.month(.abbreviated).day()))"
        }
        return VStack(alignment: .leading, spacing: 0) {
            weekLine(eyebrow, monday: monday, sunday: sunday)
            // FIT-427: a week the coach hasn't written says so, never a blank card.
            if weeks >= 0, coached, dayItems(in: monday).isEmpty {
                Text("\(pro.coaches[0].title) hasn’t written this week yet").font(.display(24)).padding(.top, 8)
                Text("It shows up here as soon as it’s ready.").foregroundStyle(Color.inkMuted).padding(.top, 4)
            } else if !coached, dayItems(in: monday).isEmpty {
                // TKL-845: a week with nothing in it says so.
                Text("Nothing planned yet").font(.display(24)).padding(.top, 8)
                Text(emptyWeekHint(weeks))
                    .foregroundStyle(Color.inkMuted).padding(.top, 4)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                sessions(thisWeek(monday), pinnable: false, editable: weeks >= 0, monday: monday).padding(.top, 12)
            }
            // TKL-846: the AI plans this week or next on request, without a program too.
            if !coached, let target = WeekRedo.target(cardWeek: monday) {
                redoControl(monday, next: target == .nextWeek).padding(.top, 14)
            }
            Color.clear.frame(height: 12)
        }
        .padding(22)
        .scrollsWhenTall()
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .cardBackground()
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// FIT-426: Lifter Pro's AI planning of a week (TKL-846: this week or next), on request (`Planner.designOnRequest`).
    /// The week stays usable throughout, and stays as it was when the model can't.
    @discardableResult
    private func planWeek(_ monday: Date) async -> Bool {
        #if DEBUG
        if DebugRole.uiTesting {
            guard DebugRole.aiWeeks else { return false }
            return await Planner.designOnRequest(weekOf: monday, in: context, model: StubDesigner.week(of: monday, in: context))
        }
        #endif
        return await Planner.designOnRequest(weekOf: monday, in: context,
                                             model: LanguageModel.weeks(signedIn: account.user != nil))
    }

    /// What an empty week says under "Nothing planned yet". TKL-845 asks for a goal, or for the target date once
    /// there is one; TKL-846 offers the AI instead on the two weeks it can plan, which is the stronger invitation.
    private func emptyWeekHint(_ weeks: Int) -> String {
        if redoOffered, (0...1).contains(weeks) {
            return "Set a goal above, or have the AI plan \(weeks == 0 ? "this" : "next") week from your gym and what you\u{2019}ve logged."
        }
        return activeGoals.isEmpty ? "Set a goal above and the week plans itself." : "Set a date above to build your weeks."
    }

    /// TKL-846: the card offers AI planning: Lifter Pro sold, a lifter on their own, and a profile complete enough for the
    /// AI to plan from (age, weight, days). Without one, nothing the AI could do would land, so nothing is offered.
    private var redoOffered: Bool {
        Pilot.sellsPro && mode.offers(.lifter) && !coached && profiles.first?.isComplete == true
    }

    /// TKL-846: "Plan this week with AI" / "Redo next week with AI", what's left of the week's redos, the cap, the
    /// redesign in progress inline, and a failure that left the week as it was. A free lifter gets the paywall.
    /// TKL-1100 (TKL-1089 design): one row in the card: what the AI uses, then a Lifter Pro pill for a free lifter or
    /// the designs left as dots for Lifter Pro; designing in place with a thin progress line, never a spinner.
    @ViewBuilder private func redoControl(_ monday: Date, next: Bool) -> some View {
        let state = WeekRedo.state(plan: try? Planner.plan(weekOf: monday, in: context), lifterPro: pro.lifterPro,
                                   offered: redoOffered, designing: Planner.designing.weeks.contains(monday))
        let id = next ? "program.planNextWeek" : "program.planThisWeek"
        if state != .hidden {
            VStack(spacing: 8) {
                if redoFailed.contains(monday), state != .designing {
                    HStack(spacing: 10) {
                        Text(WeekRedo.failed).font(.subheadline).foregroundStyle(Color.warn)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Button("Try again") { redo(monday) }
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("\(id).retry")
                    }
                    .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 4)
                    .background(Color.fill, in: .rect(cornerRadius: 14))
                    .accessibilityIdentifier("\(id).failed")
                }
                let caption = WeekRedo.caption(state, next: next)
                if state == .designing {
                    VStack(spacing: 8) {
                        RedoProgress().accessibilityHidden(true)
                        if let caption {
                            Text(caption).font(.footnote).foregroundStyle(Color.inkMuted).multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity)
                                .accessibilityIdentifier("\(id).caption")
                        }
                    }
                } else if state == .capped, let caption {
                    Text(caption).font(.subheadline).foregroundStyle(Color.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 16).padding(.vertical, 14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.fill, in: .rect(cornerRadius: 18))
                        .accessibilityIdentifier("\(id).capped")
                } else if let title = WeekRedo.button(state, next: next) {
                    redoRow(title, caption: caption, badge: WeekRedo.badge(state)) { redo(monday) }
                        .accessibilityIdentifier(id)
                }
            }
            .animation(.settle, value: state)
        }
    }

    /// TKL-1100: the AI row: sparkles, its title over what it uses or what's left, and the pill or dots at the end.
    private func redoRow(_ title: String, caption: String?, badge: WeekRedo.Badge?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "sparkles").font(.body.weight(.semibold)).foregroundStyle(Plate.current.mark)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.ink)
                    if let caption {
                        Text(caption).font(.footnote).foregroundStyle(Color.inkMuted)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                switch badge {
                case .lifterPro: ProPill(title: "Lifter Pro")
                case .left(let left, let of): LeftDots(left: left, of: of)
                case nil: EmptyView()
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .frame(minHeight: 60)
            .background(Color.fill, in: .rect(cornerRadius: 18))
            .contentShape(.rect(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(title)
        .accessibilityValue([caption, badge == .lifterPro ? "Lifter Pro" : nil].compactMap { $0 }.joined(separator: ", "))
    }

    /// TKL-846: a free lifter gets the Lifter Pro paywall; Lifter Pro has the AI plan the week, the screen usable meanwhile.
    private func redo(_ monday: Date) {
        // FIT-453: the end of a swipe that started on the button isn't a tap on it.
        guard !swipes.swiping() else { return }
        guard pro.lifterPro else { return pro.paywall = true }
        redoFailed.remove(monday)
        Task {
            if !(await planWeek(monday)) { redoFailed.insert(monday) }
        }
    }

    /// "This week · Oct 25 – 31": which week, quietly, in sentence case.
    private func weekLine(_ name: String, monday: Date, sunday: Date) -> some View {
        Text("\(name) · \(monday.formatted(.dateTime.month(.abbreviated).day())) – \(sunday.formatted(.dateTime.month(.abbreviated).day()))")
            .font(.subheadline.weight(.semibold)).foregroundStyle(Color.inkMuted)
    }

    private func weekCard(_ index: Int, weeks: [ProgramWeek], start: Date, current: Int, profile: Profile) -> some View {
        let week = weeks[index]
        let monday = ProgramPlan.monday(index, start: start)
        let sunday = Calendar.current.date(byAdding: .day, value: 6, to: monday)!
        let name = index == current ? "This week" : index == current + 1 ? "Next week" : "Week \(index + 1)"
        // The week's kind (build, deload, test) is the title; the sessions, by their lifts, say the rest.
        return VStack(alignment: .leading, spacing: 0) {
            weekLine(name, monday: monday, sunday: sunday)
            let ready = ReadyProgram.named(profile.programSlug)
            Text(ready?.title(week) ?? ProgramPlan.title(week)).font(.display(28)).padding(.top, 6)
            if index == current || index == current + 1 {
                let saved = index == current || plans.contains { $0.weekStart == monday }
                // FIT-202: a coach's client follows the coach's weeks; pinning is for weeks the app plans.
                sessions(saved ? thisWeek(monday) : nextWeek.map { Planner.SketchDay($0, names: names) }.grouped(),
                         pinnable: saved && !coached, editable: true, monday: monday)
                    .padding(.top, 14)
                // FIT-437: where a free lifter meets Lifter Pro by asking for AI planning. FIT-426, TKL-846: Lifter Pro
                // has the AI design this week or next now, or again, up to Planner.redesignsPerWeek times.
                // The card's own week decides, never `current`: that index is clamped to the program's last week, so
                // once the program is over this card reads "This week" while the week it shows is past (verify,
                // 2026-11-24). Planning it spent a paid redo on a finished week and left the real one unplanned.
                if let target = WeekRedo.target(cardWeek: monday) {
                    redoControl(monday, next: target == .nextWeek).padding(.top, 14)
                }
                Color.clear.frame(height: 12)
                // FIT-215: planning the week again is the in-app AI's.
                if index == current, Pilot.inAppAI {
                    let days = regenerateDays(monday)
                    if days.contains(where: { $0.kept == nil }) {
                        Button("Regenerate", systemImage: "arrow.triangle.2.circlepath") {
                            pro.gate { regenerating = Regenerate(week: index + 1, days: days) }
                        }
                        .buttonStyle(.secondary)
                    }
                }
            } else if index > current {
                VStack(spacing: 0) {
                    ForEach(sketch(index, weeks: weeks), id: \.name) { goal in row(goal.name, goal.value + " " + goal.unit) }
                    row("Weekly sets", "\(ProgramPlan.weeklySets(week, daysPerWeek: profile.trainingDays.count, sessionMinutes: profile.sessionMinutes, maxWeeklySets: profile.maxWeeklySets))")
                }
                .padding(.top, 14)
                Color.clear.frame(height: 12)
            } else {
                Color.clear.frame(height: 12)
            }
        }
        .padding(22)
        .scrollsWhenTall()
        // FIT-367: the card is as tall as its week, not the page: a full-height card was half empty.
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .cardBackground()
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// Where each goal should be by a later week: "~190", "185".
    private func sketch(_ index: Int, weeks: [ProgramWeek]) -> [(name: String, value: String, unit: String)] {
        programGoals.map { item in
            let value = ProgramPlan.expected(from: item.goal.baseline ?? item.goal.target, target: item.goal.target, at: index, weeks: weeks)
            let option = GoalOption.with(id: item.option)
            if option?.measure == .time { return (option!.name, "~" + Running.clock(value), "") }
            let shown = option?.measure == .load ? TrainingGenerator.roundTo5(value) : value.rounded()
            return (option?.name ?? item.goal.metric, (item.option == "weight" ? "~" : "") + Coach.number(shown), item.goal.unit)
        }
    }

    /// A week in the whole-program list: "Oct 5 – Oct 11 · Session A · Session B", or where the goals should be.
    private func line(_ index: Int, weeks: [ProgramWeek], start: Date, current: Int, profile: Profile) -> String {
        let monday = ProgramPlan.monday(index, start: start)
        let dates = "\(monday.formatted(.dateTime.month(.abbreviated).day())) – \(Calendar.current.date(byAdding: .day, value: 6, to: monday)!.formatted(.dateTime.month(.abbreviated).day()))"
        func unique(_ days: [Planner.SketchDay]) -> String {
            days.map(\.session).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: " · ")
        }
        let rest: String = if index < current { "Done" }
            else if index == current { unique(thisWeek(monday)) }
            else if index == current + 1 {
                unique(plans.contains { $0.weekStart == monday } ? thisWeek(monday) : nextWeek.map { Planner.SketchDay($0, names: names) }.grouped())
            }
            else {
                (sketch(index, weeks: weeks).map { "\($0.name.split(separator: " ").first ?? "") \($0.value)" }
                 + ["\(ProgramPlan.weeklySets(weeks[index], daysPerWeek: profile.trainingDays.count, sessionMinutes: profile.sessionMinutes, maxWeeklySets: profile.maxWeeklySets)) sets"])
                    .joined(separator: " · ")
            }
        return rest.isEmpty ? dates : dates + " · " + rest
    }

    private func row(_ name: String, _ value: String) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(name)
                Spacer()
                Text(value).font(.system(.body, design: .rounded, weight: .semibold)).monospacedDigit()
            }
            .padding(.vertical, 11)
            Divider()
        }
    }

    /// A day gone by: done, or (FIT-357) missed when nothing was logged.
    @ViewBuilder private func status(_ date: Date) -> some View {
        if done(date) {
            Image(systemName: "checkmark").font(.footnote.weight(.bold)).accessibilityLabel("Done")
        } else if missed(date) {
            Text("Missed").font(.footnote.weight(.semibold)).foregroundStyle(Color.inkMuted)
        }
    }

    /// Each day opens its session to edit (FIT-45); a done day opens what was logged.
    /// TKL-745: editable weeks show all 7 days (Sun–Sat) so open workouts can be dragged onto another workout (swap)
    /// or onto a rest day (move), marked as a rest day, copied, or added on a rest day.
    private func sessions(_ days: [Planner.SketchDay], pinnable: Bool, editable: Bool, monday: Date) -> some View {
        let slots: [ProgramWeekEditor.DaySlot] = if editable {
            ProgramWeekEditor.weekSlots(weekStart: monday, workouts: days, loggedDays: loggedWorkoutDays)
        } else {
            days.map { day in
                ProgramWeekEditor.DaySlot(date: day.date, workout: day, done: done(day.date), missed: missed(day.date), editable: false)
            }
        }
        // TKL-846: while the AI designs the week, days not logged are skeletons; done days stay.
        let designing = Planner.designing.weeks.contains(monday)
        return VStack(spacing: 0) {
            ForEach(slots) { slot in
                dayRow(slot, in: slots, pinnable: pinnable, monday: monday, designing: designing)
                if slot.id != slots.last?.id { Divider() }
            }
            if slots.isEmpty { Text("Nothing planned.").font(.subheadline).foregroundStyle(.secondary) }
        }
        .sensoryFeedback(.impact(flexibility: .soft), trigger: reorderTick)
    }

    @ViewBuilder
    private func dayRow(_ slot: ProgramWeekEditor.DaySlot, in slots: [ProgramWeekEditor.DaySlot], pinnable: Bool, monday: Date,
                        designing: Bool) -> some View {
        if designing && !slot.done {
            // TKL-846: the week is being redesigned, so this day's session isn't known yet: no row to drag or edit.
            skeletonDay(slot.date)
        } else {
            editableDayRow(slot, in: slots, pinnable: pinnable, monday: monday)
        }
    }

    /// TKL-846: a day whose session the model is still designing.
    private func skeletonDay(_ date: Date) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(date.formatted(.dateTime.weekday(.abbreviated)))
                .font(.subheadline.weight(.semibold)).foregroundStyle(Color.inkMuted)
                .lineLimit(1).fixedSize()
                .frame(minWidth: 36, alignment: .leading)
            SkeletonLine(width: 0.55 + Double(Calendar.current.component(.weekday, from: date) * 37 % 35) / 100)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(date.formatted(.dateTime.weekday(.wide))), being redesigned")
        .accessibilityIdentifier("program.skeletonDay")
    }

    @ViewBuilder
    private func editableDayRow(_ slot: ProgramWeekEditor.DaySlot, in slots: [ProgramWeekEditor.DaySlot], pinnable: Bool,
                                monday: Date) -> some View {
        let isToday = Calendar.current.isDateInToday(slot.date)
        let isTargeted = dropTarget == slot.date && slot.editable
        let row = HStack(alignment: .center, spacing: 10) {
            dayRowMain(slot, isToday: isToday, monday: monday)
            if slot.done || slot.missed {
                if !typeSize.isAccessibilitySize { status(slot.date) }
            } else if slot.editable {
                dayRowControls(slot, in: slots, pinnable: pinnable, monday: monday)
            }
        }
        .padding(.vertical, slot.workout == nil ? 8 : 10)
        .padding(.horizontal, isTargeted ? 8 : 0)
        .background {
            if isTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Plate.current.accent.opacity(0.10))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Plate.current.mark, lineWidth: 1.5))
            }
        }
        .animation(.tap, value: isTargeted)

        if slot.editable, slot.workout != nil {
            row
                .draggable(ProgramWeekEditor.dragPayload(weekStart: monday, day: slot.date)) {
                    dragPreview(slot)
                }
                .dropDestination(for: String.self) { payloads, _ in
                    handleDrop(payloads, onto: slot.date, monday: monday)
                } isTargeted: { targeted in
                    dropTarget = targeted ? slot.date : (dropTarget == slot.date ? nil : dropTarget)
                }
        } else if slot.editable {
            row
                .dropDestination(for: String.self) { payloads, _ in
                    handleDrop(payloads, onto: slot.date, monday: monday)
                } isTargeted: { targeted in
                    dropTarget = targeted ? slot.date : (dropTarget == slot.date ? nil : dropTarget)
                }
        } else {
            row
        }
    }

    @ViewBuilder
    private func dayRowMain(_ slot: ProgramWeekEditor.DaySlot, isToday: Bool, monday: Date) -> some View {
        let weekday = slot.date.formatted(.dateTime.weekday(.abbreviated))
        let content = Group {
            // Accessibility sizes put the day over its lifts, so the lifts get the width.
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 14))
            layout {
                HStack(alignment: .firstTextBaseline) {
                    Text(weekday)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isToday ? Plate.current.mark : Color.inkMuted)
                        .lineLimit(1).fixedSize()
                        .frame(minWidth: 36, alignment: .leading)
                    // FIT-367: at accessibility sizes, done or missed goes on the day's line, so the lifts
                    // below get the card's whole width.
                    if typeSize.isAccessibilitySize {
                        Spacer()
                        status(slot.date)
                    }
                }
                if let workout = slot.workout {
                    // The lifts name the session, as on Today; the sets are one tap away.
                    Text(workout.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.ink)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text("Rest day")
                        .font(.subheadline)
                        .foregroundStyle(slot.editable ? Color.inkMuted : Color.inkFaint)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .contentShape(.rect)
        }

        if slot.workout != nil {
            Button { open(slot.date, monday: monday) } label: { content }
                .buttonStyle(.plain)
                .accessibilityIdentifier("program.day")
                .accessibilityHint(
                    slot.done ? "Shows what you logged"
                        : slot.missed ? "Opens the day on Today, to log it"
                        : "Opens the session to change it, or drag to another day to reorder"
                )
        } else if slot.editable {
            Button { open(slot.date, monday: monday) } label: { content }
                .buttonStyle(.plain)
                .accessibilityIdentifier("program.restDay")
                .accessibilityHint("Add a workout on this day, or drop a workout here")
        } else {
            content
                .accessibilityIdentifier("program.restDay")
        }
    }

    @ViewBuilder
    private func dayRowControls(_ slot: ProgramWeekEditor.DaySlot, in slots: [ProgramWeekEditor.DaySlot], pinnable: Bool, monday: Date) -> some View {
        let items = dayItems(slot.date)
        let pinned = !items.isEmpty && items.allSatisfy(\.pinned)
        let weekday = slot.date.formatted(.dateTime.weekday(.wide))
        let dayKey = SyncUnits.day(slot.date)
        let otherEditable = slots.filter { $0.editable && $0.date != slot.date }
        let otherWorkouts = slots.filter { $0.workout != nil && $0.date != slot.date }

        HStack(spacing: 4) {
            if slot.workout != nil, pinnable, pinned {
                Image(systemName: "pin.fill")
                    .font(.caption)
                    .foregroundStyle(Color.inkMuted)
                    .accessibilityLabel("Pinned")
            }
            Menu {
                if slot.workout != nil {
                    Button("Edit workout", systemImage: "pencil") { open(slot.date, monday: monday) }
                    if !otherEditable.isEmpty {
                        Menu("Move to…", systemImage: "arrow.left.arrow.right") {
                            ForEach(otherEditable) { target in
                                Button(targetLabel(target, verb: "swap")) {
                                    reorder(from: slot.date, to: target.date, monday: monday)
                                }
                            }
                        }
                        Menu("Copy to…", systemImage: "doc.on.doc") {
                            ForEach(otherEditable) { target in
                                Button(targetLabel(target, verb: "replace")) {
                                    copyDay(from: slot.date, to: target.date, monday: monday)
                                }
                            }
                        }
                    }
                    if pinnable {
                        Button(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.slash" : "pin") {
                            togglePin(slot.date)
                        }
                    }
                    Divider()
                    Button("Make rest day", systemImage: "moon", role: .destructive) {
                        clearToRest(slot.date, monday: monday)
                    }
                } else {
                    Button("Add workout", systemImage: "plus") { open(slot.date, monday: monday) }
                    let movable = otherEditable.filter { $0.workout != nil }
                    if !movable.isEmpty {
                        Menu("Move workout here…", systemImage: "arrow.down.to.line") {
                            ForEach(movable) { source in
                                Button(sourceLabel(source)) {
                                    reorder(from: source.date, to: slot.date, monday: monday)
                                }
                            }
                        }
                    }
                    if !otherWorkouts.isEmpty {
                        Menu("Copy workout here…", systemImage: "doc.on.doc") {
                            ForEach(otherWorkouts) { source in
                                Button(sourceLabel(source)) {
                                    copyDay(from: source.date, to: slot.date, monday: monday)
                                }
                            }
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.inkFaint)
                    .frame(width: 36, height: 36)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Actions for \(weekday)")
            .accessibilityIdentifier("program.day.actions.\(dayKey)")

            if slot.workout != nil {
                Image(systemName: "line.3.horizontal")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.inkFaint.opacity(0.65))
                    .frame(width: 18, height: 36)
                    .accessibilityHidden(true)
            }
        }
    }

    private func dragPreview(_ slot: ProgramWeekEditor.DaySlot) -> some View {
        HStack(spacing: 10) {
            Text(slot.date.formatted(.dateTime.weekday(.abbreviated)))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.inkMuted)
            Text(slot.workout?.title ?? "Workout")
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.ink)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.surface, in: .rect(cornerRadius: 14))
        .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
    }

    private func targetLabel(_ target: ProgramWeekEditor.DaySlot, verb: String) -> String {
        let day = target.date.formatted(.dateTime.weekday(.abbreviated))
        guard let workout = target.workout else { return "\(day) · Rest day" }
        return "\(day) · \(workout.title) (\(verb))"
    }

    private func sourceLabel(_ source: ProgramWeekEditor.DaySlot) -> String {
        let day = source.date.formatted(.dateTime.weekday(.abbreviated))
        return "\(day) · \(source.workout?.title ?? "Workout")"
    }

    private var loggedWorkoutDays: Set<Date> {
        Set(entries.filter { $0.kind == .workout }.map { Calendar.current.startOfDay(for: $0.timestamp) })
    }

    private func togglePin(_ date: Date) {
        guard !swipes.swiping() else { return }
        let items = dayItems(date)
        let pinned = !items.isEmpty && items.allSatisfy(\.pinned)
        // Pinned sessions stay open on Today without Pro (FIT-120), so pinning is Pro too.
        pro.gate {
            withAnimation(.settle) {
                for item in items { item.pinned = !pinned; item.updatedAt = .now }
                try? context.save()
            }
        }
    }

    private func handleDrop(_ payloads: [String], onto target: Date, monday: Date) -> Bool {
        dropTarget = nil
        guard let payload = payloads.first,
              let source = ProgramWeekEditor.parseDragPayload(payload, expectedWeekStart: monday),
              source != target else { return false }
        return reorder(from: source, to: target, monday: monday)
    }

    @discardableResult
    private func reorder(from source: Date, to target: Date, monday: Date) -> Bool {
        guard pro.active else { pro.paywall = true; return false }
        let plansItself = pro.weekSource(hasProgram: profiles.first?.programStart != nil)?.plansItself == true
        guard let plan = try? ProgramWeekEditor.ensurePlan(weekOf: monday, plansItself: plansItself, in: context),
              let outcome = try? ProgramWeekEditor.moveOrSwap(
                from: source, to: target, in: plan, loggedDays: loggedWorkoutDays, coached: coached, context: context
              ) else { return false }
        reorderTick += 1
        withAnimation(.settle) {
            toast = Toast(text: outcome.message) {
                withAnimation(.settle) { outcome.undo() }
            }
        }
        return true
    }

    private func clearToRest(_ date: Date, monday: Date) {
        guard pro.active else { pro.paywall = true; return }
        let plansItself = pro.weekSource(hasProgram: profiles.first?.programStart != nil)?.plansItself == true
        guard let plan = try? ProgramWeekEditor.ensurePlan(weekOf: monday, plansItself: plansItself, in: context),
              let outcome = try? ProgramWeekEditor.makeRestDay(
                date, in: plan, loggedDays: loggedWorkoutDays, context: context
              ) else { return }
        reorderTick += 1
        withAnimation(.settle) {
            toast = Toast(text: outcome.message) {
                withAnimation(.settle) { outcome.undo() }
            }
        }
    }

    private func copyDay(from source: Date, to target: Date, monday: Date) {
        guard pro.active else { pro.paywall = true; return }
        let plansItself = pro.weekSource(hasProgram: profiles.first?.programStart != nil)?.plansItself == true
        guard let plan = try? ProgramWeekEditor.ensurePlan(weekOf: monday, plansItself: plansItself, in: context),
              let outcome = try? ProgramWeekEditor.copyWorkout(
                from: source, to: target, in: plan, loggedDays: loggedWorkoutDays, coached: coached, context: context
              ) else { return }
        reorderTick += 1
        withAnimation(.settle) {
            toast = Toast(text: outcome.message) {
                withAnimation(.settle) { outcome.undo() }
            }
        }
    }

    private func thisWeek(_ monday: Date) -> [Planner.SketchDay] {
        let end = Calendar.current.date(byAdding: .day, value: 7, to: monday)!
        let slugs = Dictionary(templates.map { ($0.id, $0.slug) }, uniquingKeysWith: { first, _ in first })
        return planned.filter { $0.kind == .workout && $0.date >= monday && $0.date < end }.map {
            Planner.SketchDay(PlannedWorkout(date: $0.date, session: $0.slot ?? "Workout", exercise: $0.templateRef.flatMap { slugs[$0] } ?? "",
                                             targets: $0.targets, note: $0.note.isEmpty ? nil : $0.note), names: names)
        }.grouped()
    }

    /// FIT-357: planned, before today, and nothing logged.
    private func missed(_ date: Date) -> Bool { date < Calendar.current.startOfDay(for: .now) && !done(date) }

    private func dayItems(_ date: Date) -> [PlannedActivity] {
        planned.filter { $0.kind == .workout && Calendar.current.isDate($0.date, inSameDayAs: date) }
    }

    private func dayItems(in monday: Date) -> [PlannedActivity] {
        let end = Calendar.current.date(byAdding: .day, value: 7, to: monday)!
        return planned.filter { $0.kind == .workout && $0.date >= monday && $0.date < end }
    }

    /// Next week is only a preview until one of its sessions is opened: then it's saved, to be planned again
    /// when it starts, keeping what's pinned (Planner.ensureWeek).
    private func open(_ date: Date, monday: Date) {
        // FIT-453: the end of a swipe that started on a day isn't a tap on it.
        guard !swipes.swiping() else { return }
        // FIT-120: the program can be looked through without Pro; running it is Pro.
        guard pro.active else { return pro.paywall = true }
        // FIT-357: a missed day is logged where past days are, on Today, not changed as a plan.
        if missed(date) { return Navigator.shared.pushed = PushTarget(kind: .nudge, day: Calendar.current.startOfDay(for: date)) }
        let plansItself = pro.weekSource(hasProgram: profiles.first?.programStart != nil)?.plansItself == true
        _ = try? ProgramWeekEditor.ensurePlan(weekOf: monday, plansItself: plansItself, in: context)
        opened = Calendar.current.startOfDay(for: date)
    }

    @ViewBuilder private func session(_ date: Date) -> some View {
        let items = dayItems(date).sorted { $0.date < $1.date }
        if done(date) {
            SessionRecordView(planned: items)
        } else {
            let plan = try? Planner.plan(weekOf: date, in: context)
            let workoutTime = profiles.first?.workoutTime ?? 420
            let defaultDate = Calendar.current.date(byAdding: .minute, value: workoutTime, to: Calendar.current.startOfDay(for: date)) ?? date
            let anchor = Planner.Anchor(items) ?? Planner.Anchor(date: defaultDate, slot: "Workout", plan: plan)
            // An edited session is pinned, so regenerating the week keeps it.
            WorkoutDetailView(items: items, session: Planner.session(items, templates: templates), anchor: anchor, pushed: true) { _ in } onSave: { saved in
                for item in saved { item.pinned = true }
                if let plan {
                    if plan.weekStart > Calendar.current.startOfDay(for: .now),
                       plan.designedBy != ProgramDesigner.Source.model.rawValue {
                        plan.designedBy = ProgramWeekEditor.userDesigned
                    }
                    plan.updatedAt = .now
                }
                try? context.save()
            }
        }
    }

    private func workout(_ item: PlannedActivity) -> PlannedWorkout {
        let slugs = Dictionary(templates.map { ($0.id, $0.slug) }, uniquingKeysWith: { first, _ in first })
        return PlannedWorkout(date: Date(timeIntervalSinceReferenceDate: (item.date.timeIntervalSinceReferenceDate / 60).rounded(.down) * 60),
                              session: item.slot ?? "Workout", exercise: item.templateRef.flatMap { slugs[$0] } ?? "",
                              targets: item.targets, note: item.note.isEmpty ? nil : item.note, adjustedReason: item.adjustedReason,
                              group: item.group, main: item.main)
    }

    /// This week's sessions for the regenerate sheet: done, past and pinned ones are kept.
    private func regenerateDays(_ monday: Date) -> [RegenerateSheet.Day] {
        let end = Calendar.current.date(byAdding: .day, value: 7, to: monday)!
        let today = Calendar.current.startOfDay(for: .now)
        let items = planned.filter { $0.kind == .workout && $0.date >= monday && $0.date < end }
        let days = Dictionary(grouping: items) { Calendar.current.startOfDay(for: $0.date) }
        return days.keys.sorted().map { date in
            let rows = days[date]!.sorted { $0.date < $1.date }
            let kept: String? = done(date) ? "Done · kept" : date < today ? "Past · kept" : rows.allSatisfy(\.pinned) ? "Pinned · kept" : nil
            return RegenerateSheet.Day(date: date, session: rows.first?.slot ?? "Workout", items: rows, workouts: rows.map(workout), kept: kept)
        }
    }

    /// Writes the chosen sessions over their days, with an Undo that puts the old ones back.
    /// FIT-111: the program as a link: its brief, goals, days and this week's sessions, never weights or logs.
    private func shareProgram(_ profile: Profile) {
        let monday = Week.start(of: .now)
        let thisWeek = planned.filter { $0.date >= monday && $0.date < monday.addingTimeInterval(7 * 86_400) }
        toast = Toast(text: "Making your link…")
        Task {
            do {
                programLink = try await SharedProgram.link(profile: profile, goals: goals, thisWeek: thisWeek, templates: templates)
                toast = nil
                if programLink == nil { message = "Your program isn’t ready to share yet." }
            } catch {
                toast = nil
                message = "Couldn’t make a link. Check your connection and try again."
            }
        }
    }

    private func apply(_ changes: [(items: [PlannedActivity], workouts: [PlannedWorkout])], week: Int) {
        var undo: [(items: [PlannedActivity], workouts: [PlannedWorkout])] = []
        for change in changes {
            let old = change.items.sorted { $0.date < $1.date }.map(workout)
            undo.append((replace(change.items, with: change.workouts), old))
        }
        guard !undo.isEmpty else { return }
        toast = Toast(text: "Week \(week) updated") { for change in undo { _ = replace(change.items, with: change.workouts) } }
    }

    private func replace(_ items: [PlannedActivity], with workouts: [PlannedWorkout]) -> [PlannedActivity] {
        (try? Planner.replace(items, with: workouts, templates: templates, in: context)) ?? []
    }

    private func done(_ date: Date) -> Bool {
        entries.contains { $0.kind == .workout && Calendar.current.isDate($0.timestamp, inSameDayAs: date) }
    }

    private var names: [String: String] { Dictionary(templates.map { ($0.slug, $0.name) }, uniquingKeysWith: { first, _ in first }) }

    // MARK: Changing the program (FIT-41, FIT-44)

    /// The whole-program sheet closed: if anything changed, the rest of this week is planned again, with an Undo
    /// that puts the settings and the sessions back.
    private func replanned() {
        guard let profile = profiles.first, let before, before != ProgramSettings(profile) else { return }
        try? context.save()
        let removed = replanWeek(nil)
        refreshNextWeek()
        toast = Toast(text: "Program re-planned") {
            before.restore(to: profile, goals: goals)
            try? context.save()
            replanWeek(removed)
            refreshNextWeek()
        }
    }

    /// This week from today on, planned again (or put back to `workouts`). Done, past and pinned days stay.
    @discardableResult
    private func replanWeek(_ workouts: [PlannedWorkout]?) -> [PlannedWorkout] {
        guard let plan = try? Planner.plan(weekOf: .now, in: context) else { return [] }
        let keep = Set(regenerateDays(Week.start(of: .now)).filter { $0.kept != nil }.map(\.date))
        let workouts = workouts ?? (try? Planner.preview(weekOf: .now, in: context)) ?? []
        return (try? Planner.replan(plan, with: workouts, keep: keep, templates: templates, in: context)) ?? []
    }

    /// A trip, read by code from the words: travel weeks are dumbbells and bodyweight, and the deload moves into them.
    private func takeFromCoach() {
        if let said = coach.take(for: .program) { pro.gate { heard(said) } }
    }

    private func heard(_ said: String) {
        guard let profile = profiles.first, let weeks = profile.program, let start = profile.programStart,
              let target = profile.targetDate else { return }
        let words = said.lowercased()
        let isTrip = ["travel", "trip", "away", "hotel", "vacation", "holiday", "visiting", "out of town"].contains { words.contains($0) }
        guard isTrip, let trip = SpokenDates.range(in: said, after: .now) else {
            message = "For now the program can change for a trip. Try “I’m traveling November 9 to 20”."
            return
        }
        let added = ProgramPlan.travelWeeks(from: trip.start, to: trip.end, start: start, count: weeks.count,
                                            trainingDays: profile.trainingDays)
        guard !added.isEmpty else {
            message = "That trip doesn’t miss a training day in the program."
            return
        }
        let travel = Set(profile.travelWeeks).union(added).sorted()
        let after = ProgramPlan.weeks(count: weeks.count, deloadEvery: profile.deloadEveryWeeks ?? AgeTier.of(age: profile.age).deloadEveryWeeks,
                                      travel: Set(travel))
        func deloads(_ weeks: [ProgramWeek]) -> [Int] { weeks.indices.filter { weeks[$0].kind == .deload } }
        let numbers = added.sorted().map { $0 + 1 }
        func day(_ date: Date) -> String { date.formatted(.dateTime.month(.abbreviated).day()) }
        var rows = [AmendSheet.Row(head: (numbers.count == 1 ? "Week \(numbers[0])" : "Weeks \(numbers.first!)–\(numbers.last!)") + " · travel",
                                   tag: "\(day(trip.start)) – \(day(trip.end))", line: "Dumbbells and bodyweight only.")]
        let moved = deloads(after).filter { !deloads(weeks).contains($0) }
        let was = deloads(weeks).filter { !deloads(after).contains($0) }
        if let to = moved.first {
            rows.append(AmendSheet.Row(head: "Deload moves to week \(to + 1)", tag: was.first.map { "was week \($0 + 1)" } ?? "",
                                       line: "A lighter week while away, so you come back fresh."))
        }
        rows.append(AmendSheet.Row(head: "Target date \(day(target))", tag: "stays",
                                   line: "Goals hold while away, then pick up where they left off."))
        amend = AmendSheet.Amend(said: said, travel: travel, rows: rows)
    }

    private func applyTravel(_ travel: [Int]) {
        guard let profile = profiles.first else { return }
        let before = profile.travelWeeks
        profile.travelWeeks = travel
        profile.updatedAt = .now
        try? context.save()
        if let first = travel.first(where: { !before.contains($0) }) { withAnimation(.settle) { selected = first } }
        toast = Toast(text: "Program changed") {
            profile.travelWeeks = before
            profile.updatedAt = .now
            try? context.save()
        }
    }

    // MARK: Goals

    /// The goals the program works towards: those onboarding offers.
    private var programGoals: [(goal: Goal, option: String)] {
        activeGoals.compactMap { goal in
            GoalOption.all.first { $0.metric == goal.metric }.map { (goal, $0.id) }
        }
    }

    /// The app's own program, which the goal cards follow when there is one.
    private struct ProgramSpan {
        var weeks: [ProgramWeek]
        var start: Date
        var current: Int
        var end: Date
    }

    /// The goal deck. With a program (FIT-39) every card runs over its weeks; without one (FIT-342, a coach's client)
    /// each goal runs from the day it was set to its own date, and its progress is still worked out from their logs.
    private func goalList(_ program: ProgramSpan?) -> some View {
        let sets = Planner.loggedSets(entries, templates: templates)
        let weighIns = entries.filter { $0.kind == .bodyweight }.compactMap { entry in
            entry.measurements.first { $0.metric == "weight_lb" }.map { DatedValue(date: entry.timestamp, value: $0.value) }
        }
        let items = programGoals
        let spans: [(start: Date, end: Date)] = items.map { item in
            program.map { (start: $0.start, end: $0.end) }
                ?? GoalProgress.span(created: item.goal.createdAt, deadline: item.goal.deadline, today: .now)
        }
        let standings: [(now: Double?, pace: GoalProgress.Pace?)] = items.indices.map { position in
            let standing = GoalCard.standing(items[position].goal, weeks: program?.weeks ?? [], start: spans[position].start,
                                             end: spans[position].end, current: program?.current ?? 0, sets: sets, weighIns: weighIns)
            return (standing.now, standing.pace)
        }
        // FIT-370: the deck's first card is the overview; goal n is card n + 1.
        let index = Binding(get: { min(goalIndex, items.count) }, set: { goalIndex = $0 })
        return VStack(alignment: .leading, spacing: 0) {
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        chip("Overview", on: index.wrappedValue == 0) { withAnimation(.settle) { index.wrappedValue = 0 } }
                            .id(0)
                        ForEach(items.indices, id: \.self) { item in
                            let position = item + 1
                            let on = position == index.wrappedValue
                            let option = GoalOption.with(id: items[item].option)!
                            Button { withAnimation(.settle) { index.wrappedValue = position } } label: {
                                Text(WeekReport.short(option)).font(.subheadline.weight(.semibold))
                                    .foregroundStyle(on ? Color(.systemBackground) : .secondary)
                                    .padding(.horizontal, 14).frame(minHeight: 34)
                                    .background(on ? Color.primary : Color.surface, in: .capsule)
                                    .contentShape(.capsule)
                            }
                            .buttonStyle(.plain)
                            .id(position)
                            .accessibilityLabel(option.name)
                            .accessibilityAddTraits(on ? .isSelected : [])
                            .contextMenu {
                                Button("Drop This Goal", systemImage: "trash", role: .destructive) { drop(items[item].goal) }
                            }
                        }
                        addGoalChip
                    }
                    .padding(.horizontal, 22)
                }
                .scrollIndicators(.hidden)
                .onChange(of: index.wrappedValue) { _, position in withAnimation(.settle) { reader.scrollTo(position, anchor: .center) } }
            }
            .padding(.top, 10)
            SwipeDeck(index: index, count: items.isEmpty ? 0 : items.count + 1) { position in
                if position == 0 {
                    overview(items, standings: standings, program: program) { item in withAnimation(.settle) { index.wrappedValue = item + 1 } }
                } else {
                let item = items[position - 1]
                let option = GoalOption.with(id: item.option)!
                GoalCard(goal: item.goal, option: option, weeks: program?.weeks ?? [], start: spans[position - 1].start,
                         end: spans[position - 1].end, current: program?.current ?? 0,
                         sets: sets, weighIns: weighIns, next: (option.exercise ?? (option.measure == .time ? Running.outdoor : nil)).flatMap(nextWorkout),
                         update: { updating = item.goal }, change: { changing = item.goal })
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 8)
            .padding(.bottom, 20)
        }
        .overlay {
            if items.isEmpty {
                ContentUnavailableView {
                    Label("No goals yet", systemImage: "target")
                } actions: {
                    Button("Add a Goal") { addingGoal = true }.buttonStyle(.primary)
                }
            }
        }
    }

    private func chip(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(.semibold))
                .foregroundStyle(on ? Color(.systemBackground) : .secondary)
                .padding(.horizontal, 14).frame(minHeight: 34)
                .background(on ? Color.primary : Color.surface, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// FIT-370: the goals at a glance, as the deck's first card rather than a line over every goal: where the program
    /// is, how they stand together, then a row per goal (now → target and its pace) that opens its card.
    private func overview(_ items: [(goal: Goal, option: String)], standings: [(now: Double?, pace: GoalProgress.Pace?)],
                          program: ProgramSpan?, open: @escaping (Int) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let program {
                Text("Week \(program.current + 1) of \(program.weeks.count)").font(.subheadline).foregroundStyle(.secondary)
            }
            Text(Self.summary(standings.compactMap(\.pace)) ?? "Your goals").font(.display(28, weight: .bold, relativeTo: .title))
                .fixedSize(horizontal: false, vertical: true).padding(.top, 4).padding(.bottom, 8)
            ForEach(items.indices, id: \.self) { item in
                let option = GoalOption.with(id: items[item].option)!
                let goal = items[item].goal
                Button { open(item) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(option.name).font(.headline)
                            Text("\(standings[item].now.map(option.format) ?? "–") → \(option.format(goal.target)) \(option.shownUnit)")
                                .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                        }
                        Spacer(minLength: 8)
                        if let pace = standings[item].pace { PaceChip(pace: pace) }
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.inkFaint)
                    }
                    .padding(.vertical, 12).contentShape(.rect)
                }
                .buttonStyle(.plain)
                if item < items.count - 1 { Divider() }
            }
        }
        .padding(24)
        .scrollsWhenTall()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardBackground()
    }

    /// "1 ahead, 2 on pace, 1 behind, 2 starting" (FIT-370: the overview counts every goal).
    static func summary(_ paces: [GoalProgress.Pace]) -> String? {
        let parts = [(GoalProgress.Pace.ahead, "ahead"), (.onPace, "on pace"), (.behind, "behind"), (.starting, "starting")].compactMap { pace, word in
            let count = paces.filter { $0 == pace }.count
            return count > 0 ? "\(count) \(word)" : nil
        }
        guard !parts.isEmpty else { return nil }
        let text = parts.joined(separator: ", ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// The day of the next planned workout with this exercise, today included.
    private func nextWorkout(_ exercise: String) -> Date? {
        let today = Calendar.current.startOfDay(for: .now)
        let ids = Set(templates.filter { $0.slug == exercise }.map(\.id))
        return planned.first { $0.kind == .workout && $0.date >= today && $0.templateRef.map(ids.contains) == true }?.date
    }

    /// FIT-233: a blue ring + at the end of the goals, as Today's add rows.
    private var addGoalChip: some View {
        Button { addingGoal = true } label: {
            Image(systemName: "plus").font(.caption.weight(.bold)).foregroundStyle(Plate.current.mark)
                .frame(width: 34, height: 34).overlay(Circle().strokeBorder(Plate.current.mark, lineWidth: 1.5))
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add a goal")
    }

    /// FIT-233: they drop a goal themselves; it stays, abandoned, so the coach sees it went.
    private func drop(_ goal: Goal) {
        goal.status = .abandoned
        goal.setBy = nil
        goal.updatedAt = .now
        try? context.save()
        goalIndex = 0
        toast = Toast(text: "Goal dropped.")
    }
}

extension Planner {
    /// One day of a week card: the session and its exercises in a line, e.g. "Back Squat 3×5 · 135, Pull-up 3×5".
    struct SketchDay: Identifiable {
        var date: Date
        var session: String
        var lifts: String
        /// Exercises past the first two, which are only counted.
        var more = 0
        /// The day's exercises by name, warm-ups left out, for its title.
        var exercises: [String] = []
        var id: Date { date }

        /// "Squat, bench press, row", as Today names a session (FIT-297), or the session's own name with no lifts.
        var title: String { exercises.isEmpty ? session : TodayScreen.title(lifts: exercises) }

        init(_ workout: PlannedWorkout, names: [String: String]) {
            date = Calendar.current.startOfDay(for: workout.date)
            session = workout.session
            let warmup = workout.note == TrainingGenerator.warmupNote
            lifts = warmup ? "" : "\(names[workout.exercise] ?? workout.exercise) \(Self.dose(workout))"
            exercises = warmup ? [] : [names[workout.exercise] ?? workout.exercise]
        }

        /// "3×5 · 135", "3 × 45 s", "3 × 30 m".
        static func dose(_ workout: PlannedWorkout) -> String {
            if workout.target("reps") == nil,
               let each = Coach.amount(reps: nil, meters: workout.target("distance_m"), seconds: workout.target("duration_s")) {
                return Coach.sets(workout.target("sets") ?? 1, of: each, reps: false)
            }
            let sets = Coach.number(workout.target("sets") ?? 1)
            let reps = "\(sets)×\(Coach.number(workout.target("reps") ?? 0))"
            if let load = workout.target("load_lb") ?? workout.target("load_lb_hand") { return "\(reps) · \(Coach.number(load))" }
            return reps
        }
    }
}

extension [Planner.SketchDay] {
    /// One entry per day, its exercises joined.
    func grouped() -> [Planner.SketchDay] {
        var days: [Planner.SketchDay] = []
        for item in self {
            if let last = days.indices.last, days[last].date == item.date {
                guard !item.lifts.isEmpty else { continue }
                days[last].exercises += item.exercises
                if days[last].lifts.isEmpty || !days[last].lifts.contains(",") {
                    days[last].lifts += (days[last].lifts.isEmpty ? "" : ", ") + item.lifts
                } else {
                    days[last].more += 1
                }
            } else {
                days.append(item)
            }
        }
        return days
    }
}
