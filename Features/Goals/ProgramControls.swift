import SwiftUI

/// Controls shared by onboarding and the program screen (FIT-38, FIT-39), from the prototype.

/// A row that names something and shows its value; tapping it opens `editor` underneath. A dashed value was heard
/// or suggested and hasn't been touched.
struct ValueRow<Editor: View>: View {
    let name: String
    var detail: String?
    let value: String
    var note: String?
    var dashed = false
    var muted = false
    @Binding var open: Bool
    @ViewBuilder var editor: () -> Editor

    var body: some View {
        VStack(spacing: 0) {
            Button { withAnimation(.tap) { open.toggle() } } label: {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name).font(.body)
                        if let detail { Text(detail).font(.footnote).foregroundStyle(.secondary) }
                    }
                    Spacer(minLength: 12)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(value)
                            .font(.system(.body, design: .rounded, weight: .semibold))
                            .underline(dashed, pattern: .dash, color: .secondary)
                            .multilineTextAlignment(.trailing)
                            .foregroundStyle(muted ? .secondary : .primary)
                            .contentTransition(.numericText())
                        if let note, !note.isEmpty { Text(note).font(.footnote).foregroundStyle(.secondary) }
                    }
                }
                .padding(.vertical, 12)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(value)
            .accessibilityHint(open ? "" : "Change it")
            if open {
                editor()
                    .padding(.bottom, 14)
                    .motionTransition(.opacity.combined(with: .move(edge: .top)))
            }
            Divider()
        }
    }
}

/// − value +, for one number. With `value` and `set`, the number can be tapped and typed instead.
struct Nudge: View {
    let label: String
    var lessLabel = "Less"
    var moreLabel = "More"
    let less: () -> Void
    let more: () -> Void
    var value: Double? = nil
    var set: ((Double) -> Void)? = nil

    @State private var typing = false
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack {
            button("minus", lessLabel, less)
            Group {
                if typing {
                    TextField(label, text: $text)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.center)
                        .focused($focused)
                        .onAppear { focused = true }
                        .onChange(of: focused) { _, now in if !now { commit() } }
                        .toolbar {
                            ToolbarItemGroup(placement: .keyboard) {
                                Spacer()
                                Button("Done") { focused = false }.bold()
                            }
                        }
                } else {
                    Text(label)
                        .contentTransition(.numericText(value: value ?? 0))
                        .onTapGesture {
                            guard value != nil, set != nil else { return }
                            // Empty, the value as its placeholder: what's typed replaces it, and nothing typed keeps it.
                            text = ""
                            typing = true
                        }
                        .accessibilityHint(set == nil ? "" : "Double-tap to type a number")
                }
            }
            .font(.system(.title3, design: .rounded, weight: .semibold))
            .monospacedDigit()
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(.rect)
            button("plus", moreLabel, more)
        }
        .padding(4)
        .background(Color.fill, in: .capsule)
    }

    private func commit() {
        if let number = Double(text.replacingOccurrences(of: ",", with: ".")), number >= 0 {
            withAnimation(.tap) { set?(number) }
        }
        typing = false
    }

    private func button(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button { withAnimation(.tap) { action() } } label: {
            Image(systemName: symbol).font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .background(Color.surface, in: .circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .buttonRepeatBehavior(.enabled)
    }
}

/// A pill that's on or off.
struct Chip: View {
    let title: String
    let on: Bool
    var dashed = false
    var disabled = false
    let toggle: () -> Void

    var body: some View {
        Button { withAnimation(.tap) { toggle() } } label: {
            Text(title)
                .font(.subheadline)
                .padding(.horizontal, 15)
                .frame(minHeight: 40)
                .foregroundStyle(on ? Color(.systemBackground) : .primary)
                .background(on ? AnyShapeStyle(Color.primary) : AnyShapeStyle(.clear), in: .capsule)
                .overlay { if !on { Capsule().strokeBorder(Color(.separator)) } }
                .overlay {
                    if dashed { Capsule().inset(by: -3).strokeBorder(.secondary, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])) }
                }
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.35 : 1)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Small caps over a group.
struct Eyebrow: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased()).font(.footnote.weight(.semibold)).tracking(0.4).foregroundStyle(.secondary)
    }
}

/// Lays out chips in rows, wrapping.
struct Flow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(proposal.width ?? .infinity, subviews)
        let height = rows.map { $0.map { subviews[$0].sizeThatFits(.unspecified).height }.max() ?? 0 }.reduce(0, +)
            + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(bounds.width, subviews) {
            var x = bounds.minX
            let height = row.map { subviews[$0].sizeThatFits(.unspecified).height }.max() ?? 0
            for index in row {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += height + spacing
        }
    }

    private func rows(_ width: CGFloat, _ subviews: Subviews) -> [[Int]] {
        var rows: [[Int]] = [[]]
        var x: CGFloat = 0
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if x + size.width > width, !rows[rows.count - 1].isEmpty {
                rows.append([])
                x = 0
            }
            rows[rows.count - 1].append(index)
            x += size.width + spacing
        }
        return rows
    }
}

/// The program's weeks as bars: taller as the work climbs, deloads short and quiet, the test week tallest.
/// On the program screen the week shown is solid and this week has a dot over it.
struct PhaseBars: View {
    let weeks: [ProgramWeek]
    var current: Int?
    var selected: Int?
    var tap: ((Int) -> Void)?
    /// Base, Build and Peak under the bars; a ready-made program has none (FIT-230).
    var phases = true
    /// TKL-935: how the bars arrive; nil shows them grown.
    var growth: PhaseBarGrowth? = PhaseBarGrowth()
    /// TKL-935 (P2): fractional week index while swiping the week deck, so the selected bar interpolates live.
    var scrubProgress: CGFloat? = nil
    /// TKL-935 (P3): pulses the target bar when WholeProgramSheet dismisses into it.
    var pulsedWeek: Int? = nil
    var pulseTrigger: Int = 0
    /// TKL-935 (P3): optional namespace so each bar can act as a matchedTransitionSource for WholeProgramSheet.
    var zoomNamespace: Namespace.ID? = nil
    /// TKL-935 (P6): week whose travel glyph just arrived on an arc (hidden while flying, bounces on land).
    var flyingTravelWeek: Int? = nil
    var travelBounceTrigger: Int = 0
    @State private var grown = false
    @State private var dragging = false
    @State private var barWidth: CGFloat = 0
    @State private var scrubTick = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: 3) {
                let reduced = reduceMotion
                ForEach(weeks.indices, id: \.self) { index in
                    let week = weeks[index]
                    let lift = PhaseBarMotion.liftOffset(
                        index: index,
                        selected: selected,
                        scrubProgress: scrubProgress,
                        dragging: dragging,
                        reduceMotion: reduced
                    )
                    let isPulsed = pulsedWeek == index
                    VStack(spacing: 2) {
                        ZStack {
                            if index == current {
                                Circle().fill(.secondary).frame(width: 4, height: 4)
                                    .scaleEffect(isGrown ? 1 : 0.2).opacity(isGrown ? 1 : 0)
                                    .animation(animation { $0.dot(count: weeks.count) }, value: grown)
                            } else {
                                let showTravel = week.travel && flyingTravelWeek != index
                                Text(showTravel ? "✈︎" : " ")
                                    .font(.system(size: 9)) // ui-score: allow dynamic-type: glyph sized to its fixed frame
                                    .foregroundStyle(Plate.current.mark)
                                    .keyframeAnimator(initialValue: 1.0, trigger: travelBounceTrigger) { content, scale in
                                        content.scaleEffect(showTravel && !reduced ? scale : 1)
                                    } keyframes: { _ in
                                        KeyframeTrack {
                                            SpringKeyframe(1.6, duration: 0.14)
                                            SpringKeyframe(1.0, duration: 0.26)
                                        }
                                    }
                                    .bankTarget("travel-\(index)")
                            }
                        }
                        .frame(height: 11)
                        RoundedRectangle(cornerRadius: 3) // ui-score: allow radius-scale: a bar in a small bar chart
                            .fill(color(index))
                            .frame(height: Self.height(week))
                            // Grows up from the baseline, each a beat after the one on its left.
                            .scaleEffect(x: 1, y: isGrown ? 1 : 0.02, anchor: .bottom)
                            .animation(animation { $0.bar(index, deload: week.kind == .deload) }, value: grown)
                            .keyframeAnimator(initialValue: 1.0, trigger: isPulsed ? pulseTrigger : 0) { content, scale in
                                content.scaleEffect(x: isPulsed && !reduced ? scale : 1, y: 1, anchor: .bottom)
                            } keyframes: { _ in
                                KeyframeTrack {
                                    SpringKeyframe(1.45, duration: 0.14)
                                    SpringKeyframe(1.0, duration: 0.28)
                                }
                            }
                            .offset(y: lift)
                            .animation(reduceMotion ? nil : .tap, value: lift)
                            .modifier(BarZoomSource(id: "weekBar-\(index)", namespace: zoomNamespace))
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(.rect)
                    .accessibilityElement()
                    .accessibilityLabel("Week \(index + 1)" + (week.kind == .deload ? ", deload" : week.kind == .test ? ", test" : "")
                        + (week.travel ? ", travel" : "") + (index == current ? ", this week" : ""))
                    .accessibilityAddTraits(tap == nil ? [] : .isButton)
                    .accessibilityAddTraits(index == selected ? .isSelected : [])
                }
            }
            .frame(height: 46, alignment: .bottom)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barWidth = $0 }
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard let tap, !weeks.isEmpty else { return }
                        dragging = true
                        let index = PhaseBarMotion.barIndex(at: value.location.x, width: barWidth, count: weeks.count)
                        if index != selected {
                            scrubTick += 1
                            tap(index)
                        }
                    }
                    .onEnded { value in
                        defer { dragging = false }
                        guard let tap, !weeks.isEmpty else { return }
                        let index = PhaseBarMotion.barIndex(at: value.location.x, width: barWidth, count: weeks.count)
                        if index != selected {
                            scrubTick += 1
                            tap(index)
                        }
                    },
                including: tap == nil ? .none : .all
            )
            .sensoryFeedback(.tick, trigger: scrubTick)
            .onAppear { grown = true }
            // Sized by its text, so a larger text size pushes what's below down instead of running under it.
            if phases { phaseLabels }
        }
    }

    private var phaseLabels: some View {
        PhaseLabels(count: weeks.count, starts: groups.map(\.start)) {
            ForEach(groups, id: \.start) { group in
                Text(group.phase.rawValue.capitalized)
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .accessibilityHidden(true)
    }

    private struct Group { var phase: ProgramPhase; var start: Int; var count: Int }

    private var groups: [Group] {
        var groups: [Group] = []
        for (index, week) in weeks.enumerated() {
            if groups.last?.phase == week.phase { groups[groups.count - 1].count += 1 } else { groups.append(Group(phase: week.phase, start: index, count: 1)) }
        }
        return groups
    }

    /// Without a growth, or with Reduce Motion on, the bars are simply there.
    private var isGrown: Bool { grown || growth == nil || reduceMotion }

    private func animation(_ make: (PhaseBarGrowth) -> Animation) -> Animation? {
        guard let growth, !reduceMotion else { return nil }
        return make(growth)
    }

    static func height(_ week: ProgramWeek) -> CGFloat {
        switch week.kind {
        case .deload: 10
        case .test: 30
        default: week.phase == .base ? 14 : week.phase == .build ? 20 : 25
        }
    }

    private func color(_ index: Int) -> Color {
        let week = weeks[index]
        guard selected != nil || scrubProgress != nil else {
            return week.kind == .deload ? Color(.quaternaryLabel) : Color.primary.opacity(week.phase == .base ? 0.45 : week.phase == .build ? 0.7 : 1)
        }
        let weight = PhaseBarMotion.highlightWeight(index: index, selected: selected, scrubProgress: scrubProgress)
        if weight > 0.5 { return Plate.current.accent }
        return week.kind == .deload ? Color(.quaternaryLabel) : Color(.tertiaryLabel)
    }
}

private struct BarZoomSource: ViewModifier {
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

/// TKL-935: how a program's bars arrive: up from the baseline, left to right a beat apart, deloads settling softer,
/// this week's dot landing after the last bar. Kept apart from PhaseBars so other bar charts can arrive the same way.
struct PhaseBarGrowth {
    /// Seconds between one bar and the next.
    var stagger: TimeInterval = 0.025
    /// Seconds before the first bar starts.
    var lead: TimeInterval = 0

    func delay(_ index: Int) -> TimeInterval { lead + Double(index) * stagger }

    func response(deload: Bool) -> Double { deload ? 0.55 : 0.4 }

    func bar(_ index: Int, deload: Bool) -> Animation {
        .spring(response: response(deload: deload), dampingFraction: deload ? 0.95 : 0.78).delay(delay(index))
    }

    func dotDelay(count: Int) -> TimeInterval { delay(max(0, count - 1)) + 0.18 }

    func dot(count: Int) -> Animation { .spring(duration: 0.3, bounce: 0.4).delay(dotDelay(count: count)) }
}

/// Each phase's name under the bar its phase starts at.
private struct PhaseLabels: Layout {
    let count: Int
    let starts: [Int]

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 0, height: subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, subview) in subviews.enumerated() where starts.indices.contains(index) {
            let x = bounds.minX + bounds.width * CGFloat(starts[index]) / CGFloat(max(1, count))
            subview.place(at: CGPoint(x: x, y: bounds.minY), proposal: .unspecified)
        }
    }
}

/// Seven day circles, Sunday first; at least one stays on.
struct DayCircles: View {
    @Binding var days: [Int]
    var dashed = false
    var minimum = 0

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Week.order, id: \.self) { day in
                let on = days.contains(day)
                Button {
                    withAnimation(.settle) {
                        if on { if days.count > minimum { days.removeAll { $0 == day } } } else { days = Week.ordered(days + [day]) }
                    }
                } label: {
                    ZStack {
                        Circle().fill(on ? AnyShapeStyle(Color.primary) : AnyShapeStyle(.clear))
                        if !on { Circle().strokeBorder(Color(.separator)) }
                        if on && dashed {
                            Circle().inset(by: -3).strokeBorder(.secondary, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        }
                        Text(ProfileEditor.weekdays[day].prefix(1))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(on ? Color(.systemBackground) : .primary)
                    }
                    .aspectRatio(1, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(ProfileEditor.weekdays[day])
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// FIT-70: equipment as chips: the common ones and whatever you have, then the rest behind More.
struct EquipmentChips: View {
    let have: Set<String>
    let toggle: (String) -> Void
    @State private var all = false

    var body: some View {
        let shown = Profile.allEquipment.filter { all || Profile.commonEquipment.contains($0) || have.contains($0) }
        Flow {
            ForEach(shown, id: \.self) { item in
                Chip(title: OnboardingAnswers.equipmentNames[item] ?? item, on: have.contains(item)) { toggle(item) }
            }
            if shown.count < Profile.allEquipment.count {
                Chip(title: "More…", on: false) { all = true }
            }
        }
    }
}
