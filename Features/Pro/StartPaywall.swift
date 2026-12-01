import SwiftUI
import StoreKit

/// FIT-456, TKL-1174 (first launch v3, the TKL-1173 design): the one paywall at the end of the first launch. Their goal
/// card and the sentence from the real projection (`StartAnswers.goalLine`), then Lifter Pro yearly picked with the trial,
/// monthly the other choice. In hard mode there's no way past it but a purchase or a restore: no close button, no Not
/// Now (Restore Purchases is in its place). In freemium (FIT-454's switch) Not Now still opens the free app.
/// Guideline 3.1.2: the App Store's real prices, "Best value" on yearly, the trial only when this Apple
/// Account can have it, the renewal terms always on screen, Restore Purchases, Terms of Use and the Privacy Policy.
/// No sign-in: the purchase is the Apple Account's, and signing in later registers it to an account (`Pro.signedIn`).
struct StartPaywall: View {
    let goal: StartAnswers.GoalLine?
    var onDone: () -> Void
    @Environment(Pro.self) private var pro
    @Environment(\.purchase) private var purchase
    @State private var products: [Product] = []
    @State private var loaded = false
    @State private var selected = StoreProducts.lifterYearly
    @State private var trialEligible = false
    @State private var working = false
    @State private var message: String?

    private let plan = StoreProducts.Plan.lifter
    private var yearly: Product? { products.first { $0.id == plan.yearly } }
    private var monthly: Product? { products.first { $0.id == plan.monthly } }
    private var product: Product? { products.first { $0.id == selected } }
    private var trialDays: Int? {
        guard trialEligible, let offer = product?.subscription?.introductoryOffer, offer.paymentMode == .freeTrial else { return nil }
        return PaywallView.days(offer.period)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                goalCard.padding(.top, 24)
                Text(goal?.sentence() ?? "A plan that adapts to how you actually lift, for under $1 a week.")
                    .font(.display(26, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("paywall.headline")
                if !loaded {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 160)
                } else if products.isEmpty {
                    Text("The App Store isn’t answering. Check your connection and try again.").font(.subheadline).foregroundStyle(Color.inkMuted)
                        .accessibilityIdentifier("paywall.error")
                    Button("Try Again") { Task { await load() } }.accessibilityIdentifier("paywall.retry")
                } else {
                    VStack(spacing: 10) {
                        if let yearly { option(yearly, badge: "Best value") }
                        if let monthly { option(monthly, badge: nil) }
                    }
                    if let message {
                        Text(message).font(.footnote).foregroundStyle(.red).accessibilityIdentifier("paywall.message")
                    }
                    Text(terms).font(.footnote).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("paywall.terms.renewal")
                }
                footer
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaBar(edge: .bottom) {
            VStack(spacing: 4) {
            Button { if let product { Task { await buy(product) } } } label: {
                Group {
                    if working { ProgressView() } else {
                        Text(trialDays.map { "Try it free for \($0) days" } ?? "Subscribe")
                    }
                }
                .font(.headline).frame(maxWidth: .infinity, minHeight: 54)
            }
            .buttonStyle(.primary)
            .disabled(working || product == nil)
            .accessibilityIdentifier("paywall.buy")
            .padding(.horizontal, 24)
            // FIT-454: freemium's way past it, into the free app; hard mode has none.
            if Monetization.current == .freemium {
                Button("Not Now", action: onDone)
                    .font(.subheadline).foregroundStyle(Color.inkMuted)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityIdentifier("paywall.notNow")
            }
            Color.clear.frame(height: 8)
            }
        }
        .screenBackground()
        .task { await load() }
        .onChange(of: pro.lifterPro || pro.coachPro, initial: true) { _, has in if has { onDone() } }
    }

    private func option(_ product: Product, badge: String?) -> some View {
        let on = product.id == selected
        let isYearly = product.id == plan.yearly
        return Button { selected = product.id } label: {
            HStack(spacing: 14) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title2)
                    .foregroundStyle(on ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.inkFaint))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(isYearly ? "Yearly" : "Monthly").font(.headline)
                        if let badge {
                            Text(badge).font(.caption.weight(.bold)).foregroundStyle(Plate.current.onAccent)
                                .padding(.horizontal, 8).padding(.vertical, 3).background(.tint, in: .capsule)
                        }
                    }
                    if isYearly, let days = yearlyTrialDays {
                        Text("\(days) days free, then \(product.displayPrice)/yr").font(.subheadline).foregroundStyle(Color.inkMuted)
                            .accessibilityIdentifier("paywall.yearly.trial")
                        Text("We’ll remind you 2 days before it ends.").font(.footnote).foregroundStyle(Color.inkMuted)
                    } else if isYearly {
                        Text("\(product.displayPrice)/yr").font(.subheadline).foregroundStyle(Color.inkMuted)
                    } else {
                        Text("\(product.displayPrice)/mo").font(.subheadline).foregroundStyle(Color.inkMuted)
                    }
                }
                Spacer()
                Text(PaywallView.price(product)).font(.headline).monospacedDigit()
            }
            .padding(16)
            .frame(maxWidth: .infinity)
            .background(Color.fill, in: .rect(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), lineWidth: 2) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(isYearly ? "paywall.yearly" : "paywall.monthly")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var terms: String {
        PaywallView.lifterRenewalTerms(year: yearly?.displayPrice ?? StoreProducts.lifterYearlyFallback,
                                       month: monthly?.displayPrice ?? StoreProducts.lifterMonthlyFallback, trialDays: trialDays)
    }

    /// Their goal: the lift, where it starts, the target and the date. A placeholder card; the motion comes with TKL-1175.
    @ViewBuilder private var goalCard: some View {
        if let goal {
            VStack(alignment: .leading, spacing: 6) {
                Text("Your goal").font(.footnote.weight(.semibold)).foregroundStyle(Color.inkMuted)
                Text("\(goal.lift) \(Int(goal.target.rounded())) lb").font(.display(34, weight: .bold)).monospacedDigit()
                Text("From \(Int(goal.from.rounded())) lb, by \(goal.dateText())").font(.subheadline).foregroundStyle(Color.inkMuted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .background(Color.fill, in: .rect(cornerRadius: 20))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("paywall.goal")
        }
    }

    /// The yearly plan's free trial, when this Apple Account can have it.
    private var yearlyTrialDays: Int? {
        guard trialEligible, let offer = yearly?.subscription?.introductoryOffer, offer.paymentMode == .freeTrial else { return nil }
        return PaywallView.days(offer.period)
    }

    private var footer: some View {
        VStack(spacing: 14) {
            Button("Restore Purchases") { Task { await restore() } }
                .disabled(working)
                .accessibilityIdentifier("paywall.restore")
            HStack(spacing: 20) {
                Link("Terms of Use", destination: StoreProducts.terms).accessibilityIdentifier("paywall.terms")
                Link("Privacy Policy", destination: StoreProducts.privacy).accessibilityIdentifier("paywall.privacy")
            }
        }
        .font(.subheadline)
        .tint(.primary)
        .frame(maxWidth: .infinity)
    }

    private func load() async {
        loaded = false
        products = (try? await Product.products(for: plan.products)) ?? []
        loaded = true
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "trialEligible") { trialEligible = true; return }
        #endif
        if let subscription = products.first?.subscription {
            trialEligible = await subscription.isEligibleForIntroOffer
            pro.trialEligible = trialEligible
        }
    }

    private func buy(_ product: Product) async {
        working = true
        message = nil
        defer { working = false }
        do {
            switch try await pro.buy(product, with: purchase) {
            case .bought: onDone()
            case .pending: message = "Waiting for approval. Lifter Pro starts as soon as it’s approved."
            case .cancelled: break
            }
        } catch {
            message = error.localizedDescription
        }
    }

    private func restore() async {
        working = true
        message = nil
        defer { working = false }
        do {
            try await pro.restore()
            if !pro.lifterPro && !pro.coachPro { message = "No subscription to restore on this Apple Account." }
        } catch {
            message = error.localizedDescription
        }
    }
}
