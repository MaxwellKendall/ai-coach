import SwiftUI

/// FIT-302 + TKL-935 (T10): Move on Today. Picking a day glides today's session to its new day and shifts
/// colliding sessions across the mini-week before Apply. Reduce Motion jumps without gliding.
struct MoveSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let weekDays: [Date]
    let fromIndex: Int
    /// Planned workout labels keyed by weekday index (`0...6`).
    let planned: [Int: String]
    var previewShift: (Int) -> [Int: Int]
    var onApply: (_ targetIndex: Int, _ moved: [Int: Int]) -> Void

    @State private var target: Int?
    @State private var tickCount = 0
    @State private var applyTap = 0

    init(
        weekDays: [Date] = Self.thisWeekDays,
        fromIndex: Int = Calendar.current.component(.weekday, from: .now) - 1,
        planned: [Int: String] = [:],
        previewShift: ((Int) -> [Int: Int])? = nil,
        onApply: @escaping (_ targetIndex: Int, _ moved: [Int: Int]) -> Void
    ) {
        self.weekDays = weekDays
        self.fromIndex = fromIndex
        self.planned = planned
        let keys = Array(planned.keys)
        self.previewShift = previewShift ?? { target in
            MovePreview.shiftedSlots(from: fromIndex, to: target, planned: keys.isEmpty ? [fromIndex] : keys)
        }
        self.onApply = onApply
    }

    private var activeMapping: [Int: Int] {
        guard let target else {
            return Dictionary(uniqueKeysWithValues: planned.keys.map { ($0, $0) })
        }
        return previewShift(target)
    }

    private var selectableIndices: [Int] {
        weekDays.indices.filter { $0 > fromIndex }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Move to another day").font(.display(24, relativeTo: .title))
                Text("The rest of the week shifts so nothing doubles up.")
                    .font(.subheadline).foregroundStyle(Color.inkMuted).padding(.top, 4).padding(.bottom, 16)

                if selectableIndices.isEmpty {
                    Text("This is the week's last day.").foregroundStyle(Color.inkMuted)
                } else {
                    miniWeek
                        .padding(.bottom, 20)

                    Button {
                        guard let target else { return }
                        applyTap += 1
                        let moved = activeMapping
                        dismiss()
                        onApply(target, moved)
                    } label: {
                        Text(target.map { "Move to \(weekDays[$0].formatted(.dateTime.weekday(.wide)))" } ?? "Pick a day")
                    }
                    .buttonStyle(.primary)
                    .disabled(target == nil)
                    .accessibilityIdentifier("move.apply")
                }
            }
            .padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 16)
        }
        .sensoryFeedback(.tick, trigger: tickCount)
        .sensoryFeedback(.tap, trigger: applyTap)
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    /// Seven day slots with session chips that glide to their shifted slots before Apply.
    private var miniWeek: some View {
        let mapping = activeMapping
        let orderedPlanned = planned.keys.sorted()
        return GeometryReader { proxy in
            let spacing: CGFloat = 4
            let slotWidth = (proxy.size.width - spacing * 6) / 7
            ZStack(alignment: .topLeading) {
                HStack(spacing: spacing) {
                    ForEach(weekDays.indices, id: \.self) { index in
                        let isSelectable = index > fromIndex
                        let isTarget = target == index
                        Button {
                            guard isSelectable else { return }
                            tickCount += 1
                            withMotion(.settle) { target = index }
                        } label: {
                            VStack(spacing: 4) {
                                Text(weekDays[index].formatted(.dateTime.weekday(.narrow)))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.inkMuted)
                                Text(weekDays[index].formatted(.dateTime.day()))
                                    .font(.subheadline.weight(isTarget || index == fromIndex ? .semibold : .regular))
                                    .monospacedDigit()
                                    .foregroundStyle(isSelectable || index == fromIndex ? Color.ink : Color.inkFaint)
                                Spacer(minLength: 0)
                            }
                            .padding(.top, 8)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color.fill, in: .rect(cornerRadius: 12))
                            .overlay {
                                if isTarget {
                                    RoundedRectangle(cornerRadius: 12)
                                        .strokeBorder(Plate.current.accent, lineWidth: 2)
                                }
                            }
                            .opacity(isSelectable || index == fromIndex ? 1 : 0.45)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .disabled(!isSelectable)
                        .accessibilityLabel(weekDays[index].formatted(.dateTime.weekday(.wide)))
                        .accessibilityAddTraits(isTarget ? .isSelected : [])
                        .accessibilityIdentifier("move.day.\(index)")
                    }
                }

                // Gliding session chips positioned over the day columns.
                ForEach(orderedPlanned, id: \.self) { originalIndex in
                    let destination = mapping[originalIndex] ?? originalIndex
                    let xOffset = CGFloat(destination) * (slotWidth + spacing) + 3
                    let chipWidth = max(12, slotWidth - 6)
                    let isMovingSource = originalIndex == fromIndex
                    Text(planned[originalIndex] ?? "Lift")
                        .font(.caption2.weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .foregroundStyle(isMovingSource ? Plate.current.onAccent : Color.canvas)
                        .frame(width: chipWidth, height: 26)
                        .background(isMovingSource ? Plate.current.accent : Color.ink, in: .rect(cornerRadius: 8))
                        .offset(x: xOffset, y: 46)
                        .animation(
                            reduceMotion ? nil : .settle.delay(isMovingSource ? 0 : 0.08),
                            value: destination
                        )
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
        .frame(height: 78)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private static var thisWeekDays: [Date] {
        let start = Week.start(of: .now)
        return (0..<7).map { Calendar.current.date(byAdding: .day, value: $0, to: start)! }
    }
}
