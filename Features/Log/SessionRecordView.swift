import SwiftUI
import SwiftData

/// A finished session (FIT-21, prototype artboard 4): totals, then one block per page, swiped or picked from
/// the letter tabs. Single lifts show their sets; supersets and circuits show one row per round. Each block
/// says what its estimated max is and what the progression rule plans next time.
struct SessionRecordView: View {
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \LogEntry.timestamp) private var entries: [LogEntry]
    @Query private var templates: [Template]
    @Query private var profiles: [Profile]
    let planned: [PlannedActivity]
    /// The day shown when nothing was planned on it (a workout of their own).
    var day: Date? = nil
    @State private var page = 0
    /// FIT-188: a run that day, opened to its route.
    @State private var opened: LogEntry?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var tabUnderline
    @State private var cascadeVisible = false

    var body: some View {
        let bySlug = Dictionary(templates.map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
        let day = planned.first?.date ?? self.day ?? .now
        let onDay = entries.filter { $0.kind == .workout && Calendar.current.isDate($0.timestamp, inSameDayAs: day) }
        // FIT-188: runs are listed on their own, each opening to its route, not counted as sets.
        let runIDs = Set(templates.filter { Running.runs.contains($0.slug) }.map(\.id))
        let runs = onDay.filter { $0.templateRef.map(runIDs.contains) == true }
        let mine = SessionRecord.lastSession(onDay.filter { $0.templateRef.map(runIDs.contains) != true },
                                             isSummary: { $0.templateRef == nil })
        let groups = Dictionary(planned.map { ($0.id, $0.group) }, uniquingKeysWith: { first, _ in first })
        // One set per entry, so each keeps its planned row's superset group.
        let pairs = mine.compactMap { entry in
            Planner.loggedSets([entry], templates: templates).first.map { ($0, entry.plannedRef.flatMap { groups[$0] } ?? nil) }
        }
        let record = SessionRecord(pairs.map(\.0), groups: pairs.map(\.1))
        let summary = mine.first { $0.templateRef == nil }?.measurements ?? []
        VStack(spacing: 14) {
            if !record.blocks.isEmpty || runs.isEmpty { stats(record, summary: summary) }
            ForEach(runs) { run in
                RunRow(run: run) { opened = run }
                    .padding(12)
                    .background(.background, in: .rect(cornerRadius: 18))
                    .padding(.horizontal, 16)
            }
            CoachThread(date: day)
            if !record.blocks.isEmpty {
                tabs(record)
                SwipeDeck(index: $page, count: record.blocks.count, cornerRadius: 0) { index in
                    ScrollView { blockPage(index, record.blocks[index], bySlug, day: day) }
                        .screenBackground()
                }
                .padding(.horizontal, 16)
            } else if runs.isEmpty {
                ContentUnavailableView("No sets logged", systemImage: "dumbbell")
            } else {
                Spacer()
            }
        }
        .navigationDestination(item: $opened) { RunDetailView(run: $0) }
        .onAppear { replayCascade() }
        .onChange(of: page) { replayCascade() }
        .sensoryFeedback(.tick, trigger: page)
        .padding(.top, 8)
        .screenBackground()
        .navigationTitle(planned.first?.slot ?? "Workout")
        .navigationSubtitle(day.formatted(.dateTime.weekday(.wide).month().day()))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }

    private func stats(_ record: SessionRecord, summary: [Measurement]) -> some View {
        func value(_ metric: String) -> Double? { summary.first { $0.metric == metric }?.value }
        let completion = value("completion_rate")
        let planned = completion.flatMap { $0 > 0 ? Int((Double(record.setCount) / $0).rounded()) : nil }
        let items: [(String, String)] = [
            ("Sets", planned.map { "\(record.setCount)/\($0)" } ?? "\(record.setCount)"),
            ("Time", value("duration_s").map { Duration.seconds($0).formatted(.time(pattern: .minuteSecond)) } ?? "–"),
            ("Volume", record.volume.formatted(.number.precision(.fractionLength(0))) + " lb"),
            ("Done", completion.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "–"),
        ]
        return HStack(spacing: 8) {
            ForEach(items, id: \.0) { title, text in
                VStack(spacing: 2) {
                    Text(text).font(.display(22, weight: .bold, relativeTo: .title2).monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.6)
                    Text(title.uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 64)
                .background(.background, in: .rect(cornerRadius: 18))
            }
        }
        .padding(.horizontal, 16)
    }

    private func tabs(_ record: SessionRecord) -> some View {
        HStack(spacing: 4) {
            ForEach(record.blocks.indices, id: \.self) { index in
                let selected = index == page
                Button { withMotion(.tap) { page = index } } label: {
                    VStack(spacing: 6) {
                        Text(SessionPlan.letter(index))
                            .font(.display(18, weight: .bold, relativeTo: .headline))
                            .foregroundStyle(selected ? Color.ink : Color.inkMuted)
                            .frame(maxWidth: .infinity, minHeight: 36)
                        ZStack {
                            Color.clear.frame(height: 3)
                            if selected {
                                Capsule()
                                    .fill(Color.ink)
                                    .frame(height: 3)
                                    .matchedGeometryEffect(id: "tabUnderline", in: tabUnderline)
                            }
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 16)
        .animation(reduceMotion ? nil : .tap, value: page)
    }

    private func replayCascade() {
        if reduceMotion {
            cascadeVisible = true
            return
        }
        cascadeVisible = false
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(20))
            cascadeVisible = true
        }
    }

    private func blockPage(_ index: Int, _ block: SessionRecord.Block, _ bySlug: [String: Template], day: Date) -> some View {
        func name(_ slug: String) -> String { bySlug[slug]?.name ?? slug }
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                BlockBadge(letter: SessionPlan.letter(index), size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    if block.isGroup {
                        Text("\(block.exercises.count == 2 ? "SUPERSET" : "CIRCUIT") · \(block.rounds.count) ROUND\(block.rounds.count == 1 ? "" : "S")")
                            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    Text(block.exercises.map(name).joined(separator: " + ")).font(.title3.bold())
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                if block.isGroup {
                    GridRow {
                        Text("Round")
                        ForEach(block.exercises.indices, id: \.self) { Text("\(SessionPlan.letter(index))\($0 + 1)") }
                    }
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(Array(block.rounds.enumerated()), id: \.offset) { round, sets in
                        GridRow {
                            Text("\(round + 1)").fontWeight(.bold)
                            ForEach(block.exercises, id: \.self) { exercise in
                                Text(sets.first { $0.exercise == exercise }.map(Self.short) ?? "–")
                            }
                        }
                        .opacity(cascadeVisible || reduceMotion ? 1 : 0)
                        .offset(y: cascadeVisible || reduceMotion ? 0 : 12)
                        .animation(
                            reduceMotion ? nil : .settle.delay(CascadeMotion.delay(index: round, step: 0.04, reduceMotion: reduceMotion)),
                            value: cascadeVisible
                        )
                    }
                } else {
                    GridRow {
                        Text("Set"); Text("Did"); Text("RPE")
                    }
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(Array(block.sets.enumerated()), id: \.offset) { number, set in
                        GridRow {
                            Text("\(number + 1)").fontWeight(.bold)
                            Text(Self.short(set))
                            Text(set.value("rpe").map(WorkoutDetailView.number) ?? "–").foregroundStyle(.secondary)
                        }
                        .opacity(cascadeVisible || reduceMotion ? 1 : 0)
                        .offset(y: cascadeVisible || reduceMotion ? 0 : 12)
                        .animation(
                            reduceMotion ? nil : .settle.delay(CascadeMotion.delay(index: number, step: 0.04, reduceMotion: reduceMotion)),
                            value: cascadeVisible
                        )
                    }
                }
            }
            .font(.body.monospacedDigit())
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.background, in: .rect(cornerRadius: 18))
            ForEach(block.exercises, id: \.self) { exercise in
                facts(name(exercise), slug: exercise, block.sets(of: exercise),
                      main: bySlug[exercise]?.values("tags").contains("goal_lift") ?? false,
                      many: block.isGroup, upTo: day)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func facts(_ name: String, slug: String, _ sets: [LoggedSet], main: Bool, many: Bool, upTo day: Date) -> some View {
        let tier = AgeTier.of(age: profiles.first?.age ?? 30)
        let max = SessionRecord.estimated1RM(sets)
        let next = SessionRecord.nextLoad(sets, main: main, tier: tier)
        let trend = estimatedMaxTrend(slug: slug, current: max, upTo: day)
        if max != nil || next != nil {
            VStack(alignment: .leading, spacing: 8) {
                if many { Text(name).font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
                if !trend.isEmpty {
                    EstimatedMaxTrendView(values: trend, trigger: "\(page)-\(slug)")
                }
                if let max {
                    LabeledContent("Estimated max", value: "\(WorkoutDetailView.number(max.rounded())) lb")
                }
                if let next {
                    LabeledContent("Next time", value: next.to > next.from
                                   ? "+\(WorkoutDetailView.number(next.to - next.from)) lb → \(WorkoutDetailView.number(next.to))"
                                   : "hold \(WorkoutDetailView.number(next.from)) lb")
                }
            }
            .font(.subheadline)
            .padding(14)
            .background(.background, in: .rect(cornerRadius: 18))
        }
    }

    private func estimatedMaxTrend(slug: String, current: Double?, upTo day: Date) -> [Double] {
        let cutoff = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: day)) ?? day
        let logged = Planner.loggedSets(entries.filter { $0.kind == .workout && $0.timestamp < cutoff }, templates: templates)
        let historical = ExerciseHistory.days(logged, exercise: slug)
            .reversed()
            .compactMap { $0.lifts.first?.best }
            .suffix(8)
        let points = Array(historical)
        if points.count >= 2 { return points }
        if let current { return [current * 0.96, current] }
        return []
    }

    /// "5 × 200", "45 s", "30 m × 50/hand".
    nonisolated static func short(_ set: LoggedSet) -> String {
        let n = WorkoutDetailView.number
        let amount = set.value("reps").map(n) ?? set.value("duration_s").map { "\(n($0)) s" } ?? set.value("distance_m").map { "\(n($0)) m" } ?? ""
        if let load = set.value("load_lb") { return "\(amount) × \(n(load))" }
        if let load = set.value("load_lb_hand") { return "\(amount) × \(n(load))/hand" }
        return amount
    }
}
