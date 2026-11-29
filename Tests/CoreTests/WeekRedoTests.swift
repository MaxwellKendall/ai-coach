import Foundation
import FoundationModels
import SwiftData
import Testing
@testable import AICoach

/// TKL-846: the AI planning a week again on request, on this week's and next week's cards: what each card offers, its
/// words, and that a redesign of this week without a program keeps the days already logged.
@MainActor
struct WeekRedoTests {
    private let container = try! AppSchema.container(inMemory: true)

    private func plan(designs: Int, coached: Bool = false) -> Plan {
        let plan = Plan(weekContaining: .now)
        plan.designs = designs
        if coached {
            let item = PlannedActivity(kind: .workout, date: .now, adjustedReason: "From Sam")
            plan.items = [item]
        }
        return plan
    }

    @Test func aProLiftersWeekIsPlannedThenRedoneTwiceThenCapped() {
        #expect(WeekRedo.state(plan: nil, lifterPro: true, offered: true) == .plan)
        #expect(WeekRedo.state(plan: plan(designs: 0), lifterPro: true, offered: true) == .plan)
        #expect(WeekRedo.state(plan: plan(designs: 1), lifterPro: true, offered: true) == .redo(left: 2))
        #expect(WeekRedo.state(plan: plan(designs: 2), lifterPro: true, offered: true) == .redo(left: 1))
        #expect(WeekRedo.state(plan: plan(designs: 3), lifterPro: true, offered: true) == .capped)
        #expect(WeekRedo.state(plan: plan(designs: 1), lifterPro: true, offered: true, designing: true) == .designing)
    }

    @Test func aFreeLifterIsSoldLifterProAndACoachsWeekOffersNothing() {
        #expect(WeekRedo.state(plan: plan(designs: 0), lifterPro: false, offered: true) == .upsell(designed: false))
        #expect(WeekRedo.state(plan: plan(designs: 3), lifterPro: false, offered: true) == .upsell(designed: true))
        #expect(WeekRedo.state(plan: plan(designs: 1), lifterPro: true, offered: false) == .hidden)
        #expect(WeekRedo.state(plan: plan(designs: 0, coached: true), lifterPro: true, offered: true) == .hidden)
        #expect(WeekRedo.state(plan: plan(designs: 0, coached: true), lifterPro: false, offered: true) == .hidden)
    }

    // MARK: Which week the paid action plans (verify, 2026-11-24)

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: year, month: month, day: day))!
    }

    /// The card's own week decides, so a card can only plan the week it shows.
    @Test func aCardPlansOnlyTheWeekItShows() {
        let today = day(2026, 11, 24)
        let thisWeek = Week.start(of: today)
        let nextWeek = Calendar.current.date(byAdding: .day, value: 7, to: thisWeek)!
        let lastWeek = Calendar.current.date(byAdding: .day, value: -7, to: thisWeek)!
        let fortnight = Calendar.current.date(byAdding: .day, value: 14, to: thisWeek)!

        #expect(WeekRedo.target(cardWeek: thisWeek, now: today) == .thisWeek)
        #expect(WeekRedo.target(cardWeek: nextWeek, now: today) == .nextWeek)
        #expect(WeekRedo.target(cardWeek: lastWeek, now: today) == nil)
        #expect(WeekRedo.target(cardWeek: fortnight, now: today) == nil)
    }

    /// The bug this replaces: a four-week program whose last week ran Nov 15-21. On Nov 24 the program deck clamps
    /// the current index to that final week, so its card is labelled "This week" while its Sunday is in the past.
    /// Planning it spent one of the three paid redos on a week that was over, and the real week got nothing.
    @Test func aFinishedProgramsLastCardPlansNothing() {
        let afterTheProgram = day(2026, 11, 24)
        let finalProgramWeek = Week.start(of: day(2026, 11, 17))

        #expect(WeekRedo.target(cardWeek: finalProgramWeek, now: afterTheProgram) == nil)
        // While that week really is the current one, the same card does plan it.
        #expect(WeekRedo.target(cardWeek: finalProgramWeek, now: day(2026, 11, 17)) == .thisWeek)
    }

    /// Any day of the week picks the same week, including its first and last day.
    @Test func everyDayOfTheWeekPicksThatWeek() {
        let thisWeek = Week.start(of: day(2026, 11, 24))
        for offset in 0...6 {
            let within = Calendar.current.date(byAdding: .day, value: offset, to: thisWeek)!
            #expect(WeekRedo.target(cardWeek: thisWeek, now: within) == .thisWeek)
        }
    }

    /// TKL-1100 (TKL-1089 design): one AI row in the card. Its title, what it uses or what's left, and on the right a
    /// Lifter Pro pill for a free lifter or the week's designs left as dots for Lifter Pro.
    @Test func theCardsWords() {
        let uses = "From what you logged, your goal and your gym"
        #expect(WeekRedo.button(.plan, next: false) == "Plan this week with AI")
        #expect(WeekRedo.button(.plan, next: true) == "Plan next week with AI")
        #expect(WeekRedo.caption(.plan, next: false) == uses)
        #expect(WeekRedo.caption(.plan, next: true) == uses)
        #expect(WeekRedo.button(.redo(left: 2), next: false) == "Redo this week with AI")
        #expect(WeekRedo.button(.redo(left: 2), next: true) == "Redo next week with AI")
        #expect(WeekRedo.caption(.redo(left: 2), next: false) == "2 redos left · logged days stay")
        #expect(WeekRedo.caption(.redo(left: 1), next: true) == "1 redo left · logged days stay")
        #expect(WeekRedo.button(.capped, next: false) == nil)
        #expect(WeekRedo.caption(.capped, next: false)
                == "No redos left this week. Three AI designs a week is the most; this one stays as planned.")
        #expect(WeekRedo.caption(.capped, next: true)
                == "No redos left for next week. Three AI designs a week is the most; this one stays as planned.")
        #expect(WeekRedo.button(.upsell(designed: false), next: false) == "Plan this week with AI")
        #expect(WeekRedo.button(.upsell(designed: true), next: true) == "Redo next week with AI")
        #expect(WeekRedo.caption(.upsell(designed: false), next: false) == uses)
        #expect(WeekRedo.button(.designing, next: false) == nil)
        #expect(WeekRedo.caption(.designing, next: false) == "Designing this week from what you logged… days you’ve logged stay.")
        #expect(WeekRedo.caption(.designing, next: true) == "Designing next week from what you logged… days you’ve logged stay.")
        #expect(WeekRedo.failed == "Couldn’t redo the week. It’s as it was; no redo used.")
    }

    @Test func theRowsBadge() {
        #expect(WeekRedo.badge(.upsell(designed: false)) == .lifterPro)
        #expect(WeekRedo.badge(.upsell(designed: true)) == .lifterPro)
        #expect(WeekRedo.badge(.plan) == .left(3, of: 3))
        #expect(WeekRedo.badge(.redo(left: 2)) == .left(2, of: 3))
        #expect(WeekRedo.badge(.redo(left: 1)) == .left(1, of: 3))
        #expect(WeekRedo.badge(.capped) == nil)
        #expect(WeekRedo.badge(.designing) == nil)
        #expect(WeekRedo.badge(.hidden) == nil)
    }

    /// TKL-1100: Program with no program counts the goals over their chips, not one run-on line.
    @Test func goalsWithoutAProgramAreCounted() {
        #expect(NoProgramGoals.eyebrow(1) == "1 goal · no date yet")
        #expect(NoProgramGoals.eyebrow(6) == "6 goals · no date yet")
    }

    /// A lifter with no program: this week planned by code, designed, a day logged, then redone. The logged day keeps
    /// its sessions; the rest are the redesign's.
    @Test func redoingThisWeekWithoutAProgramKeepsTheLoggedDays() async throws {
        let context = container.mainContext
        try Seeder.seed(context)
        // Every day a training day, so today has a session whatever day it is.
        let profile = Profile(age: 36, weightLb: 200, trainingDays: Array(0...6))
        context.insert(profile)
        try context.save()
        #expect(profile.program == nil)
        let plan = try #require(try Planner.generate(weekOf: .now, in: context))
        #expect(await Planner.design(weekOf: .now, in: context, model: StubDesigner.week(of: .now, in: context), force: true))
        #expect(plan.designs == 1)
        let workouts = { plan.items.filter { $0.kind == .workout } }
        // Today logged; days before it stay as they were anyway, days after it are the redesign's.
        let today = Calendar.current.startOfDay(for: .now)
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: today)!
        context.insert(LogEntry(kind: .workout, timestamp: .now))
        try context.save()
        let logged = Set(workouts().filter { Calendar.current.isDate($0.date, inSameDayAs: today) }.map(\.id))
        #expect(!logged.isEmpty)
        let open = Set(workouts().filter { $0.date >= tomorrow }.map(\.id))

        #expect(await Planner.design(weekOf: .now, in: context, model: StubDesigner.week(of: .now, in: context), force: true))
        let ids = Set(workouts().map(\.id))
        #expect(logged.isSubset(of: ids))
        #expect(open.isDisjoint(with: ids))
        #expect(plan.designs == 2)
        #expect(WeekRedo.state(plan: plan, lifterPro: true, offered: true) == .redo(left: 1))
    }

    /// The model can't answer: the week stays, and no redo is used.
    @Test func aRedoTheModelCantDoLeavesTheWeekAndTheCount() async throws {
        let context = container.mainContext
        try Seeder.seed(context)
        context.insert(Profile(age: 36, weightLb: 200))
        try context.save()
        let plan = try #require(try Planner.generate(weekOf: .now, in: context))
        #expect(await Planner.design(weekOf: .now, in: context, model: StubDesigner.week(of: .now, in: context), force: true))
        let before = Set(plan.items.map(\.id))
        #expect(!(await Planner.design(weekOf: .now, in: context, model: Unavailable(), force: true)))
        #expect(Set(plan.items.map(\.id)) == before)
        #expect(plan.designs == 1)
    }

    /// [verify] round 1: a week with no plan, planned with AI. When the model can't, the week has no plan again, as it
    /// was; when it can, the week is the model's.
    @Test func planningAnEmptyWeekTheModelCantDoLeavesItEmpty() async throws {
        let context = container.mainContext
        try Seeder.seed(context)
        context.insert(Profile(age: 36, weightLb: 200))
        try context.save()
        let next = Calendar.current.date(byAdding: .day, value: 7, to: Week.start(of: .now))!
        #expect(try Planner.plan(weekOf: next, in: context) == nil)
        #expect(!(await Planner.designOnRequest(weekOf: next, in: context, model: Unavailable())))
        #expect(try Planner.plan(weekOf: next, in: context) == nil)
        #expect(!(await Planner.designOnRequest(weekOf: next, in: context, model: Failing())))
        #expect(try Planner.plan(weekOf: next, in: context) == nil)
        #expect(await Planner.designOnRequest(weekOf: next, in: context, model: StubDesigner.week(of: next, in: context)))
        let plan = try #require(try Planner.plan(weekOf: next, in: context))
        #expect(plan.designs == 1)
        #expect(plan.items.contains { $0.kind == .workout })
    }

    /// [verify] round 1: a saved week with no sessions in it, planned with AI, that the model can't do: the same plan,
    /// rows and marks as before.
    @Test func planningAWorkoutlessWeekTheModelCantDoLeavesItAsItWas() async throws {
        let context = container.mainContext
        try Seeder.seed(context)
        context.insert(Profile(age: 36, weightLb: 200))
        let next = Calendar.current.date(byAdding: .day, value: 7, to: Week.start(of: .now))!
        let empty = Plan(weekContaining: next)
        empty.items = [PlannedActivity(kind: .cook, date: next, slot: "Cook")]
        context.insert(empty)
        try context.save()
        let items = Set(empty.items.map(\.id))
        for model in [Unavailable(), Failing()] as [any AIModel] {
            #expect(!(await Planner.designOnRequest(weekOf: next, in: context, model: model)))
            let plan = try #require(try Planner.plan(weekOf: next, in: context))
            #expect(plan.id == empty.id)
            #expect(Set(plan.items.map(\.id)) == items)
            #expect(plan.designedBy == nil)
            #expect(plan.designs == 0)
        }
    }

    /// [verify] round 1: a day logged while the model is still designing keeps its sessions when the week lands.
    @Test func aDayLoggedWhileTheModelWorksKeepsItsSessions() async throws {
        let context = container.mainContext
        try Seeder.seed(context)
        context.insert(Profile(age: 36, weightLb: 200, trainingDays: Array(0...6)))
        try context.save()
        let plan = try #require(try Planner.generate(weekOf: .now, in: context))
        #expect(await Planner.design(weekOf: .now, in: context, model: StubDesigner.week(of: .now, in: context), force: true))
        let today = Calendar.current.startOfDay(for: .now)
        let logged = Set(plan.items.filter { $0.kind == .workout && Calendar.current.isDate($0.date, inSameDayAs: today) }.map(\.id))
        #expect(!logged.isEmpty)
        let container = container
        let model = Midway(inner: StubDesigner.week(of: .now, in: context)) {
            container.mainContext.insert(LogEntry(kind: .workout, timestamp: .now))
            try? container.mainContext.save()
        }
        #expect(await Planner.design(weekOf: .now, in: context, model: model, force: true))
        #expect(plan.designs == 2)
        #expect(logged.isSubset(of: Set(plan.items.map(\.id))))
    }

    /// Available, but every answer fails, as a model that times out would.
    struct Failing: AIModel {
        var name: String { "failing" }
        var isAvailable: Bool { true }
        func session(tools: [any Tool], instructions: String) -> any AISession { Session() }
        struct Session: AISession {
            func respond(to prompt: String) async throws -> String { throw AIFailure.other }
            func respond<Content: Generable>(to prompt: String, generating type: Content.Type) async throws -> Content {
                throw AIFailure.other
            }
        }
    }

    /// The stub's answers, after `midway` runs on the main actor, as a lifter logging while the model works.
    struct Midway: AIModel {
        let inner: StubDesigner
        let midway: @MainActor @Sendable () -> Void
        var name: String { "stub" }
        var isAvailable: Bool { true }
        func session(tools: [any Tool], instructions: String) -> any AISession {
            Session(inner: inner.session(tools: tools, instructions: instructions), midway: midway)
        }
        struct Session: AISession {
            let inner: any AISession
            let midway: @MainActor @Sendable () -> Void
            func respond(to prompt: String) async throws -> String { try await inner.respond(to: prompt) }
            func respond<Content: Generable>(to prompt: String, generating type: Content.Type) async throws -> Content {
                await midway()
                return try await inner.respond(to: prompt, generating: type)
            }
        }
    }

    struct Unavailable: AIModel {
        var name: String { "none" }
        var isAvailable: Bool { false }
        func session(tools: [any Tool], instructions: String) -> any AISession { fatalError("never asked") }
    }
}
