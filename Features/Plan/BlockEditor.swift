import SwiftUI

/// TKL-753: the one session editor. A block's sets, each a row whose numbers open the bottom stepper (`SetStepper`), and
/// swipe a set left to delete it (TKL-766); its footer: rest, then ⋯ (superset, ungroup, move, remove last set, how-to, remove), Swap and + Set. Program › session
/// shows it in every block card; Today opens it in place under a lift. Every change goes through `session`.
struct BlockEditor: View {
    @Binding var session: SessionPlan
    let index: Int
    let names: [String: String]
    let templates: [Template]
    /// The number being changed in the bottom stepper.
    @Binding var selected: Cell?
    var onSwap: (_ block: Int, _ movement: Int, _ exercise: String) -> Void
    var onHowTo: (String) -> Void
    /// Today opens the card on its own fill, so the numbers sit on the surface colour there.
    var onFill = false
    /// TKL-793: a superset's lifts lead with their demo tiles (Program); Today's rows already have them.
    var tiles = false
    /// TKL-935 (D2, D3): namespace for cell → SetStepper and Swap → ExercisePicker zoom transitions.
    var zoomNamespace: Namespace.ID? = nil
    /// TKL-935 (D4): notifies the host when a block is moved so it can lift with scale and shadow while siblings part.
    var onMoved: ((_ from: Int, _ to: Int) -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var rowsRevealed = false
    @State private var addSetTick = 0

    static func cellZoomID(_ cell: Cell) -> String {
        "cell-\(cell.block)-\(cell.movement)-\(cell.set)-\(cell.metric)"
    }

    /// TKL-793: "How to Do It" stays in ⋯ only for an exercise without a demo tile (no clip, no photo) that still has
    /// steps or a YouTube link.
    nonisolated static func menuHowTo(_ slug: String, steps: [String]) -> Bool {
        DemoTileContent.of(slug) == .none && (!steps.isEmpty || ExerciseVideos.bundled[slug] != nil)
    }

    /// The number being changed in the bottom stepper.
    struct Cell: Equatable {
        var block: Int, movement: Int, set: Int
        var metric: String
    }

    var body: some View {
        if session.blocks.indices.contains(index) {
            let block = session.blocks[index]
            let letter = SessionPlan.letter(session.blocks[..<index].filter { $0.rounds > 0 }.count)
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(block.movements.enumerated()), id: \.element.id) { m, movement in
                    if block.isGroup {
                        let name = names[movement.exercise] ?? movement.exercise
                        HStack(spacing: 12) {
                            // TKL-793: in Program's card each superset lift leads with its demo (Today's rows have theirs).
                            if tiles { DemoTile(slug: movement.exercise, name: name) { onHowTo(movement.exercise) } }
                            Text("\(letter)\(m + 1)  \(name)")
                                .font(.subheadline.weight(.semibold))
                                .contentTransition(reduceMotion ? .opacity : .numericText())
                                .animation(reduceMotion ? nil : .tap, value: letter)
                        }
                    }
                    if let note = movement.working.first?.note, !note.isEmpty {
                        Text(note).font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(Array(movement.sets.enumerated()), id: \.element.id) { s, set in
                        let label = set.isWarmup ? "W" : "\(movement.sets[..<s].filter { !$0.isWarmup }.count + 1)"
                        setRow(set, label: label, name: names[movement.exercise] ?? movement.exercise,
                               load: loadMetric(movement.exercise), weighted: weighted(movement.exercise),
                               id: { "set.\(m).\(label).\($0)" },
                               cell: { Cell(block: index, movement: m, set: s, metric: $0) })
                            .opacity(rowsRevealed || reduceMotion ? 1 : 0)
                            .offset(y: rowsRevealed || reduceMotion ? 0 : -6)
                            .animation(
                                reduceMotion ? nil : .settle.delay(CascadeMotion.delay(index: s, step: 0.03, reduceMotion: reduceMotion)),
                                value: rowsRevealed
                            )
                            .motionTransition(.asymmetric(
                                insertion: .offset(y: -26).combined(with: .scale(scale: 0.92, anchor: .top)).combined(with: .opacity),
                                removal: .scale(scale: 0.94).combined(with: .opacity)
                            ))
                            .swipeToDelete(enabled: session.canRemove(block: index, movement: m, set: s),
                                           label: set.isWarmup ? "Delete warm-up set" : block.isGroup ? "Delete round \(label)" : "Delete set \(label)") {
                                withMotion(.settle) { selected = nil; session.removeSet(block: index, movement: m, set: s) }
                            }
                    }
                }
                footer(block)
            }
            .sensoryFeedback(.tick, trigger: addSetTick)
            .onAppear { rowsRevealed = true }
        }
    }

    /// The load a bodyweight exercise takes when one's added: each dumbbell or kettlebell, else pounds on the body.
    private func loadMetric(_ slug: String) -> String {
        let equipment = templates.first { $0.slug == slug }?.values("equipment") ?? []
        return !Set(equipment).isDisjoint(with: ["dumbbells", "kettlebells"]) && !equipment.contains("barbell") ? "load_lb_hand" : "load_lb"
    }

    /// Done with a weight (dumbbells, a barbell…): with none set yet it says so, never "bodyweight".
    private func weighted(_ slug: String) -> Bool {
        !Set(templates.first { $0.slug == slug }?.values("equipment") ?? []).isDisjoint(with: Exercise.weights)
    }

    private func setRow(_ set: SessionPlan.PlannedSet, label: String, name: String, load: String, weighted: Bool,
                        id: @escaping (String) -> String, cell: @escaping (String) -> Cell) -> some View {
        let metrics = WorkoutDetailView.editable(set)
        let fill = onFill ? Color.surface : Color.fill
        return HStack(spacing: 8) {
            Text(label).font(.subheadline.weight(.bold).monospacedDigit()).frame(width: 24)
                .foregroundStyle(set.isWarmup ? .tertiary : .secondary)
            ForEach(metrics, id: \.self) { metric in
                let targetCell = cell(metric)
                let isSelected = selected == targetCell
                let numeric = set.value(metric) ?? 0
                let value = WorkoutDetailView.number(numeric)
                let unit = SetRow.units[metric] ?? metric
                Button { withAnimation(.tap) { selected = isSelected ? nil : targetCell } } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(value)
                            .font(.title3.weight(.bold).monospacedDigit())
                            .contentTransition(reduceMotion ? .identity : .numericText(value: numeric))
                            .animation(reduceMotion ? nil : .tap, value: numeric)
                        Text(unit).font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(isSelected ? Color.primary.opacity(0.12) : fill, in: .rect(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(isSelected ? Color.primary : .clear, lineWidth: 2))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .modifier(OptionalZoomSource(id: Self.cellZoomID(targetCell), namespace: zoomNamespace))
                .accessibilityIdentifier(id(metric))
                .accessibilityLabel("\(value) \(unit)")
                .accessibilityHint("\(name), \(set.isWarmup ? "warm-up" : "set \(label)")")
            }
            if metrics.count == 1 {
                // FIT-81: tap to add a load ("bodyweight" until one's set; back to 0 is bodyweight again).
                let targetCell = cell(load)
                let isSelected = selected == targetCell
                let text = isSelected ? "0 \(SetRow.units[load] ?? "lb")" : weighted ? "add weight" : "bodyweight"
                Button { withAnimation(.tap) { selected = isSelected ? nil : targetCell } } label: {
                    Text(text).font(.subheadline).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(isSelected ? Color.primary.opacity(0.12) : .clear, in: .rect(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(isSelected ? Color.primary : .clear, lineWidth: 2))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .modifier(OptionalZoomSource(id: Self.cellZoomID(targetCell), namespace: zoomNamespace))
                .accessibilityIdentifier(id(load))
                .accessibilityLabel(text)
                .accessibilityHint("Adds a weight")
            }
        }
        .opacity(set.isWarmup ? 0.6 : 1)
    }

    /// Rest, then the block's edits: Swap, + Set and the rest in a menu.
    private func footer(_ block: SessionPlan.Block) -> some View {
        let restAfter = block.movements.last?.working.first.map { set in
            WorkoutDraft.rest(metric: ["duration_s", "distance_m"].first { set.value($0) != nil } ?? "reps", value: set.value("reps"))
        }
        let rest = restAfter.map { Text("Rest \(Duration.seconds($0).formatted(.time(pattern: .minuteSecond)))\(block.isGroup ? " / round" : "")")
            .font(.subheadline).foregroundStyle(.secondary).fixedSize() }
        // One line where it fits (Program's full-width card); on Today's narrower open lift, rest above the actions.
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                rest
                Spacer(minLength: 0)
                actions(block)
            }
            VStack(alignment: .leading, spacing: 10) {
                rest
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    actions(block)
                }
            }
        }
        .foregroundStyle(.primary)
    }

    /// ⋯, Swap and + Set.
    private func actions(_ block: SessionPlan.Block) -> some View {
        let fill = onFill ? Color.surface : Color.fill
        return HStack(spacing: 8) {
            Menu {
                if index + 1 < session.blocks.count {
                    Button("Superset with \(SessionPlan.letter(index + 1))", systemImage: "link") { withMotion(.settle) { selected = nil; session.group(index) } }
                }
                if block.isGroup {
                    Button("Ungroup", systemImage: "square.split.1x2") { withMotion(.settle) { selected = nil; session.ungroup(index) } }
                }
                if index > 0 {
                    Button("Move up", systemImage: "arrow.up") {
                        onMoved?(index, index - 1)
                        withMotion(.settle) { selected = nil; session.move(block: index, by: -1) }
                    }
                }
                if index + 1 < session.blocks.count {
                    Button("Move down", systemImage: "arrow.down") {
                        onMoved?(index, index + 1)
                        withMotion(.settle) { selected = nil; session.move(block: index, by: 1) }
                    }
                }
                if block.rounds > 1 {
                    Button(block.isGroup ? "Remove last round" : "Remove last set", systemImage: "minus") {
                        withMotion(.settle) { selected = nil; session.removeSet(block: index) }
                    }
                }
                // FIT-75: how to do it, for exercises the model picked that you may not know.
                // TKL-793: an exercise with a demo tile opens it from the tile, so it isn't here too.
                ForEach(block.movements, id: \.id) { movement in
                    if Self.menuHowTo(movement.exercise, steps: templates.first { $0.slug == movement.exercise }?.values("instructions") ?? []) {
                        Button(block.isGroup ? "How to Do \(names[movement.exercise] ?? movement.exercise)" : "How to Do It",
                               systemImage: "questionmark.circle") { onHowTo(movement.exercise) }
                    }
                }
                Divider()
                ForEach(Array(block.movements.enumerated()), id: \.element.id) { m, movement in
                    Button("Remove \(names[movement.exercise] ?? movement.exercise)", systemImage: "trash", role: .destructive) {
                        withMotion(.settle) { selected = nil; session.remove(block: index, movement: m) }
                    }
                }
            } label: {
                Image(systemName: "ellipsis").frame(width: 44, height: 36)
                    .background(fill, in: .capsule)
            }
            .accessibilityIdentifier("session.more")
            .accessibilityLabel("More")
            // FIT-81: a short list for the movement, and search, not the whole catalog.
            if block.isGroup {
                Menu {
                    ForEach(Array(block.movements.enumerated()), id: \.element.id) { m, movement in
                        Button("Swap \(names[movement.exercise] ?? movement.exercise)") { onSwap(index, m, movement.exercise) }
                    }
                } label: { capsule("Swap", fill) }
                .modifier(OptionalZoomSource(id: "swap-\(index)", namespace: zoomNamespace))
                .accessibilityIdentifier("session.swap")
            } else if let movement = block.movements.first {
                Button { onSwap(index, 0, movement.exercise) } label: { capsule("Swap", fill) }
                    .buttonStyle(.plain)
                    .modifier(OptionalZoomSource(id: "swap-\(index)", namespace: zoomNamespace))
                    .accessibilityIdentifier("session.swap")
            }
            Button {
                addSetTick += 1
                withMotion(.settle) { session.addSet(block: index) }
            } label: { capsule(block.isGroup ? "+ Round" : "+ Set", fill) }
            .buttonStyle(.plain)
            .accessibilityIdentifier("session.addSet")
        }
        .fixedSize()
    }

    private func capsule(_ title: String, _ fill: Color) -> some View {
        Text(title).font(.subheadline.weight(.semibold)).padding(.horizontal, 14).frame(height: 36)
            .background(fill, in: .capsule)
    }
}

/// TKL-753 + TKL-935 (D2): the thumb stepper for the number `selected` names: ± by its step with directional digit
/// roll and subtle scale bump, Done, and Apply to remaining sets.
struct SetStepper: View {
    @Binding var session: SessionPlan
    @Binding var selected: BlockEditor.Cell?
    let names: [String: String]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var countsDown = false
    @State private var bump = 0
    @State private var applyTap = 0

    var body: some View {
        if let cell = selected, session.blocks.indices.contains(cell.block),
           session.blocks[cell.block].movements.indices.contains(cell.movement),
           session.blocks[cell.block].movements[cell.movement].sets.indices.contains(cell.set) {
            let movement = session.blocks[cell.block].movements[cell.movement]
            let set = movement.sets[cell.set]
            let number = movement.sets[..<cell.set].filter { !$0.isWarmup }.count + 1
            let current = set.value(cell.metric) ?? 0
            let reduced = reduceMotion
            VStack(spacing: 12) {
                HStack {
                    Text("\(names[movement.exercise] ?? movement.exercise) · \(set.isWarmup ? "warm-up" : "set \(number)") · \(WorkoutDetailView.label(cell.metric).lowercased())")
                        .font(.subheadline.weight(.semibold)).lineLimit(1)
                    Spacer()
                    Button("Done") { withAnimation(.tap) { selected = nil } }.fontWeight(.semibold)
                        .accessibilityIdentifier("stepper.done")
                }
                HStack(spacing: 16) {
                    stepButton("minus", cell, -WorkoutDetailView.step(cell.metric)).accessibilityIdentifier("stepper.minus")
                    VStack(spacing: 0) {
                        Text(WorkoutDetailView.number(current))
                            .font(.display(48, weight: .bold).monospacedDigit())
                            .contentTransition(reduced ? .identity : .numericText(countsDown: countsDown))
                            .keyframeAnimator(initialValue: 1.0, trigger: bump) { content, scale in
                                content.scaleEffect(reduced ? 1.0 : scale)
                            } keyframes: { _ in
                                KeyframeTrack {
                                    SpringKeyframe(1.04, duration: 0.1)
                                    SpringKeyframe(1.0, duration: 0.18)
                                }
                            }
                        Text(SetRow.units[cell.metric] ?? "").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    stepButton("plus", cell, WorkoutDetailView.step(cell.metric)).accessibilityIdentifier("stepper.plus")
                }
                Button {
                    applyTap += 1
                    withMotion(.settle) {
                        session.set(cell.metric, to: current, block: cell.block, movement: cell.movement,
                                    set: cell.set, remaining: true)
                        selected = nil
                    }
                } label: {
                    Text("Apply to remaining sets").font(.headline).frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.roundedRectangle(radius: 12))
                .accessibilityIdentifier("stepper.apply")
            }
            .padding(16)
            .sensoryFeedback(.tap, trigger: applyTap)
        }
    }

    private func stepButton(_ symbol: String, _ cell: BlockEditor.Cell, _ delta: Double) -> some View {
        Button {
            let current = session.blocks[cell.block].movements[cell.movement].sets[cell.set].value(cell.metric) ?? 0
            countsDown = delta < 0
            bump += 1
            withAnimation(reduceMotion ? nil : .tap) {
                session.set(cell.metric, to: max(0, current + delta), block: cell.block, movement: cell.movement,
                            set: cell.set, remaining: false)
            }
        } label: {
            Image(systemName: symbol).font(.title2.weight(.bold)).frame(width: 64, height: 64)
                .background(Color.fill, in: .circle)
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(delta < 0 ? "Less" : "More")
        .sensoryFeedback(.tick, trigger: bump)
    }
}

private struct OptionalZoomSource: ViewModifier {
    let id: String
    let namespace: Namespace.ID?

    func body(content: Content) -> some View {
        if let namespace {
            content.matchedTransitionSource(id: id, in: namespace)
        } else {
            content
        }
    }
}

/// TKL-766: swipe a row left to show Delete; a long swipe deletes it outright. Rows that can't go don't move.
private struct SwipeToDelete: ViewModifier {
    let enabled: Bool
    let label: String
    let delete: () -> Void
    @State private var offset: CGFloat = 0
    @State private var width: CGFloat = 0
    private let reveal: CGFloat = 76

    func body(content: Content) -> some View {
        content
            .offset(x: offset)
            .background(alignment: .trailing) {
                if offset < 0 {
                    Button(role: .destructive) { finish() } label: {
                        Image(systemName: "trash").font(.body.weight(.semibold)).foregroundStyle(.white)
                            .frame(width: max(-offset - 8, 0), height: 44)
                            .background(Color.red, in: .rect(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(label)
                    .accessibilityHidden(true)
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .simultaneousGesture(drag, including: enabled ? .all : .subviews)
            .accessibilityAction(named: label) { if enabled { delete() } }
            .contextMenu {
                if enabled { Button(label, systemImage: "trash", role: .destructive, action: delete) }
            }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 16)
            .onChanged { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                let start: CGFloat = offset <= -reveal ? -reveal : 0
                offset = min(0, start + value.translation.width)
            }
            .onEnded { value in
                if width > 0, -offset > width * 0.6 { finish(); return }
                withAnimation(.settle) { offset = -offset > reveal / 2 || value.predictedEndTranslation.width < -reveal ? -reveal : 0 }
            }
    }

    private func finish() {
        withAnimation(.settle) { offset = 0 }
        delete()
    }
}

extension View {
    func swipeToDelete(enabled: Bool, label: String, delete: @escaping () -> Void) -> some View {
        modifier(SwipeToDelete(enabled: enabled, label: label, delete: delete))
    }
}
