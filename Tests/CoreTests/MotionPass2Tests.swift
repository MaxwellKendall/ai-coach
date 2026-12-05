import CoreGraphics
import Foundation
import Testing
@testable import AICoach

/// TKL-935: unit tests for motion pass 2's geometry, state rules and Reduce Motion fallbacks.
struct MotionPass2Tests {
    @Test func stripInkCircleFollowsPagingContinuouslyAndStretchesMidway() {
        let slot: CGFloat = 50
        let size: CGFloat = 36

        let atZero = TodayStripMotion.inkGeometry(fraction: 0, slotWidth: slot, circleSize: size, reduceMotion: false)
        #expect(abs(atZero.width - size) < 0.01)
        #expect(abs(atZero.centerX - 25) < 0.01)

        let mid = TodayStripMotion.inkGeometry(fraction: 0.5, slotWidth: slot, circleSize: size, reduceMotion: false)
        #expect(mid.width > size)
        #expect(abs(mid.centerX - 50) < 0.01)

        let atSix = TodayStripMotion.inkGeometry(fraction: 8.0, slotWidth: slot, circleSize: size, reduceMotion: false)
        #expect(abs(atSix.width - size) < 0.01)
        #expect(abs(atSix.centerX - (6 * slot + slot / 2)) < 0.01)
    }

    @Test func stripInkCircleSnapsWithoutStretchUnderReduceMotion() {
        let mid = TodayStripMotion.inkGeometry(fraction: 1.6, slotWidth: 50, circleSize: 36, reduceMotion: true)
        #expect(abs(mid.width - 36) < 0.01)
        #expect(abs(mid.centerX - 125) < 0.01)
    }

    @Test func movePreviewShiftsCollidingSessionsWithoutDoublingUp() {
        // Moving Monday (0) to Tuesday (1) leaves Wednesday (2) and Friday (4) untouched.
        let freeDay = MovePreview.shiftedSlots(from: 0, to: 1, planned: [0, 2, 4])
        #expect(freeDay == [0: 1, 2: 2, 4: 4])

        // Moving Monday (0) onto Wednesday (2) pushes Wednesday to Thursday (3).
        let collision = MovePreview.shiftedSlots(from: 0, to: 2, planned: [0, 2, 4])
        #expect(collision == [0: 2, 2: 3, 4: 4])

        // Moving Monday (0) onto Wednesday (2) when Wednesday and Thursday are planned cascades both.
        let cascade = MovePreview.shiftedSlots(from: 0, to: 2, planned: [0, 2, 3])
        #expect(cascade == [0: 2, 2: 3, 3: 4])
    }

    @Test func phaseBarsScrubAndInterpolateDeckSwipes() {
        #expect(PhaseBarMotion.barIndex(at: -10, width: 300, count: 12) == 0)
        #expect(PhaseBarMotion.barIndex(at: 0, width: 300, count: 12) == 0)
        #expect(PhaseBarMotion.barIndex(at: 150, width: 300, count: 12) == 6)
        #expect(PhaseBarMotion.barIndex(at: 350, width: 300, count: 12) == 11)

        // Dragging lifts the selected bar 4 pt.
        #expect(PhaseBarMotion.liftOffset(index: 3, selected: 3, scrubProgress: nil, dragging: true, reduceMotion: false) == -4)
        #expect(PhaseBarMotion.liftOffset(index: 2, selected: 3, scrubProgress: nil, dragging: true, reduceMotion: false) == 0)

        // Swiping the deck halfway from week 2 to week 3 splits lift and highlight between both bars.
        #expect(abs(PhaseBarMotion.liftOffset(index: 2, selected: 2, scrubProgress: 2.5, dragging: false, reduceMotion: false) - (-2)) < 0.01)
        #expect(abs(PhaseBarMotion.liftOffset(index: 3, selected: 2, scrubProgress: 2.5, dragging: false, reduceMotion: false) - (-2)) < 0.01)
        #expect(abs(PhaseBarMotion.highlightWeight(index: 2, selected: 2, scrubProgress: 2.5) - 0.5) < 0.01)
        #expect(abs(PhaseBarMotion.highlightWeight(index: 3, selected: 2, scrubProgress: 2.5) - 0.5) < 0.01)
        #expect(PhaseBarMotion.highlightWeight(index: 4, selected: 2, scrubProgress: 2.5) == 0)

        // Reduce Motion keeps every bar grounded.
        #expect(PhaseBarMotion.liftOffset(index: 3, selected: 3, scrubProgress: 3.4, dragging: true, reduceMotion: true) == 0)
    }

    @Test func programOfferNoteSplitsIntoRevealLines() {
        let multi = ProgramOfferMotion.noteLines("Twelve weeks to a 200 lb squat. Three days a week.\nTell me how week 1 feels.")
        #expect(multi.count == 3)
        #expect(multi[0] == "Twelve weeks to a 200 lb squat.")
        #expect(multi[1] == "Three days a week.")
        #expect(multi[2] == "Tell me how week 1 feels.")

        #expect(ProgramOfferMotion.noteLines("   ").isEmpty)
        #expect(ProgramOfferMotion.lineDelay(index: 2, reduceMotion: false) > 0)
        #expect(ProgramOfferMotion.lineDelay(index: 2, reduceMotion: true) == 0)
    }

    @Test func toastLifeDrainsLinearlyFromOneToZero() {
        #expect(ToastDrain.duration(hasUndo: false) == 3)
        #expect(ToastDrain.duration(hasUndo: true) == 6)
        #expect(ToastDrain.remaining(elapsed: 0, duration: 6) == 1)
        #expect(abs(ToastDrain.remaining(elapsed: 3, duration: 6) - 0.5) < 0.001)
        #expect(ToastDrain.remaining(elapsed: 8, duration: 6) == 0)
    }

    @Test func restDayMeshDriftsOverTimeAndFreezesUnderReduceMotion() {
        let a = RestDayMeshMotion.points(at: 0, reduceMotion: false)
        let b = RestDayMeshMotion.points(at: 2.5, reduceMotion: false)
        #expect(a.count == 9)
        #expect(b.count == 9)
        #expect(a != b)

        let rmA = RestDayMeshMotion.points(at: 0, reduceMotion: true)
        let rmB = RestDayMeshMotion.points(at: 2.5, reduceMotion: true)
        #expect(rmA == rmB)
    }

    @Test func estimatedMaxTrendNormalizesForLineDrawing() {
        #expect(EstimatedMaxChart.normalizedY(values: []).isEmpty)
        #expect(EstimatedMaxChart.normalizedY(values: [200]) == [0.5])
        let ys = EstimatedMaxChart.normalizedY(values: [180, 190, 200])
        #expect(ys.count == 3)
        #expect(ys[0] < ys[1] && ys[1] < ys[2])
        #expect(ys.allSatisfy { (0...1).contains($0) })
    }

    @Test func cascadeDelayStaggersAndZerosUnderReduceMotion() {
        #expect(abs(CascadeMotion.delay(index: 0, step: 0.04, lead: 0.1, reduceMotion: false) - 0.1) < 0.0001)
        #expect(abs(CascadeMotion.delay(index: 3, step: 0.04, lead: 0.1, reduceMotion: false) - 0.22) < 0.0001)
        #expect(CascadeMotion.delay(index: 3, step: 0.04, lead: 0.1, reduceMotion: true) == 0)
    }

    @Test func sessionListStableKeysPreserveIdentityAcrossReordersAndEdits() {
        let squat = SessionPlan.Block(movements: [SessionPlan.Movement(exercise: "back_squat", sets: [SessionPlan.PlannedSet(targets: [Measurement(metric: "reps", value: 5, unit: "reps")])])])
        let bench = SessionPlan.Block(movements: [SessionPlan.Movement(exercise: "bench_press", sets: [SessionPlan.PlannedSet(targets: [Measurement(metric: "reps", value: 5, unit: "reps")])])])
        let row = SessionPlan.Block(movements: [SessionPlan.Movement(exercise: "barbell_row", sets: [SessionPlan.PlannedSet(targets: [Measurement(metric: "reps", value: 8, unit: "reps")])])])

        let before = SessionListMotion.stableKeys(for: [squat, bench, row])
        let moved = SessionListMotion.stableKeys(for: [bench, squat, row])
        #expect(before[0] == moved[1])
        #expect(before[1] == moved[0])
        #expect(before[2] == moved[2])

        let removed = SessionListMotion.stableKeys(for: [squat, row])
        #expect(removed[0] == before[0])
        #expect(removed[1] == before[2])
    }
}
