import Foundation
import Testing
@testable import AICoach

/// FIT-437: who has Lifter Pro and who has Coach Pro, from the App Store, the server's plan and gifts.
struct EntitlementTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var later: Date { now.addingTimeInterval(30 * 86_400) }
    var earlier: Date { now.addingTimeInterval(-86_400) }

    private func access(_ store: [StoreEntitlement], lifter: Bool = false, coach: Bool = false, gift: Date? = nil) -> Access {
        Access.of(store: store, serverLifter: lifter, serverCoach: coach, giftUntil: gift, now: now)
    }

    @Test func theFourProductsAreTwoPlans() {
        #expect(StoreProducts.plan(of: "com.maxwellkendall.aicoach.pro.monthly") == .lifter)
        #expect(StoreProducts.plan(of: "com.maxwellkendall.aicoach.pro.yearly") == .lifter)
        #expect(StoreProducts.plan(of: "com.maxwellkendall.aicoach.coach.monthly") == .coach)
        #expect(StoreProducts.plan(of: "com.maxwellkendall.aicoach.coach.yearly") == .coach)
        #expect(StoreProducts.plan(of: "com.example.other") == nil)
        #expect(StoreProducts.all.count == 4)
    }

    /// The products match what `npm run release` sets up (appstore/subscriptions.json) and the StoreKit config.
    @Test func theProductsMatchSubscriptionsJSONAndTheStoreKitConfig() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let json = try String(contentsOf: root.appending(path: "appstore/subscriptions.json"), encoding: .utf8)
        let storekit = try String(contentsOf: root.appending(path: "AICoach.storekit"), encoding: .utf8)
        for id in StoreProducts.all {
            #expect(json.contains("\"\(id)\""))
            #expect(storekit.contains("\"\(id)\""))
        }
    }

    /// TKL-1263: Coach Pro entails Lifter Pro. Wherever Lifter Pro is asked for, holding Coach Pro answers yes;
    /// never the other way round, and the Lifter Pro subscription of its own stays its own (`lifterInStore`, the trial).
    @Test func coachProEntailsLifterPro() {
        let coach = access([StoreEntitlement(productID: StoreProducts.coachMonthly, expires: later)])
        #expect(coach.coach && coach.lifter)
        #expect(coach.lifterViaCoach)
        #expect(!coach.lifterInStore)
        #expect(coach.trialEnds == nil)

        let lifter = access([StoreEntitlement(productID: StoreProducts.lifterYearly, expires: later)])
        #expect(lifter.lifter && !lifter.coach)
        #expect(lifter.lifterInStore && !lifter.lifterViaCoach)

        // Bought separately: Lifter Pro is its own, not by way of Coach Pro.
        let both = access([StoreEntitlement(productID: StoreProducts.lifterMonthly, expires: later),
                           StoreEntitlement(productID: StoreProducts.coachYearly, expires: later)])
        #expect(both.lifter && both.coach && !both.lifterViaCoach)
        #expect(access([]) == Access())
    }

    @Test func aTrialIsLifterProUntilItEnds() {
        let trial = access([StoreEntitlement(productID: StoreProducts.lifterYearly, expires: later, trial: true)])
        #expect(trial.lifter)
        #expect(trial.trialEnds == later)
        let paid = access([StoreEntitlement(productID: StoreProducts.lifterYearly, expires: later)])
        #expect(paid.trialEnds == nil)
    }

    @Test func anExpiredOrRevokedSubscriptionIsNotPro() {
        #expect(!access([StoreEntitlement(productID: StoreProducts.lifterMonthly, expires: earlier)]).lifter)
        #expect(!access([StoreEntitlement(productID: StoreProducts.coachMonthly, expires: earlier)]).coach)
        #expect(!access([StoreEntitlement(productID: StoreProducts.lifterMonthly, expires: later, revoked: true)]).lifter)
        #expect(!access([StoreEntitlement(productID: StoreProducts.coachYearly, expires: later, revoked: true)]).coach)
        // An expired trial says nothing about when a trial ends.
        #expect(access([StoreEntitlement(productID: StoreProducts.lifterYearly, expires: earlier, trial: true)]).trialEnds == nil)
    }

    /// The server's plan is either store's: Stripe on the web, or the App Store on another device or Apple Account.
    /// TKL-1263: its coach plan brings Lifter Pro with it, as the App Store's Coach Pro does.
    @Test func theServersPlanIsEitherStores() {
        let web = access([], lifter: true)
        #expect(web.lifter && !web.coach && !web.lifterInStore)
        let coach = access([], coach: true)
        #expect(coach.coach && coach.lifter && coach.lifterViaCoach)
        #expect(!coach.lifterInStore)
    }

    /// FIT-122: a gift is Lifter Pro while it lasts, never Coach Pro.
    @Test func aGiftIsLifterProUntilItEnds() {
        let gift = access([], gift: later)
        #expect(gift.lifter && !gift.coach)
        #expect(!access([], gift: earlier).lifter)
    }

    @Test func theServersCoachPlanIsKeptAcrossLaunches() async {
        await MainActor.run {
            let pro = Pro()
            let before = pro.serverCoachPro
            defer { pro.setServerPlan(.coach, before, source: nil) }
            pro.setServerPlan(.coach, true, source: "stripe")
            #expect(Pro().serverCoachPro)
            #expect(pro.sources[.coach] == "stripe")
            #expect(!pro.inAppStore(.coach))
            pro.setServerPlan(.coach, true, source: "appstore")
            #expect(pro.inAppStore(.coach))
            pro.setServerPlan(.coach, false, source: "appstore")
            #expect(pro.sources[.coach] == nil)
        }
    }

    // MARK: The paywall's words

    @Test func thePaywallSaysHowItRenews() {
        let terms = PaywallView.renewalTerms(plan: .lifter, price: "$39.99/year", trial: PaywallView.adjective(value: 2, unit: .week))
        #expect(terms.hasPrefix("After the 2-week free trial, Lifter Pro is $39.99/year."))
        #expect(terms.contains("renews automatically until cancelled"))
        #expect(terms.contains("24 hours before renewal"))
        let coach = PaywallView.renewalTerms(plan: .coach, price: "$19.99/month", trial: nil)
        #expect(coach.hasPrefix("Coach Pro is $19.99/month."))
    }

    @Test func periodsAreSaidInWords() {
        #expect(PaywallView.unit(.month, value: 1) == "month")
        #expect(PaywallView.unit(.year, value: 1) == "year")
        #expect(PaywallView.length(value: 2, unit: .week) == "2 weeks")
        #expect(PaywallView.length(value: 1, unit: .month) == "1 month")
        #expect(PaywallView.days(value: 2, unit: .week) == StoreProducts.trialDays)
    }

    /// TKL-1263: with Lifter Pro only by way of Coach Pro, the paywall says so instead of selling it a second time.
    @Test func theLifterPaywallSaysWhenCoachProIncludesIt() {
        let viaCoach = access([StoreEntitlement(productID: StoreProducts.coachYearly, expires: later)])
        #expect(PaywallView.includedNote(.lifter, access: viaCoach) == "Coach Pro includes Lifter Pro.")
        #expect(PaywallView.includedNote(.coach, access: viaCoach) == nil)
        let own = access([StoreEntitlement(productID: StoreProducts.lifterYearly, expires: later)])
        #expect(PaywallView.includedNote(.lifter, access: own) == nil)
        #expect(PaywallView.includedNote(.lifter, access: access([], gift: later)) == nil)
    }

    /// No invented numbers: each plan says what it adds, and what stays free.
    @Test func eachPlanSaysWhatItAdds() {
        #expect(!PaywallView.benefits(.lifter).isEmpty)
        #expect(!PaywallView.benefits(.coach).isEmpty)
        #expect(PaywallView.stillFree(.coach).contains("free"))
        #expect(PaywallView.stillFree(.lifter).contains("free"))
    }

    /// TKL-442: Lifter Pro stays $39.99/yr and leads with the week designed around how last week went, with the why.
    @Test func lifterPaywallLeadsWithTheDesignedWeek() {
        #expect(PaywallView.lifterHeadline == "A week designed around how last week went.")
        #expect(PaywallView.lifterSubhead.contains("why"))
        #expect(PaywallView.benefits(.lifter).first?.title == "A week designed around how last week went")
        #expect(!PaywallView.lifterHeadline.contains("$"))
    }

    /// FIT-437: the approved Lifter Pro paywall copy (.git/paywall-copy.md), word for word.
    @Test func lifterPaywallSaysTheApprovedCopy() {
        #expect(PaywallView.lifterTrialButton(days: 14) == "Start 14-day free trial")
        #expect(PaywallView.lifterTrialButton(days: nil) == "Subscribe")
        #expect(PaywallView.lifterYearlyLine(year: "$39.99", perMonth: "$3.33", trial: true) == "$39.99/yr after (about $3.33/mo)")
        #expect(PaywallView.lifterYearlyLine(year: "$39.99", perMonth: "$3.33", trial: false) == "$39.99/yr (about $3.33/mo)")
        #expect(PaywallView.lifterMonthlyLine(month: "$5.99") == "Monthly, $5.99/mo")
        let terms = PaywallView.lifterRenewalTerms(year: "$39.99", month: "$5.99", trialDays: 14)
        for part in ["renews automatically", "$39.99/year", "$5.99/month", "14-day free trial"] { #expect(terms.contains(part)) }
        #expect(!PaywallView.lifterRenewalTerms(year: "$39.99", month: "$5.99", trialDays: nil).contains("free trial"))
        let perMonth = (Decimal(string: "39.99")! / 12).formatted(.currency(code: "USD").locale(Locale(identifier: "en_US")))
        #expect(perMonth == "$3.33")
        #expect(StoreProducts.lifterYearly == "com.maxwellkendall.aicoach.pro.yearly")
        #expect(StoreProducts.lifterMonthly == "com.maxwellkendall.aicoach.pro.monthly")
    }
}
