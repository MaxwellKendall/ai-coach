import Foundation
import Testing
@testable import AICoach

/// FIT-304: the Dynamic Island's left side names the lift in a word, beside the set.
struct LiveActivityTests {
    @Test func liftInAWord() {
        #expect(WorkoutActivityAttributes.short("Back Squat") == "Squat")
        #expect(WorkoutActivityAttributes.short("Bench Press") == "Bench")
        #expect(WorkoutActivityAttributes.short("Deadlift") == "Deadlift")
        #expect(WorkoutActivityAttributes.short("Standing Military Press") == "Press")
        #expect(WorkoutActivityAttributes.short("Dumbbell Romanian Deadlift") == "RDL")
        #expect(WorkoutActivityAttributes.short("Pull-up") == "Pull-up")
    }

    @Test func restIntervalAndNextLinePopulateForMotion() {
        // TKL-934's countdown rings run from the rest's start; TKL-1023 keeps them under the approved island layout.
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let ends = start.addingTimeInterval(120)
        let state = WorkoutActivityAttributes.ContentState(
            title: "Back Squat",
            detail: "Set 2 of 3 · 170 lb × 5",
            step: "2/3",
            load: "170 lb",
            restStarted: start,
            restEnds: ends,
            progress: 0.33,
            lift: "Squat",
            set: "170×5",
            next: "Next: Squat 170×5",
            setsDone: 1,
            sets: 3,
            restTotal: 90
        )
        #expect(state.restStarts == start) // the real start wins over ends − total
        #expect(state.restEnds == ends)
        #expect(state.next == "Next: Squat 170×5")
        #expect(state.setsDone == 1 && state.sets == 3)
    }

    /// TKL-1023: the island's minimal view (the detached circle beside another app's activity) shows the set progress
    /// while lifting, the draining rest ring while resting, a bell once the rest is over, and a full ring when done.
    @Test func minimalFaceFollowsThePhase() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let ends = start.addingTimeInterval(90)
        #expect(LiveActivityMinimal.Face(.lifting, progress: 0.4) == .progress(0.4))
        #expect(LiveActivityMinimal.Face(.resting(starts: start, ends: ends), progress: 0.4) == .rest(starts: start, ends: ends))
        #expect(LiveActivityMinimal.Face(.restOver, progress: 0.4) == .restOver)
        #expect(LiveActivityMinimal.Face(.done, progress: 0.4) == .done)
    }
}
