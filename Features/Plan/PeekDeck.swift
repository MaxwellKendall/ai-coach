import SwiftUI

/// TKL-1100 (TKL-1089 design, after TKL-1086): Program's weeks side by side, one a page, with the next week peeking
/// at the right edge so the swipe is obvious. Nothing shows underneath a card. A card taller than the page scrolls
/// inside itself (`scrollsWhenTall`); only the card on the page is read by VoiceOver, which pages with Next/Previous.
struct PeekDeck<Card: View>: View {
    @Binding var index: Int
    let count: Int
    /// How far the next card shows past the page's own margin.
    var peek: CGFloat = 22
    var margin: CGFloat = 22
    var spacing: CGFloat = 12
    /// FIT-453: told while the deck scrolls, so a button on a card can ignore the touch that swiped it.
    var gate: SwipeGate?
    @ViewBuilder let card: (Int) -> Card

    @State private var position: Int?

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: spacing) {
                ForEach(0..<count, id: \.self) { page in
                    card(page)
                        .containerRelativeFrame(.horizontal)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .accessibilityHidden(page != index)
                        .id(page)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(.hidden)
        .contentMargins(.leading, margin, for: .scrollContent)
        .contentMargins(.trailing, margin + peek, for: .scrollContent)
        .scrollPosition(id: $position, anchor: .leading)
        .onAppear { position = PeekDeckPaging.clamp(index, count: count) }
        .onChange(of: position) { _, page in
            if let page, page != index { index = PeekDeckPaging.clamp(page, count: count) }
        }
        .onChange(of: index) { _, page in
            if position != page { withMotion(.settle) { position = PeekDeckPaging.clamp(page, count: count) } }
        }
        // Only real sideways travel counts: a card scrolling inside itself, or a tap, must not swallow the next tap.
        .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.x }) { old, new in
            if abs(new - old) > 0.5 { gate?.moved() }
        }
        .sensoryFeedback(.tick, trigger: index)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Next") { if index < count - 1 { index += 1 } }
        .accessibilityAction(named: "Previous") { if index > 0 { index -= 1 } }
    }
}

/// TKL-1100: the page a deck can be on.
enum PeekDeckPaging {
    static func clamp(_ page: Int, count: Int) -> Int { max(0, min(count - 1, page)) }
}

/// TKL-1100: which page of a deck is showing, as dots under it (the deck itself is what VoiceOver pages).
struct PageDots: View {
    let index: Int
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { page in
                Circle().fill(page == index ? Color.ink : Color.inkFaint.opacity(0.5)).frame(width: 7, height: 7)
            }
        }
        .animation(.settle, value: index)
        .accessibilityHidden(true)
    }
}
