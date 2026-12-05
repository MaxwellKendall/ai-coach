import SwiftUI

/// TKL-935 (T1): continuous ink circle geometry for Today's 7-day strip.
enum TodayStripMotion {
    struct InkGeometry: Equatable, Sendable {
        var centerX: CGFloat
        var width: CGFloat
    }

    /// Position and stretched width of the ink circle for a fractional page position in `0...6`.
    /// Stretches gently like ink while crossing between days; snaps cleanly under Reduce Motion.
    nonisolated static func inkGeometry(
        fraction: CGFloat,
        slotWidth: CGFloat,
        circleSize: CGFloat = 36,
        days: Int = 7,
        reduceMotion: Bool
    ) -> InkGeometry {
        let maxIndex = CGFloat(max(0, days - 1))
        let clamped = min(max(fraction, 0), maxIndex)
        if reduceMotion {
            let snapped = clamped.rounded()
            return InkGeometry(centerX: (snapped + 0.5) * slotWidth, width: circleSize)
        }
        let lower = floor(clamped)
        let t = clamped - lower
        let stretch = sin(t * .pi) * 14
        return InkGeometry(centerX: (clamped + 0.5) * slotWidth, width: circleSize + stretch)
    }
}

/// TKL-935 (T10): previews how moving a session onto another day shifts colliding sessions in the week.
enum MovePreview {
    /// Maps each planned weekday index (0...6) to its new weekday index after moving `from` to `to`.
    /// Sessions on `to` (or pushed onto another planned day) cascade forward so nothing doubles up.
    nonisolated static func shiftedSlots(from source: Int, to target: Int, planned: [Int]) -> [Int: Int] {
        let clampedTarget = min(6, max(0, target))
        var result: [Int: Int] = [:]
        var taken: Set<Int> = []
        if planned.contains(source) {
            result[source] = clampedTarget
            taken.insert(clampedTarget)
        }
        for day in planned.sorted() where day != source {
            var slot = day
            while taken.contains(slot) && slot < 6 { slot += 1 }
            while taken.contains(slot) && slot > 0 { slot -= 1 }
            result[day] = slot
            taken.insert(slot)
        }
        return result
    }
}

/// TKL-935 (P2): scrubbing and deck-swipe interpolation for `PhaseBars`.
enum PhaseBarMotion {
    nonisolated static func barIndex(at x: CGFloat, width: CGFloat, count: Int) -> Int {
        guard count > 0, width > 0 else { return 0 }
        let raw = Int(floor((x / width) * CGFloat(count)))
        return min(max(raw, 0), count - 1)
    }

    /// 0...1 highlight weight for a bar given the selected index or an active continuous deck swipe.
    nonisolated static func highlightWeight(index: Int, selected: Int?, scrubProgress: CGFloat?) -> Double {
        if let scrubProgress {
            let distance = abs(CGFloat(index) - scrubProgress)
            return Double(max(0, 1 - distance))
        }
        return index == selected ? 1 : 0
    }

    /// Vertical lift (up to -4 pt) while scrubbing across bars or swiping the week deck.
    nonisolated static func liftOffset(
        index: Int,
        selected: Int?,
        scrubProgress: CGFloat?,
        dragging: Bool,
        reduceMotion: Bool
    ) -> CGFloat {
        guard !reduceMotion else { return 0 }
        if let scrubProgress {
            return -4 * CGFloat(highlightWeight(index: index, selected: selected, scrubProgress: scrubProgress))
        }
        guard dragging, index == selected else { return 0 }
        return -4
    }
}

/// TKL-935 (P8): splits a coach's program offer note into lines for line-by-line arrival.
enum ProgramOfferMotion {
    nonisolated static func noteLines(_ note: String) -> [String] {
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let paragraphs = trimmed
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        var lines: [String] = []
        for paragraph in paragraphs {
            var current = ""
            paragraph.enumerateSubstrings(in: paragraph.startIndex..., options: .bySentences) { sub, _, _, _ in
                guard let piece = sub?.trimmingCharacters(in: .whitespaces), !piece.isEmpty else { return }
                current = piece
                lines.append(current)
            }
            if current.isEmpty { lines.append(paragraph) }
        }
        return lines
    }

    nonisolated static func lineDelay(index: Int, reduceMotion: Bool) -> TimeInterval {
        reduceMotion ? 0 : 0.15 + Double(index) * 0.28
    }
}

/// TKL-935 (G6): toast lifetime and draining bar progress.
enum ToastDrain {
    nonisolated static func duration(hasUndo: Bool) -> TimeInterval {
        hasUndo ? 6 : 3
    }

    nonisolated static func remaining(elapsed: TimeInterval, duration: TimeInterval) -> Double {
        guard duration > 0 else { return 0 }
        return min(1, max(0, 1 - elapsed / duration))
    }
}

/// TKL-935 (T12): slow ink MeshGradient control points for Rest day cards.
enum RestDayMeshMotion {
    nonisolated static func points(at time: TimeInterval, reduceMotion: Bool) -> [SIMD2<Float>] {
        let t = reduceMotion ? 0.0 : time
        let dx1 = Float(0.08 * sin(t * 0.45))
        let dy1 = Float(0.07 * cos(t * 0.35))
        let dx2 = Float(0.07 * cos(t * 0.4))
        let dy2 = Float(0.08 * sin(t * 0.5))
        return [
            SIMD2(0.0, 0.0), SIMD2(0.5 + dx1 * 0.5, 0.0), SIMD2(1.0, 0.0),
            SIMD2(0.0, 0.5 + dy1 * 0.5), SIMD2(0.5 + dx1, 0.5 + dy2), SIMD2(1.0, 0.5 - dy1 * 0.5),
            SIMD2(0.0, 1.0), SIMD2(0.5 + dx2 * 0.5, 1.0), SIMD2(1.0, 1.0),
        ]
    }
}

/// TKL-935 (T12): a slow drifting ink and Plate MeshGradient behind Rest day. Still under Reduce Motion.
struct RestDayMesh: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var start = Date.now

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let elapsed = context.date.timeIntervalSince(start)
            let subtleInk = Color.ink.opacity(colorScheme == .dark ? 0.14 : 0.07)
            let subtleAccent = Plate.current.accent.opacity(colorScheme == .dark ? 0.16 : 0.08)
            let base = Color.surface
            MeshGradient(
                width: 3,
                height: 3,
                points: RestDayMeshMotion.points(at: elapsed, reduceMotion: reduceMotion),
                colors: [
                    subtleInk, base, subtleAccent,
                    base, subtleAccent, base,
                    subtleInk, base, subtleInk,
                ]
            )
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// TKL-935 (T12): one diagonal light sweep across a card on arrival (WeekReviewCard, ProgramDoneCard).
/// Static under Reduce Motion.
private struct ArrivalSweep: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var swept = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if !reduceMotion {
                    GeometryReader { proxy in
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0),
                                .init(color: Color.white.opacity(0.28), location: 0.5),
                                .init(color: .clear, location: 1),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        .frame(width: proxy.size.width * 0.65)
                        .offset(x: swept ? proxy.size.width * 1.4 : -proxy.size.width * 0.85)
                        .onAppear {
                            guard !swept else { return }
                            withAnimation(.easeInOut(duration: 0.9).delay(0.35)) {
                                swept = true
                            }
                        }
                    }
                    .clipShape(.rect(cornerRadius: cornerRadius))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
    }
}

extension View {
    func arrivalSweep(cornerRadius: CGFloat = 24) -> some View {
        modifier(ArrivalSweep(cornerRadius: cornerRadius))
    }
}

/// TKL-935: cascade stagger delay helper for SessionRecord sets and HowTo steps/history.
enum CascadeMotion {
    nonisolated static func delay(index: Int, step: TimeInterval = 0.04, lead: TimeInterval = 0, reduceMotion: Bool) -> TimeInterval {
        reduceMotion ? 0 : lead + Double(max(0, index)) * step
    }
}

/// TKL-935: estimated-max sparkline math and drawing view for `SessionRecordView`.
enum EstimatedMaxChart {
    /// Normalizes values into `[0.15, 0.85]` where higher values are closer to 1.
    nonisolated static func normalizedY(values: [Double]) -> [Double] {
        guard !values.isEmpty else { return [] }
        guard let low = values.min(), let high = values.max(), high > low else {
            return Array(repeating: 0.5, count: values.count)
        }
        return values.map { 0.15 + 0.7 * (($0 - low) / (high - low)) }
    }
}

struct EstimatedMaxLineShape: Shape {
    let values: [Double]

    func path(in rect: CGRect) -> Path {
        let ys = EstimatedMaxChart.normalizedY(values: values)
        guard !ys.isEmpty else { return Path() }
        var path = Path()
        if ys.count == 1 {
            let y = rect.maxY - rect.height * ys[0]
            path.move(to: CGPoint(x: rect.minX, y: y))
            path.addLine(to: CGPoint(x: rect.maxX, y: y))
            return path
        }
        for (index, yNorm) in ys.enumerated() {
            let x = rect.minX + rect.width * CGFloat(index) / CGFloat(ys.count - 1)
            let y = rect.maxY - rect.height * yNorm
            if index == 0 { path.move(to: CGPoint(x: x, y: y)) }
            else { path.addLine(to: CGPoint(x: x, y: y)) }
        }
        return path
    }
}

struct EstimatedMaxTrendView: View {
    let values: [Double]
    let trigger: AnyHashable
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false

    var body: some View {
        EstimatedMaxLineShape(values: values)
            .trim(from: 0, to: (drawn || reduceMotion) ? 1 : 0)
            .stroke(Plate.current.mark, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            .frame(height: 52)
            .onAppear { animate() }
            .onChange(of: trigger) { animate() }
            .accessibilityHidden(true)
    }

    private func animate() {
        if reduceMotion {
            drawn = true
            return
        }
        drawn = false
        withAnimation(.reveal.speed(0.75).delay(0.08)) {
            drawn = true
        }
    }
}

/// TKL-935 (T8, G3): applies `.navigationTransition(.zoom(...))` when Reduce Motion is off.
private struct ZoomNavigationModifier<ID: Hashable>: ViewModifier {
    let sourceID: ID
    let namespace: Namespace.ID
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if active && !reduceMotion {
            content.navigationTransition(.zoom(sourceID: sourceID, in: namespace))
        } else {
            content
        }
    }
}

extension View {
    func zoomNavigation<ID: Hashable>(sourceID: ID, in namespace: Namespace.ID, active: Bool = true) -> some View {
        modifier(ZoomNavigationModifier(sourceID: sourceID, namespace: namespace, active: active))
    }
}

/// TKL-935 (D1–D5): stable per-block identity for `SessionList` across SwiftData rebuilds so only changed rows
/// animate, moved lifts slide while others part, removed lifts collapse in place, and added lifts grow in.
enum SessionListMotion {
    nonisolated static func stableKeys(for blocks: [SessionPlan.Block]) -> [Int: String] {
        var seen: [String: Int] = [:]
        var result: [Int: String] = [:]
        for (index, block) in blocks.enumerated() where block.rounds > 0 {
            let signature = block.movements.map(\.exercise).joined(separator: "+")
            seen[signature, default: 0] += 1
            result[index] = "\(signature)#\(seen[signature]!)"
        }
        return result
    }
}

/// TKL-935 (D5): draws a superset pairing bracket on arrival; instant under Reduce Motion.
struct AnimatedSupersetBracket: View {
    let reduceMotion: Bool
    @State private var drawn = false

    var body: some View {
        SupersetBracket()
            .trim(from: 0, to: drawn || reduceMotion ? 1 : 0)
            .stroke(Plate.current.mark, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            .onAppear {
                if reduceMotion {
                    drawn = true
                } else {
                    withAnimation(.reveal.speed(1.4)) { drawn = true }
                }
            }
            .accessibilityHidden(true)
    }
}
