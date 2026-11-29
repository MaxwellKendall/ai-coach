import SwiftUI
import StoreKit
import SwiftData

/// FIT-83, FIT-120, FIT-437: a plan's offer (AppMode.offers). Lifter Pro, AI-designed weeks (FIT-426) for a lifter on
/// their own, appears at AI-planning entry points (Program's "Plan this/next week with AI", You's plan row), never after onboarding
/// or picking a program; its layout is the approved copy: yearly first with the trial, monthly smaller. Coach Pro,
/// coaching from Claude (the exhaustive MCP, FIT-284), in coach mode. Each shows
/// what the plan adds, the App Store's monthly and yearly prices, the free trial when there is one, the auto-renew
/// terms, Restore Purchases, and the terms and privacy links App Review asks for (guideline 3.1.2). With the plan
/// already, it's how to manage it: Apple's sheet for the App Store's, the web's Billing for Stripe's.
struct PaywallView: View {
    let plan: StoreProducts.Plan
    @Environment(Pro.self) private var pro
    @Environment(Account.self) private var account
    @Environment(\.dismiss) private var dismiss
    @Environment(\.purchase) private var purchase
    @Query private var plans: [Plan]
    @State private var products: [Product] = []
    @State private var loaded = false
    @State private var selected = ""
    @State private var trialEligible = false
    /// Whether the App Store has said if the trial is still there; until then the new-customer page shows.
    @State private var eligibilityKnown = false
    /// When this Apple Account's last Lifter Pro ended, for a lapsed lifter.
    @State private var ended: Date?
    @State private var working = false
    @State private var message: String?
    @State private var signingIn = false
    @State private var managing = false
    /// StoreKit's verified renewal info for the plan's subscription; nil until known (TKL-1099 verify).
    @State private var autoRenews: Bool?
    /// The reminder actually pending, not one worked out from the trial's end.
    @State private var reminder: Date?

    private var product: Product? { products.first { $0.id == selected } ?? products.first }
    private var yearly: Product? { products.first { $0.id == plan.yearly } }
    private var monthly: Product? { products.first { $0.id == plan.monthly } }
    private var signedOut: Bool { account.user == nil && account.isAvailable }
    /// TKL-1099: a lifter whose Lifter Pro lapsed: Apple won't give the trial twice.
    private var lapsed: Bool { plan.hasTrial && eligibilityKnown && !trialEligible }

    /// A product's free trial in days, while this Apple Account can still have it.
    private func trialDays(_ product: Product?) -> Int? {
        guard plan.hasTrial, trialEligible, let offer = product?.subscription?.introductoryOffer, offer.paymentMode == .freeTrial else { return nil }
        return Self.days(offer.period)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if pro.has(plan) { subscribed } else { offerPage }
            }
            .scrollBounceBehavior(.basedOnSize)
            .screenBackground()
            .safeAreaBar(edge: .bottom) {
                if !pro.has(plan) { buyBar }
            }
            .toolbar {
                if pro.has(plan) {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }.accessibilityIdentifier("paywall.close")
                    }
                } else {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Not Now") { dismiss() }.accessibilityIdentifier("paywall.close")
                    }
                }
            }
        }
        // Sheets don't inherit the app's tint: without it the button and the picker go system blue.
        .tint(Plate.current.accent)
        .accessibilityIdentifier("paywall.\(plan.rawValue)")
        .task { await load() }
        // Again after Apple's sheet closes: auto-renew may have been turned off there.
        .task(id: managing) { if !managing { await loadStatus() } }
        .sheet(isPresented: $signingIn) {
            SignInSheet(reason: "Sign in first, so \(plan.name) is on your account: in the app, on the web and in Claude.")
                .presentationDetents([.medium])
        }
        .manageSubscriptionsSheet(isPresented: $managing)
    }

    // MARK: The offer

    private var offerPage: some View {
        VStack(alignment: .leading, spacing: 22) {
            header
            if plan == .lifter { WeekProofCard() } else { ClaudeProofCard() }
            VStack(alignment: .leading, spacing: 16) {
                ForEach(Self.benefits(plan), id: \.title) { PaywallBenefit(symbol: $0.symbol, title: $0.title, detail: $0.detail) }
                Text(Self.stillFree(plan)).font(.footnote).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
            }
            PlanPicker(plan: plan, products: products, loaded: loaded, selected: $selected, trialDays: trialDays) {
                Task { await load() }
            }
            if loaded, !products.isEmpty, let product, let days = trialDays(product) {
                timeline(days: days, price: Self.price(product))
            }
            if loaded, !products.isEmpty {
                Text(terms).font(.caption).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("paywall.terms.renewal")
            }
            PaywallLegal(working: working) { Task { await restore() } }
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .padding(.bottom, 16)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            PlanPill(name: plan.name)
            Text(plan == .coach ? "Your roster, coached from Claude." : lapsed ? PaywallCopy.welcomeBack : Self.lifterHeadline)
                .font(.display(34, weight: .bold)).tracking(-0.4)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("paywall.headline")
            Text(plan == .coach ? "Program and review every client from your own Claude. Coaching in the app stays free."
                 : lapsed ? PaywallCopy.lapsedSubhead(ended: ended?.formatted(.dateTime.month(.abbreviated).day())) : Self.lifterSubhead)
                .font(.title3).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Blinkist's trial timeline: no surprise on the day it's billed.
    private func timeline(days: Int, price: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(Self.timeline(trialDays: days, plan: plan.name, price: price).enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Circle().fill(index == 0 ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.fillStrong)).frame(width: 12, height: 12)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(step.day).font(.subheadline.weight(.semibold))
                        Text(step.what).font(.subheadline).foregroundStyle(Color.inkMuted).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.fill, in: .rect(cornerRadius: 18))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("paywall.timeline")
    }

    private var buyBar: some View {
        let ready = loaded && product != nil
        let yearlyPicked = product?.id == plan.yearly
        let days = trialDays(product)
        let price = product?.displayPrice ?? ""
        return PaywallBuyBar(
            title: PaywallCopy.buyTitle(trialDays: days, price: price, yearly: yearlyPicked, signedOut: signedOut),
            under: ready ? PaywallCopy.underButton(plan: plan, trialDays: days, price: price, yearly: yearlyPicked, signedOut: signedOut) : nil,
            working: working, disabled: !ready, message: message
        ) {
            if signedOut { signingIn = true } else if let product { Task { await buy(product) } }
        }
    }

    private var terms: String {
        if plan == .lifter {
            return Self.lifterRenewalTerms(year: yearly?.displayPrice ?? StoreProducts.lifterYearlyFallback,
                                           month: monthly?.displayPrice ?? StoreProducts.lifterMonthlyFallback, trialDays: trialDays(product))
        }
        guard let product else { return "" }
        return Self.renewalTerms(plan: plan, price: Self.price(product), trial: nil)
    }

    // MARK: With the plan: a status page, not the sales page again

    private var entitlement: StoreEntitlement? {
        pro.store.filter { StoreProducts.plan(of: $0.productID) == plan && !$0.revoked }.max { ($0.expires ?? .distantFuture) < ($1.expires ?? .distantFuture) }
    }
    private var bySource: String? { pro.sources[plan] }
    private var onWeb: Bool { !pro.inAppStore(plan) && bySource == "stripe" }

    private var trialEnds: Date? {
        #if DEBUG
        // `-trialDaysLeft N`: in a trial ending in N days, for PaywallStatesUITests (only this page sees it).
        if let days = UserDefaults.standard.object(forKey: "trialDaysLeft") as? Int ?? Int(UserDefaults.standard.string(forKey: "trialDaysLeft") ?? "") {
            return Date.now.addingTimeInterval(Double(days) * 24 * 3600)
        }
        #endif
        return pro.trialEnds
    }

    private var status: PaywallCopy.Status {
        let day = Date.FormatStyle.dateTime.month(.abbreviated).day()
        let entitled = entitlement
        let price = entitled.flatMap { e in products.first { $0.id == e.productID } }.map(Self.price)
        if plan == .lifter, let ends = trialEnds {
            return .init(trialEnds: ends.formatted(day), reminder: reminder?.formatted(day), price: price, autoRenews: autoRenews)
        }
        if let expires = entitled?.expires { return .init(until: expires.formatted(day), price: price, autoRenews: autoRenews) }
        if onWeb { return .init(web: true) }
        if plan == .lifter, let gift = pro.giftUntil, gift > .now { return .init(giftUntil: gift.formatted(.dateTime.month(.abbreviated).day().year())) }
        return .init()
    }

    /// Next week's plan, for its designs and redos.
    private var nextWeek: Plan? {
        let start = Week.start(of: Calendar.current.date(byAdding: .day, value: 7, to: .now) ?? .now)
        return plans.first { Calendar.current.isDate($0.weekStart, inSameDayAs: start) }
    }

    private var subscribed: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(plan.name).font(.display(34, weight: .bold)).tracking(-0.4).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 6) {
                Label {
                    Text("You have \(plan.name)").font(.headline)
                } icon: {
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(Plate.current.mark)
                }
                Text(PaywallCopy.status(status)).font(.subheadline).foregroundStyle(Color.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("paywall.status")
            }
            .card()
            if plan == .lifter { lifterNow } else { coachNow }
            manage
        }
        .padding(.horizontal, 20)
        .padding(.top, 4)
        .padding(.bottom, 30)
    }

    private var lifterNow: some View {
        let designs = nextWeek?.designs ?? 0
        let left = PaywallCopy.redosLeft(designs: designs)
        return VStack(alignment: .leading, spacing: 12) {
            Text("Next week").font(.footnote.weight(.semibold)).foregroundStyle(Color.inkMuted).textCase(.uppercase)
            HStack {
                Text(designs > 0 ? "Designed" : "Not designed yet").font(.body)
                Spacer()
                if designs > 0 { Image(systemName: "checkmark").font(.body.weight(.bold)).foregroundStyle(Color.good) }
            }
            Divider()
            HStack {
                Text("Redos left").font(.body)
                Spacer()
                HStack(spacing: 5) {
                    ForEach(0..<Planner.redesignsPerWeek, id: \.self) { i in
                        Circle().fill(i < left ? Plate.current.mark : Color.fillStrong).frame(width: 10, height: 10)
                    }
                }
                .accessibilityElement()
                .accessibilityLabel("\(left) of \(Planner.redesignsPerWeek) left")
            }
            .accessibilityIdentifier("paywall.redos")
            Divider()
            Link(destination: Backend.current.web.appending(path: "claude")) {
                HStack {
                    Image(systemName: "sparkle").foregroundStyle(Plate.current.mark)
                    Text("Plan from Claude").font(.body).foregroundStyle(Color.ink)
                    Spacer()
                    Text("Connect").font(.subheadline).foregroundStyle(Color.inkMuted)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.inkFaint)
                }
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .accessibilityIdentifier("paywall.connect")
        }
        .card()
    }

    private var coachNow: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Next step").font(.footnote.weight(.semibold)).foregroundStyle(Color.inkMuted).textCase(.uppercase)
            Text("Connect Claude with the same sign-in as this app, so Claude has your clients.").font(.body)
                .fixedSize(horizontal: false, vertical: true)
            Link(destination: Backend.current.web.appending(path: "claude")) { Text("Connect Claude") }
                .buttonStyle(.primary)
                .accessibilityIdentifier("paywall.connect")
        }
        .card()
    }

    @ViewBuilder private var manage: some View {
        if pro.inAppStore(plan) {
            Button("Manage Subscription") { managing = true }.buttonStyle(.secondary).accessibilityIdentifier("paywall.manage")
            Text("Apple's subscription sheet: change plan or cancel.").font(.footnote).foregroundStyle(Color.inkMuted)
                .frame(maxWidth: .infinity)
        } else if onWeb {
            // Bought on the web (Stripe): managed there.
            Link(destination: Backend.current.web.appending(path: "billing")) { Text("Manage on the Web") }
                .buttonStyle(.secondary)
                .accessibilityIdentifier("paywall.manage")
            Text("Bought on the web, so it is changed or cancelled there.").font(.footnote).foregroundStyle(Color.inkMuted)
                .frame(maxWidth: .infinity)
        }
    }

    // MARK: Doing

    private func load() async {
        loaded = false
        let found = (try? await Product.products(for: plan.products)) ?? []
        // Yearly first, as on the web.
        products = found.sorted { a, _ in a.id == plan.yearly }
        if selected.isEmpty || !products.contains(where: { $0.id == selected }) { selected = plan.yearly }
        loaded = true
        // The prices first; whether the trial is still there can take the App Store a moment.
        #if DEBUG
        // `-trialEligible YES`: a new Apple Account's paywall, without asking an App Store with no one signed in
        // (the review screenshot, PaywallScreenshotUITests). `-trialEligible NO`: a lapsed lifter's.
        if UserDefaults.standard.object(forKey: "trialEligible") != nil {
            trialEligible = plan.hasTrial && UserDefaults.standard.bool(forKey: "trialEligible")
            eligibilityKnown = true
            return
        }
        #endif
        guard plan.hasTrial, let subscription = products.first?.subscription else { return }
        trialEligible = await subscription.isEligibleForIntroOffer
        pro.trialEligible = trialEligible
        eligibilityKnown = true
        if !trialEligible { ended = await Self.lastEnded(plan) }
    }

    /// Whether the subscription renews, and the reminder that's really scheduled, for the status page.
    private func loadStatus() async {
        reminder = plan == .lifter ? await Pro.scheduledReminder() : nil
        #if DEBUG
        // `-autoRenews NO`: auto-renew turned off in Settings, for PaywallStatesUITests.
        if UserDefaults.standard.object(forKey: "autoRenews") != nil {
            autoRenews = UserDefaults.standard.bool(forKey: "autoRenews")
            return
        }
        #endif
        autoRenews = await Self.willAutoRenew(entitlement?.productID)
    }

    /// From the subscription group's verified statuses: the one for this product's latest transaction.
    private static func willAutoRenew(_ productID: String?) async -> Bool? {
        guard let productID, let product = try? await Product.products(for: [productID]).first,
              let statuses = try? await product.subscription?.status else { return nil }
        for status in statuses {
            guard case .verified(let transaction) = status.transaction, transaction.productID == productID,
                  case .verified(let renewal) = status.renewalInfo else { continue }
            return renewal.willAutoRenew
        }
        return nil
    }

    /// When this Apple Account's last subscription to the plan ended, if it has.
    private static func lastEnded(_ plan: StoreProducts.Plan) async -> Date? {
        var latest: Date?
        for id in plan.products {
            if case .verified(let transaction)? = await StoreKit.Transaction.latest(for: id),
               let expires = transaction.expirationDate, expires < .now, expires > (latest ?? .distantPast) {
                latest = expires
            }
        }
        return latest
    }

    private func buy(_ product: Product) async {
        working = true
        message = nil
        defer { working = false }
        do {
            switch try await pro.buy(product, with: purchase) {
            case .bought: dismiss()
            case .pending: message = "Waiting for approval. \(plan.name) starts as soon as it's approved."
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
            if pro.has(plan) { dismiss() } else { message = "No \(plan.name) subscription to restore on this Apple Account." }
        } catch {
            message = error.localizedDescription
        }
    }

    // MARK: Words

    /// What the plan adds, as the web's Billing says it (web/src/billing.ts).
    nonisolated static func benefits(_ plan: StoreProducts.Plan) -> [(symbol: String, title: String, detail: String)] {
        switch plan {
        case .lifter:
            [("sparkles", "Plan or redo a week with AI",
              "Each week's sessions, sets and weights, planned from what you logged the week before. Not right? Redo it, up to \(1 + Planner.redesignsPerWeek) designs a week."),
             ("bubble.left.and.text.bubble.right", "Plan from Claude",
              "Connect Claude to plan and change your training and review your week.")]
        case .coach:
            [("person.2", "Your whole roster in Claude",
              "Claude can program and review every client's training through the Barbrabell connector."),
             ("checkmark", "Weeks you check first",
              "Ask Claude for a client's next week; nothing changes until you agree to it.")]
        }
    }

    nonisolated static func stillFree(_ plan: StoreProducts.Plan) -> String {
        plan == .lifter
            ? "Without it, your program's weeks are still planned for you, and logging and progress stay free."
            : "Coaching in the app and on the web stays free, with any number of clients."
    }

    /// "$39.99/year".
    static func price(_ product: Product) -> String {
        guard let period = product.subscription?.subscriptionPeriod else { return product.displayPrice }
        return "\(product.displayPrice)/\(unit(period.unit, value: period.value))"
    }

    nonisolated static func unit(_ unit: Product.SubscriptionPeriod.Unit, value: Int) -> String {
        let name = switch unit {
        case .day: "day"
        case .week: "week"
        case .month: "month"
        case .year: "year"
        @unknown default: "period"
        }
        return value == 1 ? name : "\(value) \(name)s"
    }

    /// "2 weeks", "14 days".
    nonisolated static func length(_ period: Product.SubscriptionPeriod) -> String { length(value: period.value, unit: period.unit) }
    nonisolated static func length(value: Int, unit: Product.SubscriptionPeriod.Unit) -> String {
        value == 1 ? "1 \(Self.unit(unit, value: 1))" : Self.unit(unit, value: value)
    }

    /// "2-week", as in "the 2-week free trial".
    nonisolated static func adjective(value: Int, unit: Product.SubscriptionPeriod.Unit) -> String {
        "\(value)-\(Self.unit(unit, value: 1))"
    }

    nonisolated static func days(_ period: Product.SubscriptionPeriod) -> Int { days(value: period.value, unit: period.unit) }
    nonisolated static func days(value: Int, unit: Product.SubscriptionPeriod.Unit) -> Int {
        switch unit {
        case .day: value
        case .week: value * 7
        case .month: value * 30
        case .year: value * 365
        @unknown default: StoreProducts.trialDays
        }
    }

    /// TKL-442: Lifter Pro stays $39.99/yr; the paywall leads with what Hevy's bundled trainer doesn't do.
    nonisolated static let lifterHeadline = "A week designed around how last week went."
    nonisolated static let lifterSubhead = "Built from what you logged, your goal and your gym, with the why behind every change. Works in Claude too."

    // The approved Lifter Pro copy (.git/paywall-copy.md), built only here so tests can pin it.
    nonisolated static func lifterTrialButton(days: Int?) -> String {
        days.map { "Start \($0)-day free trial" } ?? "Subscribe"
    }

    nonisolated static func lifterYearlyLine(year: String, perMonth: String, trial: Bool) -> String {
        trial ? "\(year)/yr after (about \(perMonth)/mo)" : "\(year)/yr (about \(perMonth)/mo)"
    }

    nonisolated static func lifterMonthlyLine(month: String) -> String { "Monthly, \(month)/mo" }

    nonisolated static func lifterRenewalTerms(year: String, month: String, trialDays: Int?) -> String {
        let prices = "Lifter Pro is \(year)/year, or \(month)/month on the monthly plan."
        let start = trialDays.map { "After the \($0)-day free trial, \(prices)" } ?? prices
        return "\(start) It renews automatically until cancelled; cancel at least 24 hours before renewal in Settings › Apple Account › Subscriptions. Payment is charged to your Apple Account."
    }

    /// Auto-renewal said plainly, as App Review asks (guideline 3.1.2).
    nonisolated static func renewalTerms(plan: StoreProducts.Plan, price: String, trial: String?) -> String {
        let start = trial.map { "After the \($0) free trial, \(plan.name) is \(price)." } ?? "\(plan.name) is \(price)."
        return "\(start) It renews automatically until cancelled; cancel at least 24 hours before renewal in Settings › Apple Account › Subscriptions. Payment is charged to your Apple Account."
    }

    /// What happens on each day of the free trial.
    nonisolated static func timeline(trialDays: Int, plan: String = "Lifter Pro", price: String = "the plan's price") -> [(day: String, what: String)] {
        [("Today", "Your next week is designed around how this one went."),
         ("Day \(trialDays - 2)", "A reminder that the trial is ending."),
         ("Day \(trialDays)", "\(plan) begins at \(price). Cancel at least 24 hours before, in Settings.")]
    }
}
