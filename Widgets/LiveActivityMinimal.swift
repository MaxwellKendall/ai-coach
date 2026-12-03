import SwiftUI

/// TKL-1023: the Dynamic Island's minimal view, the circle iOS detaches beside the island when another app's activity
/// holds it. Its own file so the app's Debug widget gallery (`-widgets minimal`) draws the very same view: the
/// simulator gives a test no way to make SpringBoard show a second activity, so that's where it gets screenshotted.
struct LiveActivityMinimal: View {
    enum Face: Equatable {
        case progress(Double)
        case rest(starts: Date, ends: Date)
        case restOver
        case done

        init(_ phase: ActivityPhase, progress: Double) {
            switch phase {
            case .lifting: self = .progress(progress)
            case .resting(let starts, let ends): self = .rest(starts: starts, ends: ends)
            case .restOver: self = .restOver
            case .done: self = .done
            }
        }
    }

    let face: Face
    let tint: Color

    var body: some View {
        switch face {
        case .rest(let starts, let ends):
            RestRing(starts: starts, ends: ends, tint: tint, size: 22, digits: false)
        case .restOver:
            Image(systemName: "bell.fill").font(.caption2.weight(.bold)).foregroundStyle(tint)
        case .progress(let value):
            ProgressView(value: value).progressViewStyle(.circular).tint(tint)
        case .done:
            ProgressView(value: 1).progressViewStyle(.circular).tint(tint)
        }
    }
}

/// The rest as a ring that drains in the plate color, its seconds inside.
struct RestRing: View {
    let starts: Date
    let ends: Date
    let tint: Color
    let size: CGFloat
    var digits = true

    var body: some View {
        ProgressView(timerInterval: starts...ends, countsDown: true) { EmptyView() } currentValueLabel: {
            if digits {
                Text(timerInterval: starts...ends, countsDown: true, showsHours: false)
                    .font(.system(size: 11, weight: .bold)).monospacedDigit()
            }
        }
        .progressViewStyle(.circular).tint(tint).frame(width: size, height: size)
    }
}

/// The app's plate colors (Plate.mark in App/Theme.swift), each light and dark.
enum LiveActivityTint {
    static func color(_ plate: String) -> Color {
        let (light, dark): (UInt32, UInt32) = switch plate {
        case "red": (0xd21f2f, 0xff5a62)
        case "yellow": (0x7a5f00, 0xffd21f)
        case "green": (0x0f7d43, 0x2fc774)
        default: (0x1747d6, 0x5f86ff)
        }
        return Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(rgb: dark) : UIColor(rgb: light) })
    }
}

private extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(red: CGFloat(rgb >> 16 & 0xff) / 255, green: CGFloat(rgb >> 8 & 0xff) / 255, blue: CGFloat(rgb & 0xff) / 255, alpha: 1)
    }
}
