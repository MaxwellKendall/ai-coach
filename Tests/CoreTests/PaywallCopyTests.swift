import Foundation
import Testing
@testable import AICoach

/// TKL-1099: the words of the one paywall system (TKL-1089's approved design), pinned so a layout change can't drift
/// them. Prices are passed in as the App Store formats them; nothing here invents a price.
struct PaywallCopyTests {
    // MARK: The plan picker

    @Test func theYearlySavingIsWorkedOutFromThePrices() {
        #expect(PaywallCopy.savings(yearly: Decimal(string: "39.99")!, monthly: Decimal(string: "5.99")!) == "Save 44%")
        #expect(PaywallCopy.savings(yearly: Decimal(string: "199")!, monthly: Decimal(string: "19.99")!) == "Save 17%")
        #expect(PaywallCopy.savings(yearly: 120, monthly: 10) == nil)
        #expect(PaywallCopy.savings(yearly: 120, monthly: nil) == nil)
    }

    @Test func eachOptionSaysWhatItCostsAMonthAndTheTrial() {
        #expect(PaywallCopy.optionLine(yearly: true, perMonth: "$3.33", trialDays: 14) == "14 days free, then about $3.33/month")
        #expect(PaywallCopy.optionLine(yearly: true, perMonth: "$16.58", trialDays: nil) == "About $16.58/month")
        #expect(PaywallCopy.optionLine(yearly: false, perMonth: nil, trialDays: 14) == "14 days free, then monthly")
        #expect(PaywallCopy.optionLine(yearly: false, perMonth: nil, trialDays: nil) == "Cancel any time")
    }

    // MARK: The bottom bar

    @Test func theButtonSaysTheTrialOrThePrice() {
        #expect(PaywallCopy.buyTitle(trialDays: 14, price: "$39.99", yearly: true, signedOut: false) == "Start 14-day free trial")
        // Not trial-eligible (lapsed): the price is on the button.
        #expect(PaywallCopy.buyTitle(trialDays: nil, price: "$39.99", yearly: true, signedOut: false) == "Subscribe · $39.99/yr")
        #expect(PaywallCopy.buyTitle(trialDays: nil, price: "$19.99", yearly: false, signedOut: false) == "Subscribe · $19.99/mo")
        #expect(PaywallCopy.buyTitle(trialDays: 14, price: "$39.99", yearly: true, signedOut: true) == "Sign In to Subscribe")
    }

    @Test func underTheButtonIsWhatHappensNext() {
        #expect(PaywallCopy.underButton(plan: .lifter, trialDays: 14, price: "$39.99", yearly: true, signedOut: false)
            == "Then $39.99/year. Cancel at least 24 hours before the trial ends.")
        #expect(PaywallCopy.underButton(plan: .coach, trialDays: nil, price: "$19.99", yearly: false, signedOut: false)
            == "Renews automatically. Cancel any time.")
        #expect(PaywallCopy.underButton(plan: .coach, trialDays: nil, price: "$19.99", yearly: false, signedOut: true)
            == "Sign in first, so Coach Pro is on your account: in the app, on the web and in Claude.")
    }

    // MARK: Lapsed

    @Test func aLapsedLifterIsWelcomedBackWithoutTheTrial() {
        #expect(PaywallCopy.welcomeBack == "Welcome back.")
        let said = PaywallCopy.lapsedSubhead(ended: "Nov 20")
        #expect(said.hasPrefix("Lifter Pro ended Nov 20."))
        #expect(!said.lowercased().contains("trial"))
        #expect(!PaywallCopy.lapsedSubhead(ended: nil).contains("ended"))
    }

    // MARK: With the plan

    @Test func aSubscribersStatusSaysWhenItEndsOrRenews() {
        #expect(PaywallCopy.status(.init(trialEnds: "Dec 11", reminder: "Dec 9", price: "$39.99/year", autoRenews: true))
            == "Free trial · ends Dec 11. Then $39.99/year. We remind you Dec 9.")
        #expect(PaywallCopy.status(.init(trialEnds: "Dec 11", price: "$39.99/year", autoRenews: true)) == "Free trial · ends Dec 11. Then $39.99/year.")
        #expect(PaywallCopy.status(.init(until: "Dec 27", price: "$19.99/month", autoRenews: true)) == "Renews Dec 27 at $19.99/month.")
        #expect(PaywallCopy.status(.init(web: true)) == "Bought on barbrabell.com.")
        #expect(PaywallCopy.status(.init(giftUntil: "Nov 27, 2027")) == "A gift, until Nov 27, 2027.")
        #expect(PaywallCopy.status(.init()) == "On your account.")
    }

    /// TKL-1099 verify: auto-renew off in Settings means no "Renews", no price as if it were due, no reminder.
    @Test func withAutoRenewOffNothingIsSaidToBeCharged() {
        let paid = PaywallCopy.status(.init(until: "Dec 27", price: "$19.99/month", autoRenews: false))
        #expect(paid == "Ends Dec 27. Auto-renew is off, so nothing more is charged.")
        let trial = PaywallCopy.status(.init(trialEnds: "Dec 11", reminder: "Dec 9", price: "$39.99/year", autoRenews: false))
        #expect(trial == "Free trial · ends Dec 11. Auto-renew is off, so nothing is charged.")
        for said in [paid, trial] {
            #expect(!said.contains("Renews"))
            #expect(!said.contains("$"))
            #expect(!said.contains("remind"))
        }
    }

    /// Renewal not known yet (the App Store hasn't answered): the date, and no claim about a charge.
    @Test func withRenewalUnknownOnlyTheDateIsSaid() {
        #expect(PaywallCopy.status(.init(until: "Dec 27", price: "$19.99/month")) == "Active until Dec 27.")
        #expect(PaywallCopy.status(.init(trialEnds: "Dec 11", price: "$39.99/year")) == "Free trial · ends Dec 11.")
    }

    /// TKL-1099 verify: the reminder is said only when it's scheduled (a declined permission schedules none).
    @Test func theReminderIsSaidOnlyWhenScheduled() {
        #expect(!PaywallCopy.status(.init(trialEnds: "Dec 11", reminder: nil, price: "$39.99/year", autoRenews: true)).contains("remind"))
    }

    /// TKL-1099 verify: every trial line gives Apple's deadline, 24 hours before the trial ends, as the terms do.
    @Test func theTrialCancelDeadlineIs24HoursBeforeItEnds() {
        let under = PaywallCopy.underButton(plan: .lifter, trialDays: 14, price: "$39.99", yearly: true, signedOut: false)
        let last = PaywallView.timeline(trialDays: 14, price: "$39.99/year").last?.what ?? ""
        for said in [under, last] {
            #expect(said.contains("24 hours before"), "\(said)")
            #expect(!said.contains("any time before"), "\(said)")
        }
    }

    @Test func redosLeftCountTheWeeksDesigns() {
        #expect(PaywallCopy.redosLeft(designs: 0) == Planner.redesignsPerWeek)
        #expect(PaywallCopy.redosLeft(designs: 1) == Planner.redesignsPerWeek)
        #expect(PaywallCopy.redosLeft(designs: 2) == Planner.redesignsPerWeek - 1)
        #expect(PaywallCopy.redosLeft(designs: 9) == 0)
    }

    // MARK: First launch

    @Test func freemiumsFirstLaunchSaysThePlanIsReady() {
        #expect(PaywallCopy.startHeadline(name: "Sam", freemium: true) == "Sam, your plan is ready.")
        #expect(PaywallCopy.startHeadline(name: "", freemium: true) == "Your plan is ready.")
        #expect(PaywallCopy.startFree == "Start with the free plan")
        // Hard mode keeps today's copy.
        #expect(PaywallCopy.startHeadline(name: "Sam", freemium: false) == "Sam, unlock your plan")
        #expect(PaywallCopy.startHeadline(name: "", freemium: false) == "Unlock your plan")
    }

    // MARK: Gifts and the offer bar: no coach plans the weeks any more

    @Test func aGiftIsLifterPro() {
        #expect(PaywallCopy.giftTitle == "Lifter Pro is yours")
        #expect(PaywallCopy.giftSuccess(until: "Nov 27, 2027")
            == "Until Nov 27, 2027. Nothing is charged after it; we remind you two weeks before it ends.")
        let reminder = PaywallCopy.giftReminder(until: "November 27")
        #expect(reminder.title == "Your gift of Lifter Pro ends in 2 weeks")
        #expect(reminder.body.contains("November 27"))
        #expect(!reminder.body.lowercased().contains("coach"))
    }

    @Test func theOfferBarDoesntSayACoachPlans() {
        #expect(!PaywallCopy.offerBarDetail.lowercased().contains("coach"))
        #expect(PaywallCopy.offerBarDetail.contains("Lifter Pro"))
    }

    @Test func lifterBenefitsAreTheApprovedTwo() {
        #expect(PaywallView.benefits(.lifter).map(\.title) == ["Plan or redo a week with AI", "Plan from Claude"])
    }
}
