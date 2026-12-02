import Foundation
import OSLog
import SwiftData

/// Builds a week's Plan from the profile, catalog and log history by running the domain generators,
/// and writes adjustments back. The generators decide; this only reads and writes the store.
@MainActor
enum Planner {
    /// FIT-74: the Mondays whose week the model is designing right now, for Today to say so.
    @Observable final class Designing {
        var weeks: Set<Date> = []
        /// FIT-424: planning failed and the last good week stands; Today says so once, then clears it.
        var trouble: String?
    }
    static let designing = Designing()

    /// FIT-74: the on-device model designs the week (ProgramDesigner), off the main thread; TrainingGenerator's week
    /// stands meanwhile, and when the model can't. Days done, pinned or past keep what they have. Once per week.
    /// What the designer is told about a week: the profile, catalog, history, goals, program week and last week's plan.
    /// TKL-1170: `steering`, what a redo was asked to change, trimmed; blank is none.
    static func designRequest(weekOf date: Date, in context: ModelContext, steering: String? = nil,
                              calendar: Calendar = .current) -> ProgramDesigner.Request? {
        let monday = Week.start(of: date, calendar: calendar)
        guard let profile = try? context.fetch(FetchDescriptor<Profile>()).first, profile.isComplete,
              let templates = try? context.fetch(FetchDescriptor<Template>()),
              let entries = try? context.fetch(FetchDescriptor<LogEntry>()) else { return nil }
        let history = loggedSets(entries, templates: templates)
        let names = Dictionary(templates.map { ($0.slug, $0.name) }, uniquingKeysWith: { first, _ in first })
        let active = ((try? context.fetch(FetchDescriptor<Goal>())) ?? []).filter { $0.status == .active }
        let goals = goalLines(active)
        let lastMonday = calendar.date(byAdding: .day, value: -7, to: monday)!
        let program = profile.programWeek(of: monday, calendar: calendar)
        let weeks = profile.program ?? []
        // A brief written for other goals or settings isn't this program's; `design` writes it again.
        let brief = profile.brief.flatMap { stored in
            stored.key == ProgramBrief.key(goals: goals, settings: profile.trainingSettings, weeks: weeks) ? stored.brief : nil
        }
        return ProgramDesigner.Request(
            monday: monday, settings: profile.trainingSettings, catalog: catalog(templates), names: names, history: history,
            weeksSinceDeload: Training.weeksSinceDeload(history, before: monday, calendar: calendar), program: program?.week,
            programIndex: program?.index, programWeeks: profile.program?.count, goals: goals,
            lastWeek: (try? self.plan(weekOf: lastMonday, in: context)).flatMap { $0 }.map { workouts($0, templates: templates) } ?? [],
            brief: program.flatMap { brief?.phase($0.week.phase) }, goalLifts: goalLifts(active, history: history),
            programPlan: weeks, sleepHours: sleepHours(entries, before: monday, calendar: calendar),
            outline: (try? preview(weekOf: monday, in: context, calendar: calendar)) ?? [],
            notes: notes(entries, templates: templates, before: calendar.date(byAdding: .day, value: 7, to: monday)!, calendar: calendar),
            steering: steered(steering), calendar: calendar)
    }

    /// TKL-1170: what a redo was asked to change, trimmed, or nil when blank.
    nonisolated static func steered(_ text: String?) -> String? {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    /// FIT-426: what they wrote in the two weeks before a week and in it so far, most recent first, for the designer:
    /// "Thu Nov 6, Squat: knee sore at the bottom". Session notes and the weekly check-in's.
    static func notes(_ entries: [LogEntry], templates: [Template], before end: Date, now: Date = .now,
                      calendar: Calendar = .current) -> [String] {
        let since = calendar.date(byAdding: .day, value: -21, to: end)!
        let names = Dictionary(templates.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        return entries.filter { $0.timestamp >= since && $0.timestamp < min(end, now) }
            .sorted { $0.timestamp > $1.timestamp }
            .compactMap { entry -> String? in
                let note = entry.note.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !note.isEmpty, seen.insert(note).inserted else { return nil }
                let what = entry.kind == .checkin ? "check-in" : entry.templateRef.flatMap { names[$0] } ?? entry.kind.rawValue
                return "\(entry.timestamp.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())), \(what): \(note.prefix(200))"
            }
    }

    /// FIT-96: hours slept a night on average over the 7 days before `monday`, when any were logged.
    static func sleepHours(_ entries: [LogEntry], before monday: Date, calendar: Calendar = .current) -> Double? {
        let since = calendar.date(byAdding: .day, value: -7, to: monday)!
        let hours = entries.filter { $0.kind == .sleep && $0.timestamp >= since && $0.timestamp < monday }
            .compactMap { entry in entry.measurements.first { $0.metric == "sleep_h" }?.value }
        return hours.isEmpty ? nil : hours.reduce(0, +) / Double(hours.count)
    }

    /// "Bench more 225 lb by Jan 9": the goals as the designer and the brief are told them.
    static func goalLines(_ goals: [Goal]) -> [String] {
        goals.filter { $0.status == .active }.compactMap { goal in
            guard let option = GoalOption.all.first(where: { $0.metric == goal.metric }) else { return nil }
            return option.title(target: goal.target)
                + (goal.deadline.map { " by \($0.formatted(.dateTime.month(.abbreviated).day()))" } ?? "")
        }
    }

    /// FIT-95: the strength goals a week works toward: a lift's estimated max or reps in a row, from where it started.
    static func goalLifts(_ goals: [Goal], history: [LoggedSet]) -> [GoalLift] {
        goals.filter { $0.status == .active }.compactMap { goal in
            let parts = goal.metric.split(separator: ".").map(String.init)
            guard parts.count == 2, ["1rm_lb", "reps"].contains(parts[1]),
                  let start = goal.baseline ?? GoalProgress.current(goal.metric, sets: history, weighIns: [], since: .distantPast)
            else { return nil }
            return GoalLift(exercise: parts[0], measure: parts[1], start: start, target: goal.target, deadline: goal.deadline)
        }
    }

    /// FIT-95: the program brief for the design request's program, written by the model when the profile has none for
    /// it (a new program, or goals, days or equipment changed since). Kept on the profile.
    static func writeBrief(for request: ProgramDesigner.Request, profile: Profile, model: any AIModel = OnDeviceModel()) async -> ProgramBrief? {
        guard !request.programPlan.isEmpty else { return nil }
        let key = ProgramBrief.key(goals: request.goals, settings: request.settings, weeks: request.programPlan)
        if let stored = profile.brief, stored.key == key { return stored.brief }
        guard let brief = await ProgramBrief.write(ProgramBrief.Request(
            settings: request.settings, catalog: request.catalog, names: request.names, goals: request.goals,
            goalLifts: request.goalLifts, weeks: request.programPlan), model: model) else { return nil }
        profile.brief = ProgramBrief.Stored(brief: brief, key: key, model: model.name)
        return brief
    }

    /// FIT-426: redesigns on request (TKL-846: "Redo this/next week with AI") on top of the automatic design: at most 3 a week.
    static let redesignsPerWeek = 2

    /// FIT-426: whether a week can be designed again on request: not a coach's week, and under the cap. A week not
    /// saved yet can.
    static func canRedesign(_ plan: Plan?) -> Bool {
        guard let plan else { return true }
        return !isCoached(plan) && plan.designs < 1 + redesignsPerWeek
    }

    private static let log = Logger(subsystem: "AICoach", category: "design")

    /// Designs the week once, or with `force` again on request while `canRedesign`. Returns whether the model's week
    /// landed; when it didn't, the week stays as it was.
    @discardableResult
    static func design(weekOf date: Date = .now, in context: ModelContext, model: any AIModel = OnDeviceModel(),
                       force: Bool = false, steering: String? = nil, calendar: Calendar = .current) async -> Bool {
        let monday = Week.start(of: date, calendar: calendar)
        guard model.isAvailable, !designing.weeks.contains(monday),
              let plan = try? plan(weekOf: monday, in: context), !isCoached(plan),
              force ? canRedesign(plan) : plan.designedBy == nil,
              let profile = try? context.fetch(FetchDescriptor<Profile>()).first, profile.isComplete,
              let templates = try? context.fetch(FetchDescriptor<Template>()),
              let entries = try? context.fetch(FetchDescriptor<LogEntry>()),
              var request = designRequest(weekOf: monday, in: context, steering: steering, calendar: calendar) else { return false }
        designing.weeks.insert(monday)
        defer { designing.weeks.remove(monday) }
        let meter = claude(model)
        let before = meter?.usage.snapshot
        if request.brief == nil, let program = profile.programWeek(of: monday, calendar: calendar) {
            request.brief = await writeBrief(for: request, profile: profile, model: model)?.phase(program.week.phase)
        }
        // FIT-101: each main lift's top set decided by the rule table first; the model designs the week around them.
        request.progression = await Progression.decided(request, by: Progression.Rules(tier: AgeTier.of(age: profile.age)))
        let result = await ProgramDesigner.week(request, model: model)
        // The week may have been planned again while the model worked; that plan gets its own turn.
        guard let current = try? self.plan(weekOf: monday, in: context), current.id == plan.id else { return false }
        var spent = (tokens: 0, cost: 0.0)
        if let meter, let before {
            let after = meter.usage.snapshot
            let input = after.input - before.input, output = after.output - before.output
            spent = (input + output, ClaudeModel.cost(model: meter.model, input: input, output: output) ?? 0)
        }
        log.info("""
            week \(monday.formatted(.iso8601.year().month().day()), privacy: .public) \(result.source.rawValue, privacy: .public) \
            \(spent.tokens) tokens $\(String(format: "%.4f", spent.cost), privacy: .public) \(String(format: "%.1f", result.seconds), privacy: .public) s
            """)
        // [verify] TKL-846: a day logged while the model worked keeps its sessions too.
        return land(result, on: plan, force: force, steering: request.steering, spent: spent,
                    entries: (try? context.fetch(FetchDescriptor<LogEntry>())) ?? entries, templates: templates, in: context,
                    calendar: calendar)
    }

    /// TKL-846: Lifter Pro's "Plan/Redo this week with AI": `design` with `force`, on a week with nothing in it too. A
    /// week with no plan is planned by code first, so the model's week has one to land on; a plan without sessions is
    /// designed as it is. When the model can't, the week is as it was: a plan made for the try goes again.
    /// TKL-1170: a redo (a week the model designed before) runs only with `steering`, what they asked it to change;
    /// without it nothing is sent and no redo is used. The first plan needs none.
    @discardableResult
    static func designOnRequest(weekOf date: Date, in context: ModelContext, model: any AIModel,
                                steering: String? = nil, calendar: Calendar = .current) async -> Bool {
        let monday = Week.start(of: date, calendar: calendar)
        guard model.isAvailable, !designing.weeks.contains(monday) else { return false }
        let existing = (try? plan(weekOf: monday, in: context)) ?? nil
        if let existing, existing.designs > 0, steered(steering) == nil { return false }
        let made = existing == nil ? (try? generate(weekOf: monday, in: context, calendar: calendar)) ?? nil : nil
        guard let plan = existing ?? made else { return false }
        let designedBy = plan.designedBy
        if await design(weekOf: monday, in: context, model: model, force: true, steering: steering, calendar: calendar) { return true }
        // Planned again meanwhile: that plan is someone else's to keep.
        guard ((try? self.plan(weekOf: monday, in: context)) ?? nil)?.id == plan.id else { return false }
        if made != nil { context.delete(plan) } else { plan.designedBy = designedBy }
        try? context.save()
        return false
    }

    /// The Claude model behind a model, whose tokens a design's cost is read from.
    private static func claude(_ model: any AIModel) -> ClaudeModel? {
        (model as? ClaudeModel) ?? ((model as? FallbackModel)?.primary as? ClaudeModel)
    }

    /// A designed week replaces the plan's, but for days done or pinned. The first landing marks the plan designed
    /// either way; a forced one that falls back leaves the week as it was. What it cost is added either way.
    @discardableResult
    private static func land(_ result: ProgramDesigner.Result, on plan: Plan, force: Bool = false, steering: String? = nil,
                             spent: (tokens: Int, cost: Double) = (0, 0), entries: [LogEntry], templates: [Template],
                             in context: ModelContext, calendar: Calendar) -> Bool {
        guard force || plan.designedBy == nil else { return false }
        plan.designTokens += spent.tokens
        plan.designCostUSD += spent.cost
        if result.source == .model {
            let done = Set(entries.filter { $0.kind == .workout }.map { calendar.startOfDay(for: $0.timestamp) })
            let pinned = Set(plan.items.filter { $0.kind == .workout && $0.pinned }.map { calendar.startOfDay(for: $0.date) })
            _ = try? replan(plan, with: result.week.workouts, keep: done.union(pinned), templates: templates, in: context,
                            calendar: calendar)
            plan.warnings = result.week.warnings
            plan.designs += 1
            // TKL-1170: what this design was asked to change, for the card; a design asked nothing clears it.
            plan.steering = steering
        }
        if result.source == .model || plan.designedBy == nil { plan.designedBy = result.source.rawValue }
        try? context.save()
        return result.source == .model
    }

    /// Onboarding's first week, when Start was tapped before its design came back: Today says the coach is planning
    /// it, and it lands as `design`'s would (with the brief, if the profile has none yet). Without a design, `design`
    /// starts one.
    static func finishFirstWeek(_ design: Task<(brief: ProgramBrief?, model: String, result: ProgramDesigner.Result)?, Never>,
                                weekOf date: Date = .now, in context: ModelContext, model: any AIModel,
                                calendar: Calendar = .current) async {
        let monday = Week.start(of: date, calendar: calendar)
        designing.weeks.insert(monday)
        let done = await design.value
        designing.weeks.remove(monday)
        guard let done else {
            await self.design(weekOf: monday, in: context, model: model, calendar: calendar)
            return
        }
        guard let profile = try? context.fetch(FetchDescriptor<Profile>()).first,
              let templates = try? context.fetch(FetchDescriptor<Template>()),
              let entries = try? context.fetch(FetchDescriptor<LogEntry>()),
              let plan = try? plan(weekOf: monday, in: context) else { return }
        if profile.brief == nil, let brief = done.brief {
            let goals = goalLines((try? context.fetch(FetchDescriptor<Goal>())) ?? [])
            profile.brief = ProgramBrief.Stored(brief: brief, key: ProgramBrief.key(goals: goals, settings: profile.trainingSettings,
                                                                                    weeks: profile.program ?? []), model: done.model)
        }
        land(done.result, on: plan, entries: entries, templates: templates, in: context, calendar: calendar)
    }

    // MARK: The coach (FIT-103)

    /// What the coach is told: the profile's settings and program, the goals, and this week from today on, days done left out.
    static func coachContext(in context: ModelContext, now: Date = .now, calendar: Calendar = .current) -> CoachChat.Context? {
        guard let profile = try? context.fetch(FetchDescriptor<Profile>()).first, profile.isComplete,
              let templates = try? context.fetch(FetchDescriptor<Template>()),
              let entries = try? context.fetch(FetchDescriptor<LogEntry>()) else { return nil }
        let names = Dictionary(templates.map { ($0.slug, $0.name) }, uniquingKeysWith: { first, _ in first })
        let today = calendar.startOfDay(for: now)
        let done = Set(entries.filter { $0.kind == .workout }.map { calendar.startOfDay(for: $0.timestamp) })
        let week = ((try? plan(weekOf: now, in: context, calendar: calendar)) ?? nil).map { workouts($0, templates: templates) }?
            .filter { $0.date >= today && !done.contains(calendar.startOfDay(for: $0.date)) } ?? []
        let goals = goalLines(((try? context.fetch(FetchDescriptor<Goal>())) ?? []).filter { $0.status == .active })
        let phases = profile.brief?.brief.phases.map { "\($0.phase): \($0.focus); main lifts \($0.mainLifts.joined(separator: ", ")) × \($0.mainReps)." } ?? []
        return CoachChat.Context(now: now, settings: profile.trainingSettings, catalog: catalog(templates), names: names,
                                 history: loggedSets(entries, templates: templates), week: week, goals: goals, program: profile.program,
                                 programStart: profile.programStart, targetDate: profile.targetDate, travelWeeks: profile.travelWeeks,
                                 phases: phases, calendar: calendar)
    }

    /// The coach's draft, applied: the program's settings, then the rest of this week, as the draft has it or planned
    /// again for new settings (and then designed, by whoever calls `design`). Days done stay. Returns the Undo.
    static func applyCoach(_ draft: CoachChat.Draft, in context: ModelContext, now: Date = .now,
                           calendar: Calendar = .current) throws -> () -> Void {
        guard let profile = try context.fetch(FetchDescriptor<Profile>()).first else { return {} }
        let templates = try context.fetch(FetchDescriptor<Template>())
        let entries = try context.fetch(FetchDescriptor<LogEntry>())
        let before = (days: profile.trainingDays, minutes: profile.sessionMinutes, target: profile.targetDate, travel: profile.travelWeeks)
        let programChanged = draft.trainingDays != nil || draft.sessionMinutes != nil || draft.targetDate != nil || draft.travelWeeks != nil
        if let days = draft.trainingDays { profile.trainingDays = days }
        if let minutes = draft.sessionMinutes { profile.sessionMinutes = minutes }
        if let target = draft.targetDate { profile.targetDate = target }
        if let travel = draft.travelWeeks { profile.travelWeeks = travel }
        if programChanged { profile.updatedAt = now }
        try context.save()
        let done = Set(entries.filter { $0.kind == .workout }.map { calendar.startOfDay(for: $0.timestamp) })
        var removed: [PlannedWorkout] = []
        var designedBy: String?
        if let plan = try plan(weekOf: now, in: context, calendar: calendar) {
            designedBy = plan.designedBy
            if let week = draft.week {
                removed = try replan(plan, with: week, keep: done, today: now, templates: templates, in: context, calendar: calendar)
            } else if programChanged {
                removed = try replan(plan, with: try preview(weekOf: now, in: context, calendar: calendar), keep: done, today: now,
                                     templates: templates, in: context, calendar: calendar)
                // New settings: the coach designs the rest of the week again.
                plan.designedBy = nil
                try context.save()
            }
        }
        return {
            profile.trainingDays = before.days
            profile.sessionMinutes = before.minutes
            profile.targetDate = before.target
            profile.travelWeeks = before.travel
            if let plan = try? self.plan(weekOf: now, in: context, calendar: calendar) {
                _ = try? replan(plan, with: removed, keep: done, today: now, templates: templates, in: context, calendar: calendar)
                plan.designedBy = designedBy
            }
            try? context.save()
        }
    }

    /// FIT-82: weeks began on Monday until they moved to Sunday. Each plan keyed by a Monday is keyed by the Sunday
    /// before it, and an item that now falls in another week (a Sunday, the old week's last day) moves to that week's
    /// plan; a plan made for it is planned again when its week starts. Does nothing once every plan starts on a Sunday.
    static func rekeyWeeks(in context: ModelContext, calendar: Calendar = .current) throws {
        // A program from Monday to a Sunday keeps its length: Sunday to Saturday.
        for profile in try context.fetch(FetchDescriptor<Profile>()) {
            guard let start = profile.programStart, Week.day(of: start, calendar: calendar) == 0 else { continue }
            profile.programStart = calendar.date(byAdding: .day, value: -1, to: start)
            if let target = profile.targetDate, Week.day(of: target, calendar: calendar) == 6 {
                profile.targetDate = calendar.date(byAdding: .day, value: -1, to: target)
            }
        }
        let plans = try context.fetch(FetchDescriptor<Plan>())
        guard plans.contains(where: { $0.weekStart != Week.start(of: $0.weekStart, calendar: calendar) }) else {
            try context.save()
            return
        }
        var byStart: [Date: Plan] = [:]
        for plan in plans.sorted(by: { $0.weekStart < $1.weekStart }) {
            let start = Week.start(of: plan.weekStart, calendar: calendar)
            if let kept = byStart[start] {
                let items = plan.items
                plan.items = []
                kept.items += items
                context.delete(plan)
            } else {
                plan.weekStart = start
                byStart[start] = plan
            }
        }
        for plan in Array(byStart.values) {
            let leaving = plan.items.filter { Week.start(of: $0.date, calendar: calendar) != plan.weekStart }
            guard !leaving.isEmpty else { continue }
            plan.items.removeAll { item in leaving.contains { $0.id == item.id } }
            for item in leaving {
                let start = Week.start(of: item.date, calendar: calendar)
                let target = byStart[start] ?? {
                    let new = Plan(weekContaining: start, calendar: calendar, now: .distantPast)
                    context.insert(new)
                    byStart[start] = new
                    return new
                }()
                target.items.append(item)
            }
        }
        try context.save()
    }

    static func plan(weekOf date: Date, in context: ModelContext, calendar: Calendar = .current) throws -> Plan? {
        let monday = Week.start(of: date, calendar: calendar)
        return try context.fetch(FetchDescriptor<Plan>(predicate: #Predicate { $0.weekStart == monday })).first
    }

    /// Generates the current week once a profile is complete and nothing is planned yet.
    /// A week saved before it began (next week, saved once this week's last session is logged, FIT-424; or a session
    /// edited from next week's card, FIT-45) is brought up to date once, now that the week before is done: what's the
    /// same as was seen stays, each change says why, and pinned days stay.
    static func ensureWeek(of date: Date = .now, in context: ModelContext, calendar: Calendar = .current) throws {
        guard let plan = try plan(weekOf: date, in: context) else {
            try generate(weekOf: date, in: context, calendar: calendar)
            return
        }
        // FIT-131: a coach's week is theirs; nothing is added to it.
        guard plan.updatedAt < plan.weekStart, !isCoached(plan) else { return }
        // FIT-426: the AI designed it after this week's last session, from how the week went; it's the week that comes.
        // TKL-745: a future week the user rearranged or cleared days in stays as they set it.
        if plan.designedBy == ProgramDesigner.Source.model.rawValue || plan.designedBy == ProgramWeekEditor.userDesigned {
            plan.updatedAt = date
            return try context.save()
        }
        let pinned = Dictionary(grouping: plan.items.filter { $0.kind == .workout }) { calendar.startOfDay(for: $0.date) }
            .filter { $0.value.allSatisfy(\.pinned) }.keys
        let templates = try context.fetch(FetchDescriptor<Template>())
        let names = Dictionary(templates.map { ($0.slug, $0.name) }, uniquingKeysWith: { first, _ in first })
        let lastLogged = try context.fetch(FetchDescriptor<LogEntry>()).filter { $0.kind == .workout && $0.timestamp < plan.weekStart }
            .map(\.timestamp).max()
        let week = changes(from: workouts(plan, templates: templates), to: try preview(weekOf: date, in: context, calendar: calendar),
                           names: names, after: lastLogged, calendar: calendar)
        try replan(plan, with: week, keep: Set(pinned), today: date, templates: templates, in: context, calendar: calendar)
    }

    /// FIT-424: the week as it's planned now, against the week as it was seen ahead. A row the same as one seen comes
    /// through as it was; one that differs says how and since when ("Squat up 5 lb after Thursday").
    static func changes(from seen: [PlannedWorkout], to now: [PlannedWorkout], names: [String: String], after logged: Date?,
                        calendar: Calendar = .current) -> [PlannedWorkout] {
        let when = logged.map { "after \($0.formatted(.dateTime.weekday(.wide)))" } ?? "since you saw it"
        var left = Dictionary(grouping: seen) { "\(calendar.startOfDay(for: $0.date)) \($0.exercise)" }
        return now.map { row in
            let key = "\(calendar.startOfDay(for: row.date)) \(row.exercise)"
            let name = names[row.exercise] ?? row.exercise
            var changed = row
            guard let was = left[key]?.first else {
                changed.adjustedReason = "\(name) added \(when)"
                return changed
            }
            left[key]?.removeFirst()
            if was.targets == row.targets { return was }
            let load = { (targets: [Measurement]) in targets.filter { $0.metric == "load_lb" }.map(\.value).max() }
            if let before = load(was.targets), let after = load(row.targets), before != after {
                changed.adjustedReason = "\(name) \(after > before ? "up" : "down") \((abs(after - before)).formatted()) lb \(when)"
            } else {
                changed.adjustedReason = "\(name) changed \(when)"
            }
            return changed
        }
    }

    /// FIT-424: what the app does whenever it's opened, a day turns or a session is logged, on any tab: this week
    /// planned, and next week saved once this week's last session is logged, so the week Program shows ahead is the
    /// one that comes. A week already planned is never removed by a failure here.
    static func keepWeeks(now: Date = .now, in context: ModelContext, calendar: Calendar = .current) throws {
        try ensureWeek(of: now, in: context, calendar: calendar)
        let next = calendar.date(byAdding: .day, value: 7, to: Week.start(of: now, calendar: calendar))!
        guard try plan(weekOf: next, in: context) == nil, try lastSessionLogged(weekOf: now, in: context, calendar: calendar) else { return }
        try generate(weekOf: next, in: context, calendar: calendar)
    }

    /// A workout logged on or after the week's last planned session day, before the week ends.
    static func lastSessionLogged(weekOf date: Date, in context: ModelContext, calendar: Calendar = .current) throws -> Bool {
        guard let plan = try plan(weekOf: date, in: context),
              let last = plan.items.filter({ $0.kind == .workout }).map({ calendar.startOfDay(for: $0.date) }).max() else { return false }
        let end = calendar.date(byAdding: .day, value: 7, to: plan.weekStart)!
        return try context.fetch(FetchDescriptor<LogEntry>()).contains { $0.kind == .workout && $0.timestamp >= last && $0.timestamp < end }
    }

    /// FIT-131: a week a coach planned (a program they sent, "From Sam") or changed on the web ("Changed by Sam"). The
    /// app's own planning leaves it alone: no sessions added on the profile's days, no redesign by the model.
    static func isCoached(_ plan: Plan) -> Bool {
        plan.items.contains { $0.kind == .workout && ($0.adjustedReason?.hasPrefix("From ") == true || $0.adjustedReason?.hasPrefix("Changed by ") == true) }
    }

    /// Idempotent: replaces whatever was planned for that week.
    @discardableResult
    static func generate(weekOf date: Date, in context: ModelContext, calendar: Calendar = .current) throws -> Plan? {
        guard let profile = try context.fetch(FetchDescriptor<Profile>()).first, profile.plansItself else { return nil }
        let monday = Week.start(of: date, calendar: calendar)
        let templates = try context.fetch(FetchDescriptor<Template>())
        let history = loggedSets(try context.fetch(FetchDescriptor<LogEntry>()), templates: templates)
        let week = trainingWeek(monday, profile: profile, templates: templates, history: history, calendar: calendar)
        let kitchen = KitchenSchedule.week(startingOn: monday, cookWindows: profile.cookWindows,
                                           groceryDay: profile.groceryDay, calendar: calendar)

        if let existing = try plan(weekOf: monday, in: context) { context.delete(existing) }
        let plan = Plan(weekContaining: monday, calendar: calendar)
        plan.warnings = week.warnings
        context.insert(plan)
        let ids = Dictionary(templates.map { ($0.slug, $0.id) }, uniquingKeysWith: { first, _ in first })
        plan.items = week.workouts.enumerated().map { activity($0.element, order: $0.offset, ids: ids) } + kitchen.map {
            PlannedActivity(kind: $0.kind, date: $0.date, slot: $0.label,
                            targets: [Measurement(metric: "duration_h", value: $0.hours, unit: "h")])
        }
        try context.save()
        return plan
    }

    /// A week's sessions as they'd be planned now, from the history so far (FIT-39). Next week is shown this way and
    /// never saved: it's planned for real when it starts, from how this week went.
    static func preview(weekOf date: Date, in context: ModelContext, calendar: Calendar = .current) throws -> [PlannedWorkout] {
        guard let profile = try context.fetch(FetchDescriptor<Profile>()).first, profile.plansItself else { return [] }
        let monday = Week.start(of: date, calendar: calendar)
        let templates = try context.fetch(FetchDescriptor<Template>())
        let history = loggedSets(try context.fetch(FetchDescriptor<LogEntry>()), templates: templates)
        return trainingWeek(monday, profile: profile, templates: templates, history: history, calendar: calendar).workouts
    }

    /// FIT-230: the week from the ready-made program being followed, else from the generator.
    private static func trainingWeek(_ monday: Date, profile: Profile, templates: [Template], history: [LoggedSet],
                                     calendar: Calendar) -> TrainingWeek {
        if let ready = ReadyProgram.named(profile.programSlug), let start = profile.programStart {
            return ready.week(startingOn: monday, start: start, settings: profile.trainingSettings, catalog: catalog(templates),
                              history: history, program: profile.program ?? [], calendar: calendar)
        }
        return TrainingGenerator.week(
            startingOn: monday, settings: profile.trainingSettings, catalog: catalog(templates), history: history,
            weeksSinceDeload: Training.weeksSinceDeload(history, before: monday, calendar: calendar),
            program: profile.programWeek(of: monday, calendar: calendar)?.week, calendar: calendar)
    }

    /// FIT-230: start a ready-made program today, on these days and with this equipment. This week is planned from
    /// today on; days already past keep what they had. FIT-281: `starts`, the consumer quiz's recent set, replaces the
    /// starting points its first sessions are dosed from.
    /// TKL-1174: `minutes`, the first launch's session length, instead of the program's own.
    static func start(_ ready: ReadyProgram, days: [Int], equipment: [String], starts: [StartingSet]? = nil, minutes: Int? = nil,
                      profile: Profile, in context: ModelContext, now: Date = .now, calendar: Calendar = .current) throws {
        profile.programSlug = ready.slug
        profile.trainingDays = Week.ordered(days)
        profile.daysPerWeek = days.count
        profile.sessionMinutes = minutes ?? ready.minutes
        profile.equipment = equipment
        profile.programStart = now
        profile.targetDate = calendar.date(byAdding: .day, value: 7 * ready.weeks - 1, to: Week.start(of: now, calendar: calendar))
        profile.travelWeeks = []
        if let starts { profile.starts = starts }
        profile.brief = nil
        profile.updatedAt = now
        try context.save()
        if let plan = try plan(weekOf: now, in: context) {
            try replan(plan, with: preview(weekOf: now, in: context, calendar: calendar), keep: [], today: now,
                       templates: try context.fetch(FetchDescriptor<Template>()), in: context, calendar: calendar)
        } else {
            try generate(weekOf: now, in: context, calendar: calendar)
        }
    }

    /// TKL-845: a goal and a date make a program for a lifter without one: it starts this week and ends on the date, the
    /// goal due then. Sessions already planned stay as they are; later weeks plan themselves as for any program.
    static func startProgram(by date: Date, goal: Goal, profile: Profile, in context: ModelContext, now: Date = .now,
                             calendar: Calendar = .current) throws {
        let target = calendar.startOfDay(for: date)
        profile.programStart = Week.start(of: now, calendar: calendar)
        profile.targetDate = target
        profile.programSlug = nil
        profile.travelWeeks = []
        profile.brief = nil
        profile.updatedAt = now
        goal.deadline = target
        goal.updatedAt = now
        try context.save()
    }

    /// Exercises in a session share a start time; `order` seconds keep them in the generator's order.
    static func activity(_ workout: PlannedWorkout, order: Int, ids: [String: UUID]) -> PlannedActivity {
        PlannedActivity(kind: .workout, date: workout.date + TimeInterval(order), slot: workout.session,
                        templateRef: ids[workout.exercise],
                        targets: workout.targets, note: workout.note ?? "", adjustedReason: workout.adjustedReason,
                        group: workout.group, main: workout.main)
    }

    /// The plan's workouts as the adjust rules see them. Timestamps drop the ordering seconds.
    static func workouts(_ plan: Plan, templates: [Template]) -> [PlannedWorkout] {
        let slugs = Dictionary(templates.map { ($0.id, $0.slug) }, uniquingKeysWith: { first, _ in first })
        return plan.items.filter { $0.kind == .workout }.sorted { $0.date < $1.date }.map {
            PlannedWorkout(date: Date(timeIntervalSinceReferenceDate: ($0.date.timeIntervalSinceReferenceDate / 60).rounded(.down) * 60),
                           session: $0.slot ?? "", exercise: $0.templateRef.flatMap { slugs[$0] } ?? "",
                           targets: $0.targets, note: $0.note.isEmpty ? nil : $0.note, adjustedReason: $0.adjustedReason,
                           group: $0.group, main: $0.main)
        }
    }

    /// Re-plan with a constraint: only workouts from `today` on change, and kitchen items stay.
    static func adjust(_ plan: Plan, templates: [Template], today: Date = .now, calendar: Calendar = .current,
                       _ rule: (TrainingWeek) -> TrainingWeek?) -> (past: [PlannedWorkout], before: [PlannedWorkout], after: [PlannedWorkout])? {
        let start = calendar.startOfDay(for: today)
        let all = workouts(plan, templates: templates)
        let past = all.filter { $0.date < start }, remaining = all.filter { $0.date >= start }
        guard let adjusted = rule(TrainingWeek(workouts: remaining, deload: false, warnings: [])) else { return nil }
        return (past, remaining, adjusted.workouts)
    }

    static func apply(_ workouts: [PlannedWorkout], to plan: Plan, templates: [Template], in context: ModelContext) throws {
        let old = plan.items.filter { $0.kind == .workout }
        let ids = Dictionary(templates.map { ($0.slug, $0.id) }, uniquingKeysWith: { first, _ in first })
        // Set the array without the old rows before deleting them, so appending can't write a deleted row back.
        plan.items = plan.items.filter { $0.kind != .workout } + workouts.enumerated().map { activity($0.element, order: $0.offset, ids: ids) }
        for item in old { context.delete(item) }
        plan.updatedAt = .now
        try context.save()
    }

    /// FIT-40: one day's rows replaced by other workouts; returns the new rows (for Undo).
    @discardableResult
    static func replace(_ items: [PlannedActivity], with workouts: [PlannedWorkout], templates: [Template],
                        in context: ModelContext) throws -> [PlannedActivity] {
        guard let plan = items.first?.plan else { return [] }
        let gone = Set(items.map(\.id))
        let ids = Dictionary(templates.map { ($0.slug, $0.id) }, uniquingKeysWith: { first, _ in first })
        let new = workouts.enumerated().map { activity($0.element, order: $0.offset, ids: ids) }
        // As in `apply`: the array first, so a deleted row can't be written back.
        plan.items = plan.items.filter { !gone.contains($0.id) } + new
        for item in items { context.delete(item) }
        plan.updatedAt = .now
        try context.save()
        return new
    }

    /// FIT-44: the program changed, so the rest of the week is planned again. Days in `keep` (done, past or
    /// pinned) and days before `today` stay as they are. Returns what the replaced days had, for Undo.
    @discardableResult
    static func replan(_ plan: Plan, with workouts: [PlannedWorkout], keep: Set<Date>, today: Date = .now,
                       templates: [Template], in context: ModelContext, calendar: Calendar = .current) throws -> [PlannedWorkout] {
        let start = calendar.startOfDay(for: today)
        func open(_ date: Date) -> Bool { date >= start && !keep.contains(calendar.startOfDay(for: date)) }
        let old = plan.items.filter { $0.kind == .workout && open($0.date) }
        let removed = Self.workouts(plan, templates: templates).filter { open($0.date) }
        let ids = Dictionary(templates.map { ($0.slug, $0.id) }, uniquingKeysWith: { first, _ in first })
        let gone = Set(old.map(\.id))
        // As in `apply`: the array first, so a deleted row can't be written back.
        plan.items = plan.items.filter { !gone.contains($0.id) }
            + workouts.filter { open($0.date) }.enumerated().map { activity($0.element, order: $0.offset, ids: ids) }
        for item in old { context.delete(item) }
        plan.updatedAt = .now
        try context.save()
        return removed
    }

    /// A day's workout rows as blocks.
    static func session(_ items: [PlannedActivity], templates: [Template]) -> SessionPlan {
        let slugs = Dictionary(templates.map { ($0.id, $0.slug) }, uniquingKeysWith: { first, _ in first })
        return SessionPlan(items.sorted { $0.date < $1.date }.map {
            SessionPlan.Item(id: $0.id, exercise: $0.templateRef.flatMap { slugs[$0] } ?? "", targets: $0.targets,
                             note: $0.note, adjustedReason: $0.adjustedReason, group: $0.group)
        })
    }

    /// TKL-753: where a session's rows go (its day and time, slot and plan), kept apart from the rows so a session
    /// emptied by an edit can be written back, by Undo or an add, over no rows at all.
    struct Anchor {
        var date: Date
        var slot: String?
        var plan: Plan?

        init(date: Date, slot: String?, plan: Plan?) {
            self.date = date
            self.slot = slot
            self.plan = plan
        }

        init?(_ items: [PlannedActivity]) {
            guard let first = items.min(by: { $0.date < $1.date }) else { return nil }
            date = first.date
            slot = first.slot
            plan = first.plan
        }
    }

    /// Writes an edited session back over its rows. Rows keep their ids where they can; split-off and new
    /// rows are inserted, and rows no longer used are deleted. Second offsets keep the order.
    @discardableResult
    static func save(_ session: SessionPlan, over items: [PlannedActivity], templates: [Template],
                     in context: ModelContext, anchor: Anchor? = nil) -> [PlannedActivity] {
        guard let first = Anchor(items) ?? anchor else { return [] }
        let ids = Dictionary(templates.map { ($0.slug, $0.id) }, uniquingKeysWith: { first, _ in first })
        let start = Date(timeIntervalSinceReferenceDate: (first.date.timeIntervalSinceReferenceDate / 60).rounded(.down) * 60)
        var unused = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var written: [PlannedActivity] = []
        for (order, row) in session.items.enumerated() {
            let item = row.id.flatMap { unused.removeValue(forKey: $0) } ?? {
                let item = PlannedActivity(kind: .workout, date: start, slot: first.slot)
                item.plan = first.plan
                context.insert(item)
                return item
            }()
            item.date = start + TimeInterval(order)
            item.templateRef = ids[row.exercise]
            item.targets = row.targets
            item.note = row.note
            item.adjustedReason = row.adjustedReason
            item.group = row.group
            item.updatedAt = .now
            written.append(item)
        }
        for item in unused.values { context.delete(item) }
        return written
    }

    static func catalog(_ templates: [Template]) -> [Exercise] {
        templates.filter { $0.kind == .exercise }.compactMap { Exercise(slug: $0.slug, attributes: $0.attributes) }
    }

    /// Workout log entries as the pure training rules see them.
    static func loggedSets(_ entries: [LogEntry], templates: [Template]) -> [LoggedSet] {
        let byID = Dictionary(templates.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return entries.filter { $0.kind == .workout }.compactMap { entry in
            guard let template = entry.templateRef.flatMap({ byID[$0] }) else { return nil }
            return LoggedSet(date: entry.timestamp, exercise: template.slug,
                             pattern: template.values("movement_pattern").first, measurements: entry.measurements)
        }
        .sorted { $0.date < $1.date }
    }
}
