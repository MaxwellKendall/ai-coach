import Foundation
import Testing
@testable import AICoach

/// TKL-1100 (TKL-1089 coach design): the roster in two sections with Coach Pro at its foot, no tab bar for a lone tab,
/// and the client screen's day-naming actions and Claude row.
@MainActor
struct CoachScreensTests {
    private func client(_ name: String, flags: [Triage.Flag] = []) -> Roster.Client {
        Roster.Client(person: Cloud.Person(uid: name, name: name, since: ""), units: [:], comments: [],
                      week: Triage.Week(done: 0, planned: 0, lastSession: nil, flags: flags))
    }

    @Test func theRosterSplitsIntoNeedsYouAndOnTrack() {
        let sore = client("Mike", flags: [Triage.Flag(kind: .pain, text: "Knee’s sore", day: "2026-11-25")])
        let missed = client("Sara", flags: [Triage.Flag(kind: .missed, text: "Missed 2", day: nil)])
        let fine = client("Emma")
        let sections = Roster.sections([fine, missed, sore])
        #expect(sections.needsYou.map(\.name) == ["Mike", "Sara"])
        #expect(sections.onTrack.map(\.name) == ["Emma"])
    }

    @Test func coachProIsOfferedOnTheRosterOnlyToACoachWithoutIt() {
        let coach = AppMode(coach: true, trains: false)
        #expect(ClientsScreen.offersCoachPro(mode: coach, coachPro: false))
        #expect(!ClientsScreen.offersCoachPro(mode: coach, coachPro: true))
        #expect(!ClientsScreen.offersCoachPro(mode: AppMode(coach: false, trains: true), coachPro: false))
    }

    @Test func aLoneTabHasNoTabBar() {
        let coach = AppMode(coach: true, trains: false)
        #expect(coach.barTabs(groups: false, coach: false) == [.clients])
        #expect(!coach.showsTabBar(groups: false, coach: false))
        #expect(coach.showsTabBar(groups: false, coach: true))
        #expect(coach.showsTabBar(groups: true, coach: false))
        #expect(AppMode(coach: true, trains: true).showsTabBar(groups: false, coach: false))
        #expect(AppMode(coach: false, trains: true).barTabs(groups: true, coach: true) == [.today, .program, .progress, .groups, .coach])
    }

    @Test func theNoteCardsChangeActionNamesItsDay() throws {
        let today = SyncUnits.day(.now)
        let weekday = try #require(SyncUnits.date(ofKey: "plan#\(today)")).formatted(.dateTime.weekday(.wide))
        #expect(ClientScreen.changeTitle(today) == "Change \(weekday)’s session")
        // A fixed date: 2026-11-27 is a Friday.
        #expect(ClientScreen.changeTitle("2026-11-27") == "Change Friday’s session")
    }

    @Test func aRestDaySaysWhichDayHasNothing() {
        #expect(ClientScreen.restLine("2026-11-27") == "Nothing planned for Friday.")
    }

    @Test func theClaudeRowNamesTheClientAndOpensClaude() throws {
        #expect(ClientScreen.claudeTitle("Mike") == "Plan Mike’s next week from Claude")
        let url = try #require(ClientScreen.claudeURL("Mike Torres"))
        #expect(url.host() == "claude.ai")
        #expect(url.absoluteString.contains("Mike%20Torres"))
    }
}
