import SwiftUI
import SwiftData

/// A planned session as blocks (FIT-21, prototype artboard 2). Everything is editable in place with the one session
/// editor (TKL-753, `BlockEditor`, which Today opens too): every set shows its reps and load, tapping one opens the
/// thumb stepper, and each block's footer has Swap, + Set and a menu for superset, move and remove. A planned session
/// saves each change as it's made, with Undo (TKL-759, saving model a); a workout of your own is built here and
/// handed over by Start.
struct WorkoutDetailView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var detailZoom
    @Query(sort: \Template.name) private var templates: [Template]
    let items: [PlannedActivity]
    var startTitle: String?
    /// FIT-235: logging a past day isn't starting a workout, so it doesn't show Play.
    var startIcon = "play.fill"
    /// Called with the saved rows when the user starts the session from here.
    var onStart: ([PlannedActivity]) -> Void = { _ in }
    /// Called with the saved rows after Save.
    var onSave: ([PlannedActivity]) -> Void = { _ in }
    /// FIT-120: a workout of your own, nothing planned: Start hands over the session as built, and there's no Save.
    var onStartOwn: ((SessionPlan) -> Void)?
    /// Pushed rather than presented: the system Back button leaves instead of Cancel.
    var pushed = false
    @State private var session: SessionPlan
    @State private var original: SessionPlan
    /// The rows as last saved: a change saves over these (new rows are inserted, removed ones deleted).
    @State private var saved: [PlannedActivity]
    /// The session's day, slot and plan, so it can still be saved once an edit has removed every row (TKL-753).
    @State private var anchor: Planner.Anchor?
    @State private var collapsed: Set<UUID> = []
    @State private var selected: Cell?
    @State private var toast: Toast?
    /// The session before the changes the showing Undo would take back; nil once the toast goes.
    @State private var undoTo: SessionPlan?
    @State private var undoing = false
    @State private var picking: Picking?
    @State private var howTo: String?
    /// TKL-935 (D3, D4): swap flip counters and moved-block lift highlight.
    @State private var swapFlips: [Int: Int] = [:]
    @State private var liftedBlock: Int?

    /// FIT-81: what the exercise picker is for.
    enum Picking: Identifiable {
        case swap(block: Int, movement: Int, exercise: String)
        case add
        /// FIT-300: an exercise for the warm-up.
        case addWarmup
        var id: String {
            switch self {
            case .swap(let block, let movement, _): "swap \(block) \(movement)"
            case .add: "add"
            case .addWarmup: "add warm-up"
            }
        }
    }

    /// The number being changed in the bottom stepper.
    typealias Cell = BlockEditor.Cell

    /// TKL-759 (a): a planned session saves as it's changed. A workout of your own (nothing planned yet) is built here
    /// and handed over by Start.
    private var autosaves: Bool { onStartOwn == nil && !items.isEmpty }

    init(items: [PlannedActivity], session: SessionPlan, startTitle: String? = nil, startIcon: String = "play.fill",
         pushed: Bool = false, onStart: @escaping ([PlannedActivity]) -> Void = { _ in },
         onSave: @escaping ([PlannedActivity]) -> Void = { _ in }, onStartOwn: ((SessionPlan) -> Void)? = nil) {
        self.items = items
        self.onStartOwn = onStartOwn
        self.startTitle = startTitle
        self.startIcon = startIcon
        self.onStart = onStart
        self.onSave = onSave
        self.pushed = pushed
        _session = State(initialValue: session)
        _original = State(initialValue: session)
        _saved = State(initialValue: items)
        _anchor = State(initialValue: Planner.Anchor(items))
    }

    var body: some View {
        let names = Dictionary(templates.map { ($0.slug, $0.name) }, uniquingKeysWith: { first, _ in first })
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    header
                    // FIT-300: the warm-up on a card of its own, first; the lifts after it lettered from A.
                    if session.blocks.contains(where: { $0.rounds == 0 }) { warmupCard(names) }
                    ForEach(Array(session.blocks.enumerated()), id: \.element.id) { index, block in
                        if block.rounds > 0 {
                            blockCard(index, block, names, letter: SessionPlan.letter(session.blocks[..<index].filter { $0.rounds > 0 }.count))
                                .id(block.id)
                                .motionTransition(.asymmetric(
                                    insertion: .offset(y: 22).combined(with: .scale(scale: 0.92, anchor: .bottom)).combined(with: .opacity),
                                    removal: .scale(scale: 0.92, anchor: .top).combined(with: .opacity)
                                ))
                        }
                    }
                    HStack(spacing: 10) {
                        addButton("Add exercise") { picking = .add }
                            .matchedTransitionSource(id: "addExercise", in: detailZoom)
                        addButton("Add warm-up") { picking = .addWarmup }
                            .matchedTransitionSource(id: "addWarmup", in: detailZoom)
                    }
                }
                .padding(16)
            }
            .onChange(of: selected) { _, cell in
                if let cell, session.blocks.indices.contains(cell.block) {
                    withAnimation { proxy.scrollTo(session.blocks[cell.block].id, anchor: .center) }
                }
            }
        }
        .screenBackground()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if autosaves {
                // Every change is already saved: there's nothing to cancel.
                if !pushed { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.fontWeight(.semibold) } }
            } else {
                if !pushed { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
                if onStartOwn == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { onSave(save()); dismiss() }.disabled(session.items == original.items || session.blocks.isEmpty)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) { bottom(names) }
        .overlay(alignment: .bottom) { ToastView(toast: $toast).padding(.bottom, selected == nil ? 84 : 250) }
        .animation(.settle, value: toast)
        .onChange(of: session) { old, new in changed(from: old, to: new) }
        .onChange(of: toast) { if toast == nil { undoTo = nil } }
        .sheet(item: Binding(get: { howTo.map(HowToID.init) }, set: { howTo = $0?.id })) { item in
            let names = Dictionary(templates.map { ($0.slug, $0.name) }, uniquingKeysWith: { first, _ in first })
            HowToSheet(pages: HowToPage.pages(session, names: names, templates: templates), start: item.id, history: true)  // TKL-793: Last time, as from Today
        }
        .sheet(item: $picking) { picking in
            let inSession = Set(session.blocks.flatMap(\.movements).map(\.exercise))
            Group {
                switch picking {
                case .swap(let block, let movement, let exercise):
                    ExercisePicker(title: "Swap \(names[exercise] ?? exercise)", replacing: exercise, excluding: inSession) { slug in
                        withMotion(.settle) {
                            swapFlips[block, default: 0] += 1
                            session.swap(block: block, movement: movement, to: slug)
                        }
                    }
                case .add:
                    ExercisePicker(title: "Add exercise", excluding: inSession) { slug in
                        withMotion(.settle) { session.add(slug) }
                    }
                case .addWarmup:
                    ExercisePicker(title: "Add to the warm-up", excluding: inSession, warmup: true) { slug in
                        withMotion(.settle) { session.addWarmup(slug) }
                    }
                }
            }
            .zoomNavigation(sourceID: pickerZoomID(picking), in: detailZoom)
        }
    }

    private func pickerZoomID(_ picking: Picking) -> String {
        switch picking {
        case .swap(let block, _, _): "swap-\(block)"
        case .add: "addExercise"
        case .addWarmup: "addWarmup"
        }
    }

    private func pulseMoveLift(_ targetIndex: Int) {
        guard !reduceMotion else { return }
        liftedBlock = targetIndex
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(380))
            if liftedBlock == targetIndex { liftedBlock = nil }
        }
    }

    private func addButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: "plus")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 52)
                .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.secondary.opacity(0.4), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    // MARK: Header

    /// The day, the session's name, one quiet line of what's in it, and the coach's reason as text (not chips).
    private var header: some View {
        let rpe = session.blocks.flatMap(\.movements).flatMap(\.sets).compactMap { $0.value("rpe") }.max()
        let sets = session.blocks.flatMap(\.movements).reduce(0) { $0 + $1.working.count }
        let reasons = Set(session.blocks.flatMap(\.movements).flatMap(\.sets).compactMap(\.adjustedReason)).subtracting(["edited"]).sorted()
        return VStack(alignment: .leading, spacing: 6) {
            if let date = items.first?.date {
                Text(date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Color.inkMuted)
            }
            Text(title).font(.display(30)).fixedSize(horizontal: false, vertical: true)
            Text((["\(sets) working \(sets == 1 ? "set" : "sets")"] + [rpe.map { "RPE ≤ \(Self.number($0))" }].compactMap { $0 }).joined(separator: " · "))
                .font(.subheadline).foregroundStyle(Color.inkMuted)
            ForEach(reasons, id: \.self) { Text($0).font(.subheadline).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(.bottom, 10)
    }

    /// The coach's name for the session, or its lifts ("Squat, bench press, row", as Today and Program say it) in place
    /// of a generated "Day A".
    private var title: String {
        let slot = items.first?.slot ?? "Workout"
        let names = Dictionary(templates.map { ($0.slug, $0.name) }, uniquingKeysWith: { first, _ in first })
        let lifts = session.blocks.filter { $0.rounds > 0 }.flatMap(\.movements).map { names[$0.exercise] ?? $0.exercise }
        guard !lifts.isEmpty, slot == "Workout" || slot.wholeMatch(of: /Day [A-Z]/) != nil else { return slot }
        return TodayScreen.title(lifts: lifts)
    }

    /// FIT-300: the warm-up items together, on a card of their own.
    private func warmupCard(_ names: [String: String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Warm-up").font(.headline)
            WarmupList(session: $session, names: names)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: .rect(cornerRadius: 24))
    }

    // MARK: Blocks

    private func blockCard(_ index: Int, _ block: SessionPlan.Block, _ names: [String: String], letter: String) -> some View {
        let open = !collapsed.contains(block.id)
        let lifted = liftedBlock == index
        let flipCount = swapFlips[index, default: 0]
        let reduced = reduceMotion
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                // TKL-793: a lift's card leads with its demo, one tap from the how-to; a superset's are on its lifts' lines.
                if !block.isGroup, let movement = block.movements.first {
                    DemoTile(slug: movement.exercise, name: names[movement.exercise] ?? movement.exercise) { howTo = movement.exercise }
                }
                Button {
                    withMotion(.tap) { if open { collapsed.insert(block.id) } else { collapsed.remove(block.id) } }
                } label: {
                    HStack(spacing: 12) {
                        BlockBadge(letter: letter)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(Self.kind(block)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                .contentTransition(reduceMotion ? .identity : .numericText())
                            Text(block.movements.map { names[$0.exercise] ?? $0.exercise }.joined(separator: " + "))
                                .font(.headline).multilineTextAlignment(.leading)
                                .keyframeAnimator(initialValue: 0.0, trigger: flipCount) { content, angle in
                                    content.rotation3DEffect(.degrees(reduced ? 0 : angle), axis: (x: 1, y: 0, z: 0))
                                } keyframes: { _ in
                                    KeyframeTrack {
                                        LinearKeyframe(-90, duration: 0.14)
                                        SpringKeyframe(0, duration: 0.28)
                                    }
                                }
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.down").rotationEffect(.degrees(open ? 180 : 0)).foregroundStyle(.secondary)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            if open {
                BlockEditor(session: $session, index: index, names: names, templates: templates, selected: $selected,
                            onSwap: { picking = .swap(block: $0, movement: $1, exercise: $2) }, onHowTo: { howTo = $0 }, tiles: true,
                            zoomNamespace: detailZoom,
                            onMoved: { _, to in pulseMoveLift(to) })
                    .padding(.leading, block.isGroup ? 14 : 0)
                    .background(alignment: .leading) {
                        if block.isGroup {
                            AnimatedSupersetBracket(reduceMotion: reduceMotion)
                                .frame(width: 8)
                                .padding(.vertical, 8)
                        }
                    }
                    .motionTransition(SessionList.unfold)
            }
        }
        .padding(14)
        .background(.background, in: .rect(cornerRadius: 24))
        .scaleEffect(lifted && !reduceMotion ? 1.03 : 1)
        .shadow(color: lifted && !reduceMotion ? .black.opacity(0.16) : .clear, radius: 14, y: 8)
        .zIndex(lifted ? 2 : 0)
        .animation(reduceMotion ? nil : .settle, value: lifted)
    }

    // MARK: Bottom

    @ViewBuilder private func bottom(_ names: [String: String]) -> some View {
        if selected != nil {
            SetStepper(session: $session, selected: $selected, names: names)
            .background(.bar)
            .motionTransition(.scale(scale: 0.92, anchor: .top).combined(with: .opacity))
        } else if let startTitle {
            Button {
                if let onStartOwn {
                    dismiss()
                    onStartOwn(session)
                    return
                }
                let saved = save()
                dismiss()
                onStart(saved)
            } label: {
                Label(startTitle, systemImage: startIcon).font(.headline).frame(maxWidth: .infinity, minHeight: 56)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.roundedRectangle(radius: 18))
            .tint(Color(.label))
            .foregroundStyle(Color(.systemBackground))
            .disabled(session.blocks.isEmpty)
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
    }

    @discardableResult
    private func save() -> [PlannedActivity] {
        if autosaves { return saved }
        guard session.items != original.items else { return items }
        return Planner.save(session, over: items, templates: templates, in: context)
    }

    /// TKL-759 (a): each change is saved over the rows as last saved, and Undo takes back everything since its toast came.
    private func changed(from old: SessionPlan, to new: SessionPlan) {
        // An emptied session is saved too (every lift removed); its anchor lets Undo or an add write it back.
        guard autosaves, old.items != new.items else { return }
        saved = Planner.save(new, over: saved, templates: templates, in: context, anchor: anchor)
        try? context.save()
        onSave(saved)
        if undoing { undoing = false; return }
        if undoTo == nil { undoTo = old }
        toast = Toast(text: "Saved") {
            guard let before = undoTo else { return }
            undoing = true
            withAnimation(.settle) { selected = nil; session = before }
            undoTo = nil
        }
    }

    /// "MAIN LIFT", "SUPERSET · 3 ROUNDS" or "ACCESSORY" above the block's name.
    nonisolated static func kind(_ block: SessionPlan.Block) -> String {
        if block.isGroup {
            return "\(block.movements.count == 2 ? "SUPERSET" : "CIRCUIT") · \(block.rounds) ROUND\(block.rounds == 1 ? "" : "S")"
        }
        let sets = block.movements.first?.sets ?? []
        let dose = block.movements.first.map(compact) ?? ""
        return (sets.contains(where: \.isWarmup) ? "MAIN LIFT · " : "") + dose
    }

    // MARK: Formatting

    /// The numbers a set can change: its reps (or time or distance) and its load.
    nonisolated static func editable(_ set: SessionPlan.PlannedSet) -> [String] {
        ["reps", "duration_s", "distance_m", "load_lb", "load_lb_hand"].filter { set.value($0) != nil }
    }

    /// "3×5 · 140" for the working sets; differing numbers show as a range, "3×10 · 85–90".
    nonisolated static func compact(_ movement: SessionPlan.Movement) -> String {
        let working = movement.working
        guard let first = working.first else { return "" }
        func range(_ metric: String) -> String {
            let values = working.compactMap { $0.value(metric) }
            guard let low = values.min(), let high = values.max() else { return "" }
            return low == high ? number(low) : "\(number(low))–\(number(high))"
        }
        let metrics = editable(first)
        let amount = metrics.first.map(range) ?? ""
        let load = metrics.dropFirst().first.map { " · \(range($0))" } ?? ""
        return "\(working.count)×\(amount)\(load)"
    }

    nonisolated static func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...1))) }

    nonisolated static func step(_ metric: String) -> Double {
        switch metric {
        case "rpe": 0.5
        case "duration_s", "distance_m", "load_lb", "load_lb_hand": 5
        default: 1
        }
    }

    nonisolated static func label(_ metric: String) -> String {
        ["sets": "Sets", "reps": "Reps", "load_lb": "Load", "load_lb_hand": "Load per hand", "rpe": "RPE cap",
         "duration_s": "Time", "distance_m": "Distance"][metric] ?? Goal.label(metric)
    }
}

/// The block letter in a dark rounded square, as in the prototype. TKL-935 (D5): re-letters with a roll.
struct BlockBadge: View {
    let letter: String
    var size: CGFloat = 36
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(letter)
            .font(.system(size: size * 0.55, weight: .bold)) // ui-score: allow dynamic-type: glyph sized to its fixed frame
            .contentTransition(reduceMotion ? .opacity : .numericText())
            .animation(reduceMotion ? nil : .tap, value: letter)
            .foregroundStyle(Color.canvas)
            .frame(width: size, height: size)
            .background(Color.ink, in: .rect(cornerRadius: size * 0.3))
    }
}

struct HowToID: Identifiable {
    var id: String
}
