import Foundation
import Testing
@testable import AICoach

/// TKL-1100 (TKL-1089 design): Progress's words and what each tab shows. One row of tabs (the goals are a deck, no
/// chip row over it), an untested goal that says so and offers the test, Wins without a counter, History's workouts
/// with their note and PR tag, and the weekly review's Lifter Pro row.
@MainActor
struct ProgressTabTests {
    private let calendar = Calendar.current
    private func day(_ offset: Int, hour: Int = 9) -> Date {
        calendar.date(byAdding: .hour, value: hour, to: calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: .now))!)!
    }

    @Test func theGoalDeckIsOnlyTheGoalsWithNoOverviewPage() {
        #expect(ProgramScreen.goalPages(goals: 0) == 0)
        #expect(ProgramScreen.goalPages(goals: 4) == 4)
    }

    @Test func anUntestedGoalSaysSoAndOffersTheTest() {
        let lift = GoalOption.all.first { $0.measure != .body && $0.measure != .time }!
        let words = GoalCard.untested(lift)
        #expect(words.status == "Not tested yet")
        #expect(words.line == "Do a test set and the line starts here.")
        #expect(words.action == "Test it")
        let body = GoalOption.all.first { $0.measure == .body }!
        #expect(GoalCard.untested(body).status == "No weigh-in yet")
        #expect(GoalCard.untested(body).action == "Log a weigh-in")
    }

    @Test func winsEmptyStateSaysWhatEarnsAWin() {
        #expect(WinsScreen.emptyText == "Personal bests, goal milestones and full weeks in a row land here, each with a card to share.")
    }

    @Test func aWorkoutsNoteIsQuotedByItsFirstLine() {
        #expect(HistoryScreen.quoted("Knee sore on squats.\nStopped at 3.") == "“Knee sore on squats.”")
        #expect(HistoryScreen.quoted("  \n") == nil)
    }

    @Test func aDayWithAPersonalBestIsTaggedPR() {
        let pr = WinItem(kind: .pr, date: day(-2, hour: 18), key: "pr:a", metric: "squat_1rm", unit: "lb", value: 200)
        let streak = WinItem(kind: .streak, date: day(-5), key: "streak:3", metric: "", unit: "", value: 3)
        let days = HistoryScreen.prDays([pr, streak])
        #expect(days == [calendar.startOfDay(for: day(-2))])
    }

    @Test func theWeeklyReviewsProRowNamesWhatYouGetAndThePlan() {
        #expect(WeeklyReviewScreen.proRow.title == "A written review of this week")
        #expect(WeeklyReviewScreen.proRow.detail == "What went well, what slipped, what next week changes")
        #expect(WeeklyReviewScreen.proRow.plan == "Lifter Pro")
    }
}
