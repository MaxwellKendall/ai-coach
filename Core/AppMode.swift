import SwiftUI

/// The app's tabs (FIT-64). The coach sits in the slot iOS 26 keeps for Search.
enum AppTab: Hashable {
    case clients, today, program, progress, groups, coach
}

/// FIT-445: who's using the app, decided in one place: a coach, a coached client, or a lifter on their own. The tab
/// bar, and so every coach-only screen, follows from it. Groups and the coach keep their own `Pilot` switches.
struct AppMode: Equatable, Sendable {
    /// Coach mode, for this account: the coach door ("Go to My Clients" or "Train on my own too", even for someone
    /// coached themselves), a real client found, or coach mode saved before FIT-445 that `keepsSavedCoaching` kept.
    var coach: Bool
    /// FIT-381: a program of their own, anything planned, or a coach of their own.
    var trains: Bool
    /// A coach of their own (FIT-130).
    var coached = false

    /// Whom `Cloud.myClients` found: coaching anyone but the server's sample client (FIT-240) makes a coach.
    static func coaches(_ clients: [Cloud.Person]) -> Bool { clients.contains { !$0.isSample } }

    /// Coach mode saved before FIT-445, when the launch's check counted the sample client the server makes for anyone
    /// with no clients, so it turned clients and solo lifters into coaches. It's kept for someone who really coaches
    /// (a real client or an invite out), or who doesn't train, as "Go to My Clients" leaves a coach; anyone who trains
    /// with only the sample client goes back to the athlete's tabs, and signing in again by the coach door brings it back.
    static func keepsSavedCoaching(clients: [Cloud.Person], invites: Int, trains: Bool) -> Bool {
        coaches(clients) || invites > 0 || !trains
    }

    /// In the tab bar's order. FIT-381: a coach who doesn't train sees Clients alone.
    var tabs: [AppTab] {
        (coach ? [.clients] : []) + (!coach || trains ? [.today, .program, .progress] : [])
    }

    /// TKL-1100: every tab in the bar, with Groups and the coach when they're on.
    func barTabs(groups: Bool, coach coachTab: Bool) -> [AppTab] {
        tabs + (groups ? [.groups] : []) + (coachTab ? [.coach] : [])
    }

    /// TKL-1100 (TKL-1089 design): a bar with one tab says nothing, so a coach who doesn't train gets Clients alone.
    func showsTabBar(groups: Bool, coach coachTab: Bool) -> Bool {
        barTabs(groups: groups, coach: coachTab).count > 1
    }

    /// FIT-437: whose paywall this person can reach. Lifter Pro is for whoever trains themselves, which is whoever has
    /// the athlete tabs (`tabs`) — never a coach's client, whose coach plans for them. TKL-1266: a coach who also
    /// trains is one of them. Coach Pro entails Lifter Pro (TKL-1263), so hiding it in coach mode left the dearer plan
    /// with less AI planning for its own training than the cheaper one; a coach who doesn't train has no Program to
    /// plan in, so nothing is offered there. Coach Pro only in coach mode.
    func offers(_ plan: StoreProducts.Plan) -> Bool {
        switch plan {
        case .lifter: !coached && (!coach || trains)
        case .coach: coach
        }
    }

    /// The tab to show when `selected` isn't in the bar any more; nil when it still is. The coach and groups tabs
    /// aren't this type's to hide.
    func replacing(_ selected: AppTab) -> AppTab? {
        guard selected != .coach, selected != .groups, !tabs.contains(selected) else { return nil }
        return tabs.first
    }
}

extension EnvironmentValues {
    /// FIT-437: RootView's mode, for the screens it presents (You's plans).
    @Entry var appMode = AppMode(coach: false, trains: false)
}
