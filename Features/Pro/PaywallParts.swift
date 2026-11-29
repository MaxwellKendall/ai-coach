import SwiftUI
import StoreKit

/// TKL-1099: the words of the one paywall system (TKL-1089's approved design,
/// https://tkl-prototypes.vercel.app/tkl-1089-pro-c48fccbf/). Prices and dates come in already formatted by the App
/// Store and the locale; nothing here invents a price or changes what a plan includes.
enum PaywallCopy {
    /// "Save 44%": yearly against twelve months of monthly, from the App Store's own prices, rounded down.
    nonisolated static func savings(yearly: Decimal, monthly: Decimal?) -> String? {
        guard let monthly, monthly > 0 else { return nil }
        let saved = NSDecimalNumber(decimal: 1 - yearly / (monthly * 12)).doubleValue
        let percent = Int((saved * 100).rounded(.down))
        return percent > 0 ? "Save \(percent)%" : nil
    }

    /// The line under an option's name.
    nonisolated static func optionLine(yearly: Bool, perMonth: String?, trialDays: Int?) -> String {
        let trial = trialDays.map { "\($0) days free, then " }
        if yearly {
            let month = perMonth.map { "about \($0)/month" } ?? "billed yearly"
            return trial.map { $0 + month } ?? month.prefix(1).uppercased() + month.dropFirst()
        }
        return trial.map { $0 + "monthly" } ?? "Cancel any time"
    }

    nonisolated static func buyTitle(trialDays: Int?, price: String, yearly: Bool, signedOut: Bool) -> String {
        if signedOut { return "Sign In to Subscribe" }
        if let trialDays { return "Start \(trialDays)-day free trial" }
        return "Subscribe · \(price)/\(yearly ? "yr" : "mo")"
    }

    nonisolated static func underButton(plan: StoreProducts.Plan, trialDays: Int?, price: String, yearly: Bool, signedOut: Bool) -> String {
        if signedOut { return "Sign in first, so \(plan.name) is on your account: in the app, on the web and in Claude." }
        if trialDays != nil { return "Then \(price)/\(yearly ? "year" : "month"). Cancel at least 24 hours before the trial ends." }
        return "Renews automatically. Cancel any time."
    }

    // MARK: Lapsed (not trial-eligible)

    nonisolated static let welcomeBack = "Welcome back."
    nonisolated static func lapsedSubhead(ended: String?) -> String {
        let back = "Your program kept going, planned by the app. Pick AI-designed weeks back up any time."
        return ended.map { "Lifter Pro ended \($0). " + back } ?? back
    }

    // MARK: With the plan

    /// What a subscriber's status card says: the trial's end and reminder, the renewal, or where it came from.
    /// `autoRenews` is StoreKit's verified renewal info: only `true` says a charge is coming; `false` (turned off in
    /// Settings) says nothing more is charged; `nil` (not known) gives the date alone. `reminder` is set only from a
    /// notification that's actually pending.
    struct Status: Equatable {
        var trialEnds: String?
        var reminder: String?
        /// A paid period's end: its renewal when `autoRenews`.
        var until: String?
        var price: String?
        var autoRenews: Bool?
        var web = false
        var giftUntil: String?
    }

    nonisolated static func status(_ s: Status) -> String {
        if let trialEnds = s.trialEnds {
            var said = "Free trial · ends \(trialEnds)."
            if s.autoRenews == false { return said + " Auto-renew is off, so nothing is charged." }
            if s.autoRenews == true, let price = s.price { said += " Then \(price)." }
            if let reminder = s.reminder { said += " We remind you \(reminder)." }
            return said
        }
        if let until = s.until {
            switch s.autoRenews {
            case true?: return s.price.map { "Renews \(until) at \($0)." } ?? "Renews \(until)."
            case false?: return "Ends \(until). Auto-renew is off, so nothing more is charged."
            case nil: return "Active until \(until)."
            }
        }
        if s.web { return "Bought on barbrabell.com." }
        if let giftUntil = s.giftUntil { return "A gift, until \(giftUntil)." }
        return "On your account."
    }

    /// Redos left of a week's designs: the first design is free of the count, then `Planner.redesignsPerWeek`.
    nonisolated static func redosLeft(designs: Int) -> Int {
        max(0, min(Planner.redesignsPerWeek, 1 + Planner.redesignsPerWeek - designs))
    }

    // MARK: First launch

    nonisolated static func startHeadline(name: String, freemium: Bool) -> String {
        if freemium { return name.isEmpty ? "Your plan is ready." : "\(name), your plan is ready." }
        return name.isEmpty ? "Unlock your plan" : "\(name), unlock your plan"
    }
    nonisolated static let startFree = "Start with the free plan"

    // MARK: Gifts and the offer bar

    nonisolated static let giftTitle = "Lifter Pro is yours"
    nonisolated static func giftSuccess(until: String) -> String {
        "Until \(until). Nothing is charged after it; we remind you two weeks before it ends."
    }
    nonisolated static func giftReminder(until: String) -> (title: String, body: String) {
        ("Your gift of Lifter Pro ends in 2 weeks",
         "It runs until \(until). Subscribe in the app to keep each week designed around the last.")
    }

    nonisolated static let offerBarDetail = "Lifter Pro designs each week around how the last went. Logging, progress and groups stay free."
}

/// TKL-1099: the plan picker every paywall shares: yearly with its saving, monthly, each with its monthly cost or the
/// trial. Loading shows the rows' skeleton, never a spinner in place of the page; the App Store not answering shows
/// inline with Try Again.
struct PlanPicker: View {
    let plan: StoreProducts.Plan
    let products: [Product]
    let loaded: Bool
    @Binding var selected: String
    /// The trial's length in days for a product, when this Apple Account can have it.
    let trialDays: (Product) -> Int?
    var retry: () -> Void

    private var yearly: Product? { products.first { $0.id == plan.yearly } }
    private var monthly: Product? { products.first { $0.id == plan.monthly } }

    var body: some View {
        if !loaded {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(0..<2, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: 10) {
                        Capsule().fill(Color.fillStrong).frame(width: 120, height: 14)
                        Capsule().fill(Color.fillStrong).frame(width: 190, height: 11)
                    }
                    .padding(18).frame(maxWidth: .infinity, minHeight: 76, alignment: .leading).rowBackground()
                }
                Text("Getting prices from the App Store…").font(.footnote).foregroundStyle(Color.inkMuted)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("paywall.loading")
        } else if products.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Label("The App Store isn't answering", systemImage: "wifi.slash").font(.subheadline.weight(.semibold))
                Text("Prices show here once it does. Nothing was charged.").font(.subheadline).foregroundStyle(Color.inkMuted)
                Button("Try Again", action: retry).buttonStyle(.secondary).padding(.top, 6)
                    .accessibilityIdentifier("paywall.retry")
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.fill, in: .rect(cornerRadius: 18))
        } else {
            VStack(spacing: 10) {
                if let yearly { option(yearly, badge: PaywallCopy.savings(yearly: yearly.price, monthly: monthly?.price)) }
                if let monthly { option(monthly, badge: nil) }
            }
            .accessibilityElement(children: .contain)
        }
    }

    private func option(_ product: Product, badge: String?) -> some View {
        let on = product.id == selected
        let isYearly = product.id == plan.yearly
        let perMonth = isYearly ? (product.price / 12).formatted(product.priceFormatStyle) : nil
        return Button { withAnimation(.tap) { selected = product.id } } label: {
            HStack(spacing: 14) {
                ZStack {
                    Circle().strokeBorder(Color.inkFaint, lineWidth: 2).opacity(on ? 0 : 1)
                    Circle().fill(.tint).opacity(on ? 1 : 0)
                    Image(systemName: "checkmark").font(.caption.weight(.heavy)).foregroundStyle(Plate.current.onAccent).opacity(on ? 1 : 0)
                }
                .frame(width: 24, height: 24)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(isYearly ? "Yearly" : "Monthly").font(.headline)
                        if let badge {
                            Text(badge).font(.caption.weight(.bold)).foregroundStyle(Plate.current.onAccent)
                                .padding(.horizontal, 8).padding(.vertical, 3).background(.tint, in: .capsule)
                        }
                    }
                    Text(PaywallCopy.optionLine(yearly: isYearly, perMonth: perMonth, trialDays: trialDays(product)))
                        .font(.footnote).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(product.displayPrice).font(.headline).monospacedDigit()
                    Text(isYearly ? "/year" : "/month").font(.footnote).foregroundStyle(Color.inkMuted)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity)
            .rowBackground()
            .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), lineWidth: 2) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(isYearly ? "paywall.yearly" : "paywall.monthly")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// TKL-1099: the pinned bottom bar: the plate-coloured primary button, what happens next under it, and an optional
/// second action (first launch's free plan).
struct PaywallBuyBar<Secondary: View>: View {
    let title: String
    let under: String?
    let working: Bool
    let disabled: Bool
    var message: String?
    var action: () -> Void
    @ViewBuilder var secondary: Secondary

    var body: some View {
        VStack(spacing: 8) {
            if let message {
                Text(message).font(.footnote).foregroundStyle(Color.warn).multilineTextAlignment(.center)
                    .accessibilityIdentifier("paywall.message")
            }
            Button(action: action) {
                Text(working ? "Waiting for the App Store…" : title).contentTransition(.opacity)
            }
            .buttonStyle(.primary)
            .disabled(disabled || working)
            .accessibilityIdentifier("paywall.buy")
            Text(under ?? " ").font(.footnote).foregroundStyle(Color.inkMuted).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(under == nil)
            secondary
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }
}

extension PaywallBuyBar where Secondary == EmptyView {
    init(title: String, under: String?, working: Bool, disabled: Bool, message: String?, action: @escaping () -> Void) {
        self.init(title: title, under: under, working: working, disabled: disabled, message: message, action: action) { EmptyView() }
    }
}

/// TKL-1099: Restore, Terms and Privacy in one quiet row, as App Review asks (guideline 3.1.2).
struct PaywallLegal: View {
    let working: Bool
    var restore: () -> Void

    var body: some View {
        ViewThatFits {
            HStack(spacing: 14) { items(separated: true) }
            VStack(spacing: 10) { items(separated: false) }
        }
        .font(.footnote)
        .foregroundStyle(Color.inkMuted)
        .tint(Color.inkMuted)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private func items(separated: Bool) -> some View {
        Button("Restore Purchases", action: restore).disabled(working).accessibilityIdentifier("paywall.restore")
            .frame(minHeight: 44)
        if separated { Text("·").foregroundStyle(Color.inkFaint).accessibilityHidden(true) }
        Link("Terms of Use", destination: StoreProducts.terms).accessibilityIdentifier("paywall.terms").frame(minHeight: 44)
        if separated { Text("·").foregroundStyle(Color.inkFaint).accessibilityHidden(true) }
        Link("Privacy Policy", destination: StoreProducts.privacy).accessibilityIdentifier("paywall.privacy").frame(minHeight: 44)
    }
}

/// A benefit: the plate-marked symbol, its name and what it means.
struct PaywallBenefit: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Image(systemName: symbol).font(.body.weight(.semibold)).foregroundStyle(Plate.current.mark).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The plan's name as a small plate pill above the headline.
struct PlanPill: View {
    let name: String
    var body: some View {
        Text(name).font(.footnote.weight(.semibold)).foregroundStyle(Plate.current.mark)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(Plate.current.accent.opacity(0.14), in: .capsule)
    }
}

/// TKL-1099: Lifter Pro's proof: an example of a designed week, each change with its why. Marked as an example.
struct WeekProofCard: View {
    private let rows: [(day: String, lift: String, load: String, why: String, up: Bool)] = [
        ("Mon", "Back Squat 5×5", "250 lb", "↑ 5 lb: every rep last week", true),
        ("Wed", "Bench Press 3×8", "155 lb", "Same: the last set was slow", false),
        ("Fri", "Deadlift 3×5", "285 lb", "↑ 10 lb: moved fast at 275", true),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Next week, designed").font(.footnote.weight(.semibold)).foregroundStyle(Color.inkMuted).textCase(.uppercase)
                Spacer()
                Label("AI", systemImage: "sparkles").font(.caption.weight(.bold)).foregroundStyle(Plate.current.mark)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Plate.current.accent.opacity(0.14), in: .capsule)
            }
            .padding(.bottom, 4)
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                if index > 0 { Divider() }
                HStack(alignment: .firstTextBaseline) {
                    Text(row.day).font(.subheadline.weight(.semibold)).foregroundStyle(Color.inkMuted).frame(width: 40, alignment: .leading)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.lift).font(.subheadline.weight(.semibold))
                        Text(row.why).font(.footnote).foregroundStyle(row.up ? Color.good : Color.inkMuted)
                    }
                    Spacer()
                    Text(row.load).font(.subheadline.weight(.semibold)).monospacedDigit()
                }
                .padding(.vertical, 10)
                .accessibilityElement(children: .combine)
            }
            Text("An example. Yours is built from what you log.").font(.caption).foregroundStyle(Color.inkMuted).padding(.top, 6)
        }
        .card(padding: 18)
        .accessibilityIdentifier("paywall.proof")
    }
}

/// TKL-1099: Coach Pro's proof: what it does in Claude, a week proposed and applied only after the coach agrees.
struct ClaudeProofCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("In your Claude").font(.footnote.weight(.semibold)).foregroundStyle(Color.inkMuted).textCase(.uppercase)
                Spacer()
                Image(systemName: "sparkle").foregroundStyle(Plate.current.mark)
            }
            Text("Plan next week for Mike. His knee was sore on squats.").font(.subheadline)
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(Color.fill, in: .rect(cornerRadius: 12))
                .padding(.leading, 36)
            Text("Proposed for Mike: box squat in place of back squat, 3×5 at 205 lb; the rest as planned.").font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Text("Applied after you agree").font(.caption.weight(.semibold)).foregroundStyle(Color.good)
                    .padding(.horizontal, 8).padding(.vertical, 3).background(Color.good.opacity(0.12), in: .capsule)
                Text("Undo any time").font(.caption.weight(.semibold)).foregroundStyle(Plate.current.mark)
                    .padding(.horizontal, 8).padding(.vertical, 3).background(Plate.current.accent.opacity(0.14), in: .capsule)
            }
            Text("An example.").font(.caption).foregroundStyle(Color.inkMuted)
        }
        .card(padding: 18)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("paywall.proof")
    }
}
