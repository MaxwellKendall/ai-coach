import UIKit
import SwiftUI

/// TKL-1175 (first launch v3, approved prototype TKL-1173: https://tkl-prototypes.vercel.app/tkl-1173-first-launch-v3-8dd72f9b/):
/// the three promises, shown rather than told. Each card plays once when it's shown, in at most 1.6 s, and a tap skips
/// it to the end. With Reduce Motion (or VoiceOver) a card is at its end state at once.
struct StartPromises: View {
    let next: () -> Void
    @State private var page = 0
    @Environment(\.accessibilityReduceMotion) private var systemReduce

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                slide(0, "Your number, by a date.", "One lift, one weight, one day.") { NumberPromise(shown: page == 0) }
                slide(1, "Today’s workout, already written.", "Every set, every weight. Tap to log.") { WorkoutPromise(shown: page == 1) }
                slide(2, "Your plan adapts to how you actually lift.", "Hit every rep, the weight goes up. Miss, it holds.") {
                    AdaptPromise(shown: page == 2)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            dots.padding(.vertical, 14)
            StartBar(title: page == 2 ? "Build my plan" : "Next", action: advance,
                     secondary: ("Skip to my plan", next), secondaryHidden: page == 2)
        }
        .sensoryFeedback(.selection, trigger: page)
    }

    private func slide(_ index: Int, _ title: String, _ detail: String, @ViewBuilder demo: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            demo().frame(maxWidth: .infinity, minHeight: 300).padding(.bottom, 20)
            Text(title).font(.display(30, weight: .heavy)).tracking(-0.6).fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(detail).font(.body).foregroundStyle(Color.inkMuted).padding(.top, 8)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22)
        .padding(.top, 8)
        .tag(index)
    }

    private var dots: some View {
        HStack(spacing: 6) {
            ForEach(0..<3, id: \.self) { index in
                Capsule().fill(index == page ? Plate.current.accent : Color.fillStrong)
                    .frame(width: index == page ? 20 : 7, height: 7)
            }
        }
        .animation(StartMotion.reduce(systemReduce) ? nil : .settle, value: page)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Promise \(page + 1) of 3")
    }

    private func advance() {
        guard page < 2 else { return next() }
        if StartMotion.reduce(systemReduce) { page += 1 } else { withAnimation(.settle) { page += 1 } }
    }
}

/// Reduce Motion for the first launch. `-startReduceMotion YES` stands in for the setting in a UI test, which can't turn
/// it on; VoiceOver holds the cards still too, so what's read is what's shown.
enum StartMotion {
    static func reduce(_ system: Bool) -> Bool {
        #if DEBUG
        if DebugRole.uiTesting, UserDefaults.standard.object(forKey: "startReduceMotion") != nil {
            return UserDefaults.standard.bool(forKey: "startReduceMotion")
        }
        #endif
        return system || UIAccessibility.isVoiceOverRunning
    }
}

/// A card that steps through `delays.count` steps once it's shown: step i comes `delays[i]` after the one before,
/// animated with `animation(i)`. A tap goes to the end. Its accessibility value is "playing" until the end, then "end",
/// or "end, still" when it got there without animating (Reduce Motion), which the UI test reads.
struct Played<Content: View>: View {
    let id: String
    let shown: Bool
    let delays: [Duration]
    var animation: (Int) -> Animation = { _ in .smooth(duration: 0.3) }
    let label: String
    @ViewBuilder var content: (Int) -> Content
    @State private var step = 0
    @State private var still = false
    @Environment(\.accessibilityReduceMotion) private var systemReduce

    var body: some View {
        content(step)
            .contentShape(.rect)
            .onTapGesture { finish(still: false) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue(step == delays.count ? (still ? "end, still" : "end") : "playing")
            .accessibilityIdentifier(id)
            .task(id: shown) { await play() }
    }

    private func play() async {
        guard step < delays.count else { return }
        // Shown once: one that's left part way is at its end when it's back.
        guard shown, step == 0 else { if step > 0 { finish(still: true) }; return }
        if StartMotion.reduce(systemReduce) { return finish(still: true) }
        for (index, delay) in delays.enumerated() {
            do { try await Task.sleep(for: delay) } catch { return }
            guard step == index else { return }
            withAnimation(animation(index)) { step = index + 1 }
        }
    }

    private func finish(still: Bool) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            step = delays.count
            self.still = still
        }
    }
}

/// The small caps line over a card or a question, in the plate colour.
struct StartEyebrow: View {
    let text: String
    var color: Color = Plate.current.mark

    init(_ text: String, color: Color = Plate.current.mark) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text.uppercased()).font(.caption.weight(.bold)).tracking(1).foregroundStyle(color)
    }
}

// MARK: - The three promises

/// 1. "Your number, by a date.": 185 counts to 225 lb while the line rises to the date, 12 weeks out.
private struct NumberPromise: View {
    let shown: Bool
    private let date = Calendar.current.date(byAdding: .day, value: 84, to: .now) ?? .now

    var body: some View {
        let dateText = date.formatted(.dateTime.month(.abbreviated).day())
        Played(id: "promise.card.0", shown: shown, delays: [.milliseconds(150), .milliseconds(1150)],
               animation: { $0 == 0 ? .timingCurve(0.3, 0.7, 0.3, 1, duration: 1.2) : .easeOut(duration: 0.3) },
               label: "Back Squat, from 185 to 225 lb by \(dateText)") { step in
            VStack(alignment: .leading, spacing: 0) {
                StartEyebrow("Back Squat")
                CountingNumber(value: step >= 1 ? 225 : 185) { "185 → \(Int(TrainingGenerator.roundTo5($0))) lb" }
                    .font(.display(44, weight: .heavy)).tracking(-1.2)
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text("by \(Text(dateText).bold())").font(.body).foregroundStyle(Color.inkMuted).padding(.top, 2)
                ZStack {
                    RisePath().trim(from: 0, to: step >= 1 ? 1 : 0)
                        .stroke(Plate.current.accent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    GeometryReader { proxy in
                        Circle().fill(Plate.current.accent).frame(width: 14, height: 14)
                            .position(x: proxy.size.width * 295 / 300, y: proxy.size.height * 8 / 110)
                            .opacity(step >= 2 ? 1 : 0)
                    }
                }
                .frame(height: 110)
                .padding(.top, 8)
            }
            .card(padding: 18)
        }
    }
}

/// The prototype's rising curve, in its 300 × 110 box.
private struct RisePath: Shape {
    func path(in rect: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + rect.width * x / 300, y: rect.minY + rect.height * y / 110) }
        var path = Path()
        path.move(to: p(5, 100))
        path.addCurve(to: p(200, 45), control1: p(80, 92), control2: p(140, 70))
        path.addCurve(to: p(295, 8), control1: p(260, 20), control2: p(280, 12))
        return path
    }
}

/// 2. "Today's workout, already written.": a session's sets tick off one by one.
private struct WorkoutPromise: View {
    let shown: Bool
    private static let sets: [(lift: String, reps: Int, weight: Int)] = [("Squat", 5, 195), ("Squat", 5, 195), ("Squat", 5, 195), ("RDL", 8, 135)]

    var body: some View {
        Played(id: "promise.card.1", shown: shown, delays: [.milliseconds(300)] + Array(repeating: .milliseconds(350), count: 3),
               animation: { _ in .snappy(duration: 0.2) },
               label: "Today, Tuesday, 52 minutes: Squat, heavy. Squat 5 × 195 lb, three sets, and RDL 8 × 135 lb, each ticked off") { step in
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    StartEyebrow("Today · Tuesday")
                    Spacer()
                    StartEyebrow("52 min", color: Color.inkMuted)
                }
                Text("Squat, heavy").font(.title3.weight(.bold)).padding(.top, 6).padding(.bottom, 4)
                ForEach(Array(Self.sets.enumerated()), id: \.offset) { index, set in
                    HStack {
                        Text(set.lift).frame(maxWidth: .infinity, alignment: .leading)
                        Text("\(set.reps) × \(Text("\(set.weight)").bold()) lb").frame(maxWidth: .infinity)
                        tick(on: step > index).frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .monospacedDigit()
                    .padding(.vertical, 10)
                    .overlay(alignment: .bottom) { if index < Self.sets.count - 1 { Rectangle().fill(Color.fill).frame(height: 1) } }
                }
            }
            .card(padding: 18)
        }
    }

    private func tick(on: Bool) -> some View {
        ZStack {
            Circle().strokeBorder(on ? Plate.current.accent : Color.fillStrong, lineWidth: 2)
            if on {
                Circle().fill(Plate.current.accent)
                Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Plate.current.onAccent)
            }
        }
        .frame(width: 26, height: 26)
    }
}

/// 3. "Your plan adapts to how you actually lift.": last week's reps set next week's weights, row by row, by
/// `Progression`'s rules (every rep → up, missed reps → held). Nothing moves within the week; the app doesn't do that.
private struct AdaptPromise: View {
    let shown: Bool
    private static let rows: [(lift: String, last: String, next: String, up: Bool)] = [
        ("Squat", "5×5 at 195, every rep", "200", true),
        ("Bench", "5×5 at 155, missed 2 reps", "155", false),
        ("Deadlift", "3×5 at 225, every rep", "230", true),
    ]

    var body: some View {
        Played(id: "promise.card.2", shown: shown, delays: [.milliseconds(300), .milliseconds(450), .milliseconds(450)],
               label: "Last week to next week. " + Self.rows.map { "\($0.lift): \($0.last), next week \($0.next)\($0.up ? ", up" : ", held")" }.joined(separator: ". ")) { step in
            VStack(alignment: .leading, spacing: 0) {
                row(Text("LIFT"), Text("LAST WEEK"), Text("NEXT WEEK").foregroundStyle(Plate.current.mark))
                    .font(.caption2.weight(.bold)).tracking(0.7).foregroundStyle(Color.inkMuted)
                    .padding(.bottom, 6)
                ForEach(Array(Self.rows.enumerated()), id: \.offset) { index, item in
                    row(Text(item.lift).font(.subheadline.weight(.bold)),
                        Text(item.last).font(.footnote).foregroundStyle(Color.inkMuted),
                        next(item).opacity(step > index ? 1 : 0))
                        .padding(.vertical, 10)
                        .overlay(alignment: .bottom) { if index < Self.rows.count - 1 { Rectangle().fill(Color.fill).frame(height: 1) } }
                }
            }
            .card(padding: 18)
        }
    }

    private func row(_ lift: Text, _ last: Text, _ next: some View) -> some View {
        Columns(fractions: [1, 1.4, 0.9], spacing: 6) {
            lift.frame(maxWidth: .infinity, alignment: .leading)
            last.frame(maxWidth: .infinity, alignment: .leading)
            next.frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private func next(_ item: (lift: String, last: String, next: String, up: Bool)) -> some View {
        HStack(spacing: 4) {
            Text(item.next).font(.subheadline.weight(.heavy)).monospacedDigit()
            if item.up {
                Text("↑").font(.subheadline.weight(.heavy)).foregroundStyle(Color.good)
            } else {
                Text("held").font(.caption.weight(.semibold)).foregroundStyle(Color.inkMuted)
            }
        }
    }
}

/// Columns sharing the width in fixed proportions, as the prototype's `1fr 1.4fr .9fr` grid.
private struct Columns: Layout {
    let fractions: [CGFloat]
    var spacing: CGFloat = 6

    private func widths(_ total: CGFloat) -> [CGFloat] {
        let free = max(0, total - spacing * CGFloat(fractions.count - 1))
        let sum = fractions.reduce(0, +)
        return fractions.map { free * $0 / sum }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 300
        let columns = widths(width)
        let height = zip(subviews, columns).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (subview, width) in zip(subviews, widths(bounds.width)) {
            subview.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(width: width, height: nil))
            x += width + spacing
        }
    }
}
