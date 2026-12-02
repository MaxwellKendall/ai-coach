import Foundation
import Synchronization
import SwiftData
import Testing
@testable import AICoach

/// TKL-1170: "Redo this week with AI" asks what should change first; the redesign is told it, and the week remembers it.
@MainActor
struct RedoSteeringTests {
    private let container = try! AppSchema.container(inMemory: true)
    private let next = Calendar.current.date(byAdding: .day, value: 7, to: .now)!

    /// A complete profile and next week, designed once by the model.
    private func designed() async throws -> (ModelContext, Plan) {
        let context = container.mainContext
        try Seeder.seed(context)
        context.insert(Profile(age: 36, weightLb: 200))
        try context.save()
        let plan = try #require(try Planner.generate(weekOf: next, in: context))
        #expect(await Planner.design(weekOf: next, in: context, model: StubDesigner.week(of: next, in: context)))
        #expect(plan.designs == 1)
        return (context, plan)
    }

    @Test func theRequestCarriesTheSteeringTrimmed() async throws {
        let (context, _) = try await designed()
        let steered = try #require(Planner.designRequest(weekOf: next, in: context, steering: "  Shorter sessions \n"))
        #expect(steered.steering == "Shorter sessions")
        #expect(Planner.designRequest(weekOf: next, in: context)?.steering == nil)
        #expect(Planner.designRequest(weekOf: next, in: context, steering: "   ")?.steering == nil)
    }

    @Test func thePromptPutsTheSteeringAheadOfVariety() async throws {
        let (context, _) = try await designed()
        var request = try #require(Planner.designRequest(weekOf: next, in: context, steering: "My knee hurts"))
        request.differentFrom = request.outline
        let prompt = ProgramDesigner.prompt(request, settings: request.settings, light: false)
        let asked = try #require(prompt.range(of: "My knee hurts"))
        #expect(prompt.contains("What they asked to change this week"))
        // Asked last, after the version to differ from, so it's the freshest thing the model reads before the menu.
        let different = try #require(prompt.range(of: "Make it different from this version"))
        #expect(asked.lowerBound > different.lowerBound)
        #expect(!ProgramDesigner.prompt(try #require(Planner.designRequest(weekOf: next, in: context)),
                                        settings: request.settings, light: false).contains("What they asked to change"))
    }

    /// "My knee hurts" can't be held to a squat top set decided from last week, so a steered week isn't told any.
    @Test func aSteeredWeekIsNotHeldToDecidedTopSets() async throws {
        let (context, _) = try await designed()
        var request = try #require(Planner.designRequest(weekOf: next, in: context, steering: "My knee hurts"))
        request.progression = [Progression.Decision(exercise: "back-squat", step: .add, load: 185, reps: 5, estimatedMax: 215,
                                                    perHand: false, confidence: 1)]
        #expect(ProgramDesigner.decisions(request).isEmpty)
        #expect(!ProgramDesigner.prompt(request, settings: request.settings, light: false).contains("top sets this week, decided"))
        request.steering = nil
        #expect(ProgramDesigner.decisions(request).count == 1)
    }

    @Test func aRedoWithoutSteeringSendsNothingAndUsesNoRedo() async throws {
        let (context, plan) = try await designed()
        let stub = StubDesigner.week(of: next, in: context)
        let before = Set(plan.items.map(\.id))
        for steering in [nil, "", "  "] as [String?] {
            #expect(!(await Planner.designOnRequest(weekOf: next, in: context, model: stub, steering: steering)))
        }
        #expect(stub.calls.count.withLock { $0 } == 0)
        #expect(plan.designs == 1 && plan.steering == nil)
        #expect(Set(plan.items.map(\.id)) == before)
    }

    @Test func aSteeredRedoIsToldTheChangeAndTheWeekKeepsIt() async throws {
        let (context, plan) = try await designed()
        let stub = StubDesigner.week(of: next, in: context)
        #expect(await Planner.designOnRequest(weekOf: next, in: context, model: stub, steering: "Shorter sessions"))
        #expect(plan.designs == 2 && plan.steering == "Shorter sessions")
        #expect(stub.calls.prompts.withLock { $0 }.contains { $0.contains("Shorter sessions") })
        #expect(WeekRedo.redone(plan) == "Redone: shorter sessions")
    }

    @Test func theFirstPlanNeedsNoSteering() async throws {
        let context = container.mainContext
        try Seeder.seed(context)
        context.insert(Profile(age: 36, weightLb: 200))
        try context.save()
        #expect(await Planner.designOnRequest(weekOf: next, in: context, model: StubDesigner.week(of: next, in: context)))
        let plan = try #require(try Planner.plan(weekOf: next, in: context))
        #expect(plan.designs == 1 && plan.steering == nil && WeekRedo.redone(plan) == nil)
    }

    // MARK: The sheet

    @Test func theSheetOffersSixReasonsAndRedesignsOnlyWithOne() {
        var ask = WeekRedo.Ask()
        #expect(WeekRedo.reasons == ["Shorter sessions", "Easier", "Harder", "Different exercises", "Something hurts",
                                     "Different equipment this week"])
        #expect(ask.steering == nil)
        ask.text = "   "
        #expect(ask.steering == nil)
        ask.pick("Shorter sessions")
        #expect(ask.text == "Shorter sessions" && ask.steering == "Shorter sessions")
        ask.text += ", 40 minutes"
        #expect(ask.steering == "Shorter sessions, 40 minutes")
        ask.pick("Something hurts")
        #expect(ask.text == "Something hurts" && ask.picked == "Something hurts")
    }

    /// The sheet counts redos as the card does: "2 redos left" on the card is "Uses 1 of 2 redos left" in the sheet.
    @Test func theSheetCountsRedosAsTheCardDoes() {
        #expect(WeekRedo.askLine(left: 2).hasSuffix("Uses 1 of 2 redos left."))
        #expect(WeekRedo.askLine(left: 1).hasSuffix("Uses 1 of 1 redo left."))
    }

    @Test func cancellingTheSheetLeavesTheWeekAlone() async throws {
        let (context, plan) = try await designed()
        let stub = StubDesigner.week(of: next, in: context)
        var ask = WeekRedo.Ask()
        ask.pick("Harder")
        // Cancel: the sheet closes without running; what it would have sent is never used.
        let outcome = WeekRedo.Ask.Outcome.cancelled
        if case .redesign(let steering) = outcome {
            _ = await Planner.designOnRequest(weekOf: next, in: context, model: stub, steering: steering)
        }
        #expect(plan.designs == 1 && plan.steering == nil)
        #expect(stub.calls.count.withLock { $0 } == 0)
        #expect(WeekRedo.Ask.Outcome.redesign(ask.steering!) == .redesign("Harder"))
    }

    @Test func aLongSteeringIsShortenedOnTheCard() {
        let plan = Plan(weekContaining: .now)
        plan.designs = 2
        plan.steering = "Hotel gym this week, only a few dumbbells up to 50 lb and a bench, and my left knee is sore"
        let line = try! #require(WeekRedo.redone(plan))
        #expect(line.hasPrefix("Redone: hotel gym this week") && line.count <= 60 && line.hasSuffix("…"))
    }
}
