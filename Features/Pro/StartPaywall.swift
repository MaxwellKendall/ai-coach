import SwiftUI
import StoreKit

/// FIT-456: the paywall at the end of the first launch (spec screen 24). Lifter Pro yearly is picked, monthly is the
/// other choice, and Coach Pro is a row of its own. In hard mode there's no way past it but a plan: no close button, no
/// Free. In freemium (FIT-454's switch) "Start with the free plan" opens the free app. TKL-1099: the same plan picker
/// and pinned bar as `PaywallView`.
/// Guideline 3.1.2: the App Store's real prices, a savings badge worked out from them, the trial only when this Apple
/// Account can have it, the renewal terms always on screen, Restore Purchases, Terms of Use and the Privacy Policy.
/// No sign-in: the purchase is the Apple Account's, and signing in later registers it to an account (`Pro.signedIn`).
struct StartPaywall: View {
    let name: String
    var onDone: () -> Void
    @Environment(Pro.self) private var pro
    @Environment(\.purchase) private var purchase
    @State private var products: [Product] = []
    @State private var coachProducts: [Product] = []
    @State private var loaded = false
    @State private var selected = StoreProducts.lifterYearly
    @State private var trialEligible = false
    @State private var working = false
    @State private var message: String?
    @State private var coach = false

    private let plan = StoreProducts.Plan.lifter
    private var yearly: Product? { products.first { $0.id == plan.yearly } }
    private var monthly: Product? { products.first { $0.id == plan.monthly } }
    private var product: Product? { products.first { $0.id == selected } }

    private var freemium: Bool { Monetization.current == .freemium }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(PaywallCopy.startHeadline(name: name, freemium: freemium)).font(.display(34, weight: .bold)).tracking(-0.4)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("paywall.headline")
                    // Hard mode keeps its copy; freemium's plan isn't locked, so it doesn't say so (TKL-1099).
                    if !freemium {
                        Text("Your plan is ready. Subscribe to start week 1.").font(.title3).foregroundStyle(Color.inkMuted)
                    }
                }
                .padding(.top, 24)
                if freemium { freeAndPro } else { hardList }
                PlanPicker(plan: plan, products: products, loaded: loaded, selected: $selected, trialDays: trialDays) {
                    Task { await load() }
                }
                if loaded, !products.isEmpty {
                    Text(terms).font(.caption).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("paywall.terms.renewal")
                }
                PaywallLegal(working: working) { Task { await restore() } }
                coachRow
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaBar(edge: .bottom) {
            let ready = loaded && product != nil
            let yearlyPicked = product?.id == plan.yearly
            let price = product?.displayPrice ?? ""
            PaywallBuyBar(
                title: PaywallCopy.buyTitle(trialDays: trialDays(product), price: price, yearly: yearlyPicked, signedOut: false),
                under: ready ? PaywallCopy.underButton(plan: plan, trialDays: trialDays(product), price: price, yearly: yearlyPicked, signedOut: false) : nil,
                working: working, disabled: !ready, message: message
            ) {
                if let product { Task { await buy(product) } }
            } secondary: {
                // FIT-454: freemium's way past it, into the free app, as a real button; hard mode has none.
                if freemium {
                    Button(PaywallCopy.startFree, action: onDone).buttonStyle(.secondary)
                        .accessibilityIdentifier("paywall.notNow")
                }
            }
        }
        .screenBackground()
        .tint(Plate.current.accent)
        .task { await load() }
        .onChange(of: pro.lifterPro || pro.coachPro, initial: true) { _, has in if has { onDone() } }
        .sheet(isPresented: $coach) { PaywallView(plan: .coach) }
    }

    private func trialDays(_ product: Product?) -> Int? {
        guard trialEligible, let offer = product?.subscription?.introductoryOffer, offer.paymentMode == .freeTrial else { return nil }
        return PaywallView.days(offer.period)
    }

    /// Freemium: what's free, and what Lifter Pro adds.
    private var freeAndPro: some View {
        VStack(alignment: .leading, spacing: 12) {
            check("Logging, history and progress: free", pro: false)
            check("Your program's weeks, planned: free", pro: false)
            check("Each week designed around the last: Lifter Pro", pro: true)
        }
    }

    /// Hard mode: today's list.
    private var hardList: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(["A week designed around how last week went", "Plan from Claude", "Logging, history and progress"], id: \.self) {
                Label($0, systemImage: "checkmark").font(.body.weight(.medium))
            }
        }
    }

    private func check(_ text: String, pro: Bool) -> some View {
        Label {
            Text(text).font(.body)
        } icon: {
            Image(systemName: pro ? "sparkles" : "checkmark").font(.body.weight(.semibold))
                .foregroundStyle(pro ? Plate.current.mark : Color.good)
        }
    }

    private var terms: String {
        PaywallView.lifterRenewalTerms(year: yearly?.displayPrice ?? StoreProducts.lifterYearlyFallback,
                                       month: monthly?.displayPrice ?? StoreProducts.lifterMonthlyFallback, trialDays: trialDays(product))
    }

    /// Coach Pro, there and never picked for them.
    private var coachRow: some View {
        Button { coach = true } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Coaching clients? Coach Pro").font(.subheadline.weight(.semibold))
                    if !coachProducts.isEmpty {
                        Text(coachProducts.sorted { a, _ in a.id == StoreProducts.coachMonthly }.map(PaywallView.price).joined(separator: " or "))
                            .font(.footnote).foregroundStyle(Color.inkMuted)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.inkFaint)
            }
            .padding(.horizontal, 16).frame(minHeight: 56)
            .background(Color.fill, in: .rect(cornerRadius: 14))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("paywall.coachPro")
    }

    private func load() async {
        loaded = false
        products = (try? await Product.products(for: plan.products)) ?? []
        coachProducts = (try? await Product.products(for: StoreProducts.Plan.coach.products)) ?? []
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
