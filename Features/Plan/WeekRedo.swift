import Foundation
import SwiftUI

/// TKL-846: Lifter Pro's AI planning a week on request, on this week's and next week's cards, with or without a
/// program. The first design and `Planner.redesignsPerWeek` redos a week, counted by `Plan.designs`; a free lifter is
/// offered Lifter Pro; a coach's week offers nothing.
enum WeekRedo: Equatable {
    /// A coach's week, or a card that doesn't offer AI planning.
    case hidden
    /// A free lifter: the row, with a Lifter Pro pill. `designed` when the AI designed the week before.
    case upsell(designed: Bool)
    /// A week the AI hasn't designed yet.
    case plan
    case redo(left: Int)
    /// Three designs this week: no more.
    case capped
    /// The AI is designing the week now.
    case designing

    /// What a week's card offers. `offered` is whether the card offers AI planning at all: Lifter Pro sold, a lifter on
    /// their own, and a profile the AI can plan from.
    @MainActor
    static func state(plan: Plan?, lifterPro: Bool, offered: Bool, designing: Bool = false) -> WeekRedo {
        guard offered, plan.map(Planner.isCoached) != true else { return .hidden }
        let designs = plan?.designs ?? 0
        guard lifterPro else { return .upsell(designed: designs > 0) }
        if designing { return .designing }
        if designs == 0 { return .plan }
        return Planner.canRedesign(plan) ? .redo(left: 1 + Planner.redesignsPerWeek - designs) : .capped
    }

    /// Which week a card's AI action plans, or nil when the card is neither this week nor next.
    enum Target: Equatable { case thisWeek, nextWeek }

    /// The card's own week decides this, never the program's week index. The program deck clamps its current index
    /// to the last week of the program, so once the program is over that card still reads "This week" while the week
    /// it shows is in the past. Planning it spent one of the three paid redos on a week that was already over and
    /// left the real current week unplanned (verify, 2026-11-24). A card may only plan the week it shows.
    static func target(cardWeek: Date, now: Date = .now, calendar: Calendar = .current) -> Target? {
        let here = Week.start(of: now, calendar: calendar)
        let card = Week.start(of: cardWeek, calendar: calendar)
        switch calendar.dateComponents([.day], from: here, to: card).day ?? 0 {
        case 0: return .thisWeek
        case 7: return .nextWeek
        default: return nil
        }
    }

    private static func week(_ next: Bool) -> String { next ? "next week" : "this week" }
    /// "this week" or "for next week", after "No redos left".
    private static func whose(_ next: Bool) -> String { next ? "for next week" : "this week" }

    /// The row's title; nil when the card shows no row.
    @MainActor
    static func button(_ state: WeekRedo, next: Bool) -> String? {
        switch state {
        case .plan, .upsell(designed: false): "Plan \(week(next)) with AI"
        case .redo, .upsell(designed: true): "Redo \(week(next)) with AI"
        case .hidden, .capped, .designing: nil
        }
    }

    /// TKL-1100: what the AI plans from, said to everyone it's offered to, until there are redos to count.
    static let uses = "From what you logged, your goal and your gym"

    /// The line under the row's title, or in the row's place.
    @MainActor
    static func caption(_ state: WeekRedo, next: Bool) -> String? {
        switch state {
        case .hidden: nil
        case .upsell, .plan: uses
        case .redo(let left): "\(left) \(left == 1 ? "redo" : "redos") left · logged days stay"
        case .capped:
            "No redos left \(whose(next)). \(spelled(1 + Planner.redesignsPerWeek)) AI designs a week is the most; this one stays as planned."
        case .designing: "Designing \(week(next)) from what you logged… days you’ve logged stay."
        }
    }

    /// TKL-1100: what sits at the row's right edge: a Lifter Pro pill for a free lifter, the week's designs left as
    /// dots for Lifter Pro.
    enum Badge: Equatable {
        case lifterPro
        case left(Int, of: Int)
    }

    @MainActor
    static func badge(_ state: WeekRedo) -> Badge? {
        let designs = 1 + Planner.redesignsPerWeek
        return switch state {
        case .upsell: .lifterPro
        case .plan: .left(designs, of: designs)
        case .redo(let left): .left(left, of: designs)
        case .hidden, .capped, .designing: nil
        }
    }

    private static func spelled(_ number: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .spellOut
        formatter.locale = Locale(identifier: "en_US")
        let word = formatter.string(from: number as NSNumber) ?? "\(number)"
        return word.prefix(1).uppercased() + word.dropFirst()
    }

    /// The model failed or wasn't there: the week is as it was, and no redo was used.
    static let failed = "Couldn’t redo the week. It’s as it was; no redo used."

    // MARK: TKL-1170: what a redo should change

    /// The one-tap reasons the redo sheet offers; a tap fills the field, which stays editable.
    static let reasons = ["Shorter sessions", "Easier", "Harder", "Different exercises", "Something hurts",
                          "Different equipment this week"]

    /// The redo sheet's answer: the field, and the reason last tapped.
    struct Ask: Equatable {
        var text = ""
        var picked: String?

        /// A tap on a reason: it fills the field.
        mutating func pick(_ reason: String) {
            text = reason
            picked = reason
        }

        /// What the redesign is told, or nil while there's nothing to tell it (Redesign stays disabled).
        var steering: String? { Planner.steered(text) }

        /// How the sheet closed: Cancel spends no redo and sends nothing.
        enum Outcome: Equatable {
            case cancelled
            case redesign(String)
        }
    }

    /// The redo sheet's line under its title: what it costs, counted as the card counts.
    static func askLine(left: Int) -> String {
        "Tell the AI what to change. Logged days stay. Uses 1 of \(left) \(left == 1 ? "redo" : "redos") left."
    }

    /// "Redone: shorter sessions": what the week's last redo was asked, on its card; nil when it wasn't asked anything.
    @MainActor
    static func redone(_ plan: Plan?) -> String? {
        guard let steering = Planner.steered(plan?.steering), (plan?.designs ?? 0) > 1 else { return nil }
        let first = steering.prefix { !$0.isWhitespace }
        // Keep "I", "DB" and other words written in capitals as they are.
        let said = first.count > 1 && first != first.uppercased() ? steering.prefix(1).lowercased() + steering.dropFirst() : steering
        let limit = 51
        let body = said.count > limit
            ? said.prefix(limit).trimmingCharacters(in: .whitespaces.union(.punctuationCharacters)) + "…" : said
        return "Redone: \(body)"
    }
}

/// TKL-1170: before a redo runs, what should change: a one-line field (dictation from the keyboard) and one-tap
/// reasons. Redesign is disabled until there's something to tell the AI; Cancel spends nothing.
struct RedoAskSheet: View {
    let next: Bool
    /// Redos left before this one, as the card counts them.
    let left: Int
    let done: (WeekRedo.Ask.Outcome) -> Void
    @State private var ask = WeekRedo.Ask()
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Redo \(next ? "next" : "this") week").font(.title2.weight(.bold))
                Spacer()
                Button("Cancel") { done(.cancelled) }
                    .font(.body)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("redo.cancel")
            }
            Text(WeekRedo.askLine(left: left))
                .font(.subheadline).foregroundStyle(Color.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
            TextField("What should change?", text: $ask.text)
                .font(.body)
                .focused($focused)
                .submitLabel(.go)
                .onSubmit(redesign)
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
                .background(Color.fill, in: .rect(cornerRadius: 14))
                .padding(.top, 18)
                .accessibilityIdentifier("redo.field")
            FlowChips(items: WeekRedo.reasons, selected: ask.picked == ask.text ? ask.picked : nil) { ask.pick($0) }
                .padding(.top, 14)
            Spacer(minLength: 18)
            Button(action: redesign) {
                Label("Redesign the week", systemImage: "sparkles")
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 56)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .disabled(ask.steering == nil)
            .accessibilityIdentifier("redo.redesign")
        }
        .padding(22)
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }

    private func redesign() {
        guard let steering = ask.steering else { return }
        done(.redesign(steering))
    }
}

/// TKL-1170: the redo sheet's reasons, as chips that wrap.
private struct FlowChips: View {
    let items: [String]
    let selected: String?
    let tap: (String) -> Void

    var body: some View {
        WrapLayout(spacing: 8) {
            ForEach(items, id: \.self) { item in
                let on = item == selected
                Button { tap(item) } label: {
                    Text(item).font(.subheadline.weight(.medium))
                        .foregroundStyle(on ? Color.white : Color.ink)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 40)
                        .background(on ? Plate.current.mark : Color.fill, in: .capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("redo.reason.\(item)")
            }
        }
    }
}

/// Lays its views out in rows, wrapping to the next when a row is full.
private struct WrapLayout: Layout {
    var spacing: Double

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(width: proposal.width ?? .infinity, subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * Double(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(width: bounds.width, subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var indices: [Int] = []; var width = 0.0; var height = 0.0 }

    private func rows(width: Double, _ subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !rows[rows.count - 1].indices.isEmpty, rows[rows.count - 1].width + spacing + size.width > width {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows
    }
}

/// TKL-1100: Program with no program yet: how many goals, over their chips.
enum NoProgramGoals {
    static func eyebrow(_ count: Int) -> String { "\(count) \(count == 1 ? "goal" : "goals") · no date yet" }
}

/// TKL-846: a day being redesigned: a soft bar where its lifts will be, shimmering, a share of the row's width.
struct SkeletonLine: View {
    var width: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            TimelineView(.animation(paused: reduceMotion)) { timeline in
                let phase = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) / 1.2
                RoundedRectangle(cornerRadius: 8)
                    .fill(LinearGradient(colors: [.fill, .fillStrong, .fill],
                                         startPoint: UnitPoint(x: phase * 2 - 1, y: 0.5),
                                         endPoint: UnitPoint(x: phase * 2, y: 0.5)))
                    .frame(width: geometry.size.width * width)
            }
        }
        .frame(height: 18)
    }
}

/// TKL-846: the redesign under way, inline: a thin bar that eases toward the end while the model works. It has no real
/// fraction to show, so it never reaches it; the week landing replaces it.
struct RedoProgress: View {
    @State private var start = Date.now

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.1)) { timeline in
            let seconds = timeline.date.timeIntervalSince(start)
            // Half way in ~6 s, 95% at most.
            let fraction = 0.05 + 0.9 * (1 - exp(-seconds / 9))
            GeometryReader { geometry in
                Capsule().fill(Color.fill)
                    .overlay(alignment: .leading) {
                        Capsule().fill(Plate.current.mark).frame(width: geometry.size.width * fraction)
                    }
            }
            .frame(height: 4)
        }
        .padding(.vertical, 6)
    }
}
