import SwiftUI
import StoreKit

/// FIT-456, TKL-1174 (first launch v3, the TKL-1173 design): the one paywall at the end of the first launch. Their goal
/// card and the sentence from the real projection (`StartAnswers.goalLine`), then Lifter Pro yearly picked with the trial,
/// monthly the other choice. In hard mode there's no way past it but a purchase or a restore: no close button, no Not
/// Now (Restore purchases is in its place). In freemium (FIT-454's switch) Not Now still opens the free app.
/// TKL-1175: the prototype's look: the goal card counts up and draws to the date (flat at week 4), and a purchase here
/// ends on "Week 1 is ready." before the app.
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
    /// Bought here: the done screen, true when it started the trial.
    @State private var done: Bool?
    /// A purchase in flight, so the entitlement it brings doesn't skip the done screen.
    @State private var buying = false
    @Environment(\.colorScheme) private var scheme

    private let plan = StoreProducts.Plan.lifter
    private var yearly: Product? { products.first { $0.id == plan.yearly } }
    private var monthly: Product? { products.first { $0.id == plan.monthly } }
    private var product: Product? { products.first { $0.id == selected } }
    private var trialDays: Int? {
        guard trialEligible, let offer = product?.subscription?.introductoryOffer, offer.paymentMode == .freeTrial else { return nil }
        return PaywallView.days(offer.period)
    }

    var body: some View {
        Group {
            if let done { finished(done) } else { paywall }
        }
        .screenBackground()
        .task { await load() }
        // A restore (or a subscription from elsewhere) goes straight in; a purchase here says Week 1 is ready first.
        .onChange(of: pro.lifterPro || pro.coachPro, initial: true) { _, has in if has, !buying, done == nil { onDone() } }
    }

    /// TKL-1175: the prototype's paywall, top to bottom: their goal card, the one sentence, the plans, then the button,
    /// Restore purchases and the terms. It scrolls only when large text needs it.
    private var paywall: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let goal { StartGoalCard(goal: goal) }
                    headline.padding(.top, 18).padding(.bottom, 16)
                    plans
                    status
                    Spacer(minLength: 16)
                    bottom
                }
                .padding(.horizontal, 22)
                .padding(.top, 8)
                .padding(.bottom, 12)
                .frame(minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var headline: some View {
        Group {
            if let goal {
                Text("A plan that adapts until you hit \(Text(goal.phrase()).foregroundStyle(Plate.current.mark)), for under $1 a week.")
            } else {
                Text("A plan that adapts to how you actually lift, for under $1 a week.")
            }
        }
        .font(.display(22, weight: .bold, relativeTo: .title2)).tracking(-0.3)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityIdentifier("paywall.headline")
    }

    /// Yearly (picked, with the trial) and monthly. While the App Store answers they're the known prices, dimmed.
    private var plans: some View {
        VStack(spacing: 8) {
            option(yearly, isYearly: true)
            option(monthly, isYearly: false)
        }
        .opacity(loaded ? 1 : 0.4)
        .disabled(!loaded || products.isEmpty)
    }

    @ViewBuilder private var status: some View {
        if !loaded {
            Text("Getting App Store prices…").font(.footnote).foregroundStyle(Color.inkMuted).padding(.top, 4)
        } else if products.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Couldn’t reach the App Store. Your answers are saved.").accessibilityIdentifier("paywall.error")
                Button("Try again") { Task { await load() } }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Color.pain, in: .rect(cornerRadius: 10))
                    .accessibilityIdentifier("paywall.retry")
            }
            .font(.subheadline).foregroundStyle(Color.pain)
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.pain.opacity(0.1), in: .rect(cornerRadius: 16))
            .padding(.top, 12)
        } else if !trialEligible, yearly?.subscription?.introductoryOffer != nil {
            Text("This Apple Account has already had the free trial.").font(.footnote).foregroundStyle(Color.inkMuted).padding(.top, 4)
        }
        if let message {
            Text(message).font(.footnote).foregroundStyle(Color.pain).padding(.top, 8).accessibilityIdentifier("paywall.message")
        }
    }

    private var bottom: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { if let product { Task { await buy(product) } } } label: {
                Text(working ? "Confirm with the App Store…" : trialDays.map { "Try it free for \($0) days" } ?? "Subscribe")
            }
            .buttonStyle(.primary)
            .disabled(working || product == nil)
            .accessibilityIdentifier("paywall.buy")
            Button("Restore purchases") { Task { await restore() } }
                .font(.subheadline.weight(.medium)).foregroundStyle(Color.inkMuted)
                .frame(maxWidth: .infinity, minHeight: 44)
                .disabled(working)
                .accessibilityIdentifier("paywall.restore")
            // FIT-454: freemium's way past it, into the free app; hard mode has none.
            if Monetization.current == .freemium {
                Button("Not Now", action: onDone)
                    .font(.subheadline).foregroundStyle(Color.inkMuted)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityIdentifier("paywall.notNow")
            }
            Text(terms).font(.caption2).foregroundStyle(Color.inkFaint).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("paywall.terms.renewal")
            HStack(spacing: 4) {
                Link("Terms", destination: StoreProducts.terms).accessibilityIdentifier("paywall.terms")
                Text("·")
                Link("Privacy", destination: StoreProducts.privacy).accessibilityIdentifier("paywall.privacy")
            }
            .font(.caption2).foregroundStyle(Color.inkFaint).tint(Color.inkMuted)
            .frame(minHeight: 32)
        }
    }

    /// A plan as the prototype's row: its name and lines on the left, Best value on yearly, outlined when picked.
    private func option(_ product: Product?, isYearly: Bool) -> some View {
        let id = isYearly ? plan.yearly : plan.monthly
        let on = id == selected
        let price = product?.displayPrice ?? (isYearly ? StoreProducts.lifterYearlyFallback : StoreProducts.lifterMonthlyFallback)
        return Button { selected = id } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(isYearly ? "Yearly" : "Monthly").font(.body.weight(.bold)).foregroundStyle(Color.ink)
                    if isYearly, let days = yearlyTrialDays {
                        Text("\(days) days free, then \(price)/yr").font(.footnote).foregroundStyle(Color.inkMuted)
                            .accessibilityIdentifier("paywall.yearly.trial")
                        Text("We’ll remind you 2 days before it ends.").font(.caption).foregroundStyle(Color.inkMuted)
                    } else if isYearly {
                        Text(perWeek(product).map { "\(price)/yr (about \($0) a week)" } ?? "\(price)/yr")
                            .font(.footnote).foregroundStyle(Color.inkMuted)
                    } else {
                        Text("\(price)/mo").font(.footnote).foregroundStyle(Color.inkMuted)
                    }
                }
                Spacer(minLength: 8)
                if isYearly {
                    Text("Best value").font(.caption2.weight(.bold)).foregroundStyle(Plate.current.onAccent)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Plate.current.accent, in: .rect(cornerRadius: 7))
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 18).fill(scheme == .dark ? Color.fill : Color.surface)
                    .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.08), radius: 12, y: 6)
            }
            .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(on ? Plate.current.accent : .clear, lineWidth: 2) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(isYearly ? "paywall.yearly" : "paywall.monthly")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// "77¢" for $39.99 a year; nil when the price isn't known or a week costs a dollar or more.
    private func perWeek(_ product: Product?) -> String? {
        guard let product, product.priceFormatStyle.currencyCode == "USD" else { return nil }
        let cents = NSDecimalNumber(decimal: product.price / 52 * 100).doubleValue.rounded()
        return cents < 100 ? "\(Int(cents))¢" : nil
    }

    /// TKL-1175: after the purchase, Week 1 is ready; then the app.
    private func finished(_ trial: Bool) -> some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(spacing: 0) {
                Text("🏋️").font(.system(size: 56)).accessibilityHidden(true)
                Text(trial ? "Your trial has started." : "You’re in.").font(.display(30, weight: .heavy)).tracking(-0.6)
                    .multilineTextAlignment(.center).padding(.top, 10)
                    .accessibilityAddTraits(.isHeader)
                Text(trial ? "Week 1 is ready. Next week adapts to how it goes." : "Week 1 is ready.")
                    .font(.body).foregroundStyle(Color.inkMuted).multilineTextAlignment(.center).padding(.top, 8)
            }
            .padding(.horizontal, 22)
            Spacer()
            Button("Start week 1", action: onDone)
                .buttonStyle(.primary)
                .accessibilityIdentifier("start.done")
                .padding(.horizontal, 22).padding(.bottom, 8)
        }
    }

    private var terms: String {
        PaywallView.lifterRenewalTerms(year: yearly?.displayPrice ?? StoreProducts.lifterYearlyFallback,
                                       month: monthly?.displayPrice ?? StoreProducts.lifterMonthlyFallback, trialDays: trialDays)
    }

    /// The yearly plan's free trial, when this Apple Account can have it.
    private var yearlyTrialDays: Int? {
        guard trialEligible, let offer = yearly?.subscription?.introductoryOffer, offer.paymentMode == .freeTrial else { return nil }
        return PaywallView.days(offer.period)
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
        buying = true
        message = nil
        let trial = trialDays != nil
        defer { working = false; buying = false }
        do {
            switch try await pro.buy(product, with: purchase) {
            case .bought: done = trial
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

/// TKL-1175: their goal on the paywall. The number counts up from their max to the target while the line draws to the
/// date, going flat at week 4 ("week 4: missed reps, weight held", `Progression`'s hold), in at most 1.6 s. With
/// Reduce Motion it's at the end at once; a tap skips to the end.
struct StartGoalCard: View {
    let goal: StartAnswers.GoalLine

    var body: some View {
        let target = Int(goal.target.rounded())
        Played(id: "paywall.goal", shown: true, delays: [.milliseconds(150), .milliseconds(450), .milliseconds(750)],
               animation: { $0 == 0 ? .timingCurve(0.3, 0.7, 0.3, 1, duration: 1.2) : .easeOut(duration: 0.25) },
               label: "\(goal.lift), from \(Int(goal.from.rounded())) to \(target) \(goal.unit) by \(goal.dateText()). Week 4: missed reps, weight held") { step in
            VStack(alignment: .leading, spacing: 0) {
                StartEyebrow(goal.lift)
                CountingNumber(value: step >= 1 ? goal.target : goal.from) { "\(abs($0 - goal.target) < 0.01 ? target : Int(TrainingGenerator.roundTo5($0))) \(goal.unit)" }
                    .font(.display(36, weight: .heavy)).tracking(-1)
                Text("by \(Text(goal.dateText()).bold())").font(.subheadline).foregroundStyle(Color.inkMuted)
                chart(step).frame(height: 84).padding(.top, 6)
            }
            .padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardBackground()
        }
    }

    /// The prototype's chart, in its 300 × 96 box: the line, the held week, the end.
    private func chart(_ step: Int) -> some View {
        GeometryReader { proxy in
            let x = { (value: CGFloat) in proxy.size.width * value / 300 }
            let y = { (value: CGFloat) in proxy.size.height * value / 96 }
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Color.fill).frame(height: 1).offset(y: y(90))
                GoalPath().trim(from: 0, to: step >= 1 ? 1 : 0)
                    .stroke(Plate.current.accent, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                Circle().fill(Color.surface).overlay { Circle().strokeBorder(Color.warn, lineWidth: 3) }
                    .frame(width: 13, height: 13).position(x: x(122), y: y(66))
                    .opacity(step >= 2 ? 1 : 0)
                Text("week 4: missed reps, weight held").font(.system(size: 10)).foregroundStyle(Color.inkMuted)
                    .fixedSize().position(x: x(122), y: y(80))
                    .opacity(step >= 2 ? 1 : 0)
                Circle().fill(Plate.current.accent).frame(width: 14, height: 14).position(x: x(295), y: y(10))
                    .opacity(step >= 3 ? 1 : 0)
            }
        }
    }
}

/// The goal line: up week by week, flat across the held week, then on up to the date.
private struct GoalPath: Shape {
    func path(in rect: CGRect) -> Path {
        let points: [(CGFloat, CGFloat)] = [(5, 84), (52, 75), (99, 66), (146, 66), (193, 46), (240, 28), (295, 10)]
        var path = Path()
        for (index, point) in points.enumerated() {
            let p = CGPoint(x: rect.minX + rect.width * point.0 / 300, y: rect.minY + rect.height * point.1 / 96)
            if index == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        return path
    }
}
