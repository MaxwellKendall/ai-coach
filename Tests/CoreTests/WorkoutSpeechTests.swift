import Foundation
import Testing
@testable import AICoach

/// TKL-274: workout mode's one mic, sorted by code: a set log, a swap, a set more or less, or a note.
struct WorkoutSpeechTests {
    let library = ["Bench Press", "Dumbbell Bench Press", "Dumbbell Shoulder Press", "Back Squat", "Romanian Deadlift"]

    func route(_ said: String, current: String? = "Bench Press") -> WorkoutSpeech.Route {
        WorkoutSpeech.route(said, current: current, library: library)
    }

    @Test func numbersAndHowTheSetWentAreALog() {
        #expect(route("eight at 185") == .log)
        #expect(route("last set was six") == .log)
        #expect(route("only got four") == .log)
        #expect(route("done") == .log)
    }

    @Test func aSwapNamesTheLongestLiftThatIsNotOnTheCard() {
        #expect(route("swap this for dumbbell bench press") == .swap(to: "Dumbbell Bench Press"))
        #expect(route("let's do romanian deadlifts instead") == .swap(to: "Romanian Deadlift"))
        #expect(route("switch bench press to dumbbell shoulder press") == .swap(to: "Dumbbell Shoulder Press"))
        // A swap with no lift the code can find is offered by hand.
        #expect(route("swap this for something easier") == .swapByHand)
    }

    @Test func aSetMoreOrLess() {
        #expect(route("add a set") == .addSet)
        #expect(route("one more set") == .addSet)
        #expect(route("give me another set") == .addSet)
        #expect(route("drop a set") == .dropSet)
        #expect(route("one less set") == .dropSet)
    }

    @Test func howItFeelsIsANoteFromAnyCard() {
        #expect(route("my shoulder hurts") == .note)
        #expect(route("left knee feels tight") == .note)
        #expect(route("felt strong today") == .note)
        // A note that also says how the set went is still a log.
        #expect(route("only got six, my shoulder hurts") == .log)
    }

    @Test func theFinishCardTakesEverythingElseAsTheNote() {
        #expect(route("great session", current: nil) == .note)
        #expect(route("eight at 185", current: nil) == .note)
        #expect(route("add a set", current: nil) == .note)
    }
}

struct WorkoutDraftSetCountTests {
    func draft() -> WorkoutDraft {
        var draft = WorkoutDraft(session: "Push", plan: SessionPlan([]))
        draft.rows = [
            SetRow(exercise: "bench", block: 0, round: 0, metric: "reps", value: 5, loadMetric: "load_lb", load: 185, done: true),
            SetRow(exercise: "bench", block: 0, round: 1, metric: "reps", value: 5, loadMetric: "load_lb", load: 185),
            SetRow(exercise: "row", block: 1, round: 0, metric: "reps", value: 10, loadMetric: "load_lb", load: 60),
        ]
        return draft
    }

    @Test func addASetCopiesTheLastOneAtTheEndOfItsBlock() {
        var draft = draft()
        let index = draft.addSet(block: 0, exercise: "bench")
        #expect(index == 2)
        #expect(draft.rows.count == 4)
        #expect(draft.rows[2].exercise == "bench" && draft.rows[2].round == 2 && !draft.rows[2].done)
        #expect(draft.rows[2].load == 185 && draft.rows[2].value == 5)
        #expect(draft.rows[3].exercise == "row")
        #expect(draft.lines(block: 0).count == 3)
    }

    @Test func dropASetRemovesTheLastOneStillToDo() {
        var draft = draft()
        let dropped = draft.dropSet(block: 0, exercise: "bench")
        #expect(dropped)
        #expect(draft.rows.map(\.exercise) == ["bench", "row"])
        // Done sets are never dropped; nothing left to do means nothing changes.
        let droppedAgain = draft.dropSet(block: 0, exercise: "bench")
        #expect(!droppedAgain)
        #expect(draft.rows.count == 2)
    }
}
