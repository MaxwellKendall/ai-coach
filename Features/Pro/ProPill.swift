import SwiftUI

/// TKL-1100 (TKL-1089 design): "Lifter Pro" or "Coach Pro" as a small plate-tinted pill at the end of a row that sells
/// it, so a free account can tell the row is an upgrade.
struct ProPill: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.caption.weight(.bold))
            .foregroundStyle(Plate.current.mark)
            .padding(.horizontal, 8).padding(.vertical, 2)
            .background(Plate.current.accent.opacity(0.14), in: .capsule)
            .fixedSize()
    }
}

/// TKL-1100: what's left of a capped allowance as dots, filled for each one left.
struct LeftDots: View {
    let left: Int
    let of: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<of, id: \.self) { index in
                Circle().fill(index < left ? Plate.current.mark : Color.fillStrong).frame(width: 8, height: 8)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(left) of \(of) left")
    }
}
