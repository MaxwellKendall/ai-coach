import SwiftUI
import SwiftData

/// FIT-298: a client's week: what needs you (a note opens its day to reply), the week strip, and the day picked. A
/// logged day shows what they did; today's or a later session is changed by hand as on Today, and goes straight to
/// their phone.
struct ClientScreen: View {
    /// FIT-338: a client opened on a given day, from a coach's notification.
    struct Opening: Hashable { var client: String; var day: String? }

    let id: String
    @Environment(Account.self) private var account
    @Environment(\.dismiss) private var dismiss
    @Environment(Roster.self) private var roster
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query private var templates: [Template]
    @State private var day: String
    /// FIT-331: the Sunday of the week shown; any week, earlier or later.
    @State private var start: Date

    init(id: String, day: String? = nil) {
        self.id = id
        let opened = day ?? SyncUnits.day(.now)
        _day = State(initialValue: opened)
        _start = State(initialValue: Week.start(of: SyncUnits.date(ofKey: "plan#\(opened)") ?? .now))
    }
    /// Which way the last week change went, so the strip slides the right way.
    @State private var forward = true
    @State private var editor: ClientDay.Editor?
    /// The day `editor` was made for: until it catches up with `day`, the old day's session isn't shown.
    @State private var editorDay: String?
    @State private var toast: Toast?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var changedDays: Set<String> = []
    @State private var sentWeeks: [String] = []
    @State private var bank: Bank?
    @State private var dayOrigin: CGPoint?
    @State private var arrivals = 0
    /// FIT-335: what's being added to the day, and where its session is going.
    @State private var adding: Adding?
    @State private var dated: Dated?
    @State private var clearing = false
    /// TKL-1100: Coach Pro's paywall, from "Plan <client>'s next week from Claude".
    @State private var coachPaywall = false
    @Environment(Pro.self) private var pro
    @Environment(\.appMode) private var mode
    @Environment(\.openURL) private var openURL
    /// FIT-377: the note on the day's session, being written.
    @State private var noting = false
    @State private var noteText = ""

    /// FIT-336: a sheet for the week, and a change to it waiting on "Replace?" when it would overwrite planned days.
    @State private var weekSheet: WeekSheet?
    @State private var pending: Pending?
    /// FIT-337: the logged lift being corrected.
    @State private var correcting: Correcting?

    struct Correcting: Identifiable { var slug: String; var name: String; var id: String { slug } }

    enum Adding: String, Identifiable { case workout, run, copy; var id: String { rawValue } }
    enum WeekSheet: String, Identifiable { case repeating, program; var id: String { rawValue } }
    struct Pending { var days: [String: [SyncUnits.PlanRow]]; var replacing: Int; var done: String }
    enum Dated: String, Identifiable { case move, copy; var id: String { rawValue } }

    private var names: [String: String] { Dictionary(templates.map { ($0.slug, $0.name) }, uniquingKeysWith: { a, _ in a }) }
    private var client: Roster.Client? { roster.clients.first { $0.id == id } }
    private var today: String { SyncUnits.day(.now) }
    private var thisWeek: Bool { start == Week.start(of: .now) }
    private var week: [Date] { (0..<7).map { Calendar.current.date(byAdding: .day, value: $0, to: start)! } }

    private var clientWeek: some View {
        ScrollView {
            if let client {
                VStack(alignment: .leading, spacing: 20) {
                    // TKL-1100: the week's summary under the large name, not as a nav subtitle, which pins the title inline.
                    Text(summary(client)).font(.subheadline).foregroundStyle(Color.inkMuted)
                        .padding(.horizontal, 4).padding(.bottom, -8)
                        .accessibilityIdentifier("coach.client.summary")
                    UnsentCard(id: id, first: first, names: names) { said($0, done: "Sent") }
                    flags(client)
                    VStack(spacing: 12) {
                        // FIT-363: the week's actions are in the day's ⋯, so the bar shows only for another week.
                        if start != Week.start(of: .now) { WeekBar(start: start, go: { go(to: $0) }) }
                        strip(client)
                            // As Today's strip: seven dates across stay whole.
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .id(start)
                            .motionTransition(.push(from: forward ? .trailing : .leading))
                    }
                    .clipped()
                    // Swipe the strip to the next or previous week, as in Calendar.
                    .simultaneousGesture(WeekPaging.swipe { go(to: WeekPaging.week($0, from: start)) })
                    if sentWeeks.count > 1 {
                        ScrollView(.horizontal) {
                            HStack {
                                ForEach(Array(sentWeeks.enumerated()), id: \.element) { index, week in
                                    Button(Self.dayTitle(week)) {
                                        if let date = SyncUnits.date(ofKey: "plan#\(week)") { go(to: date) }
                                    }
                                    .buttonStyle(.secondary)
                                    .modifier(CoachEntrance(index: index))
                                }
                            }
                        }
                        .accessibilityLabel("Updated weeks")
                    }
                    VStack(alignment: .leading, spacing: 20) {
                        dayCard(client)
                    }
                    .bankSource { dayOrigin = $0 }
                    .animation(reduceMotion ? nil : .settle, value: client.units["log#\(day)"])
                    claudeRow
                }
                .padding(.horizontal, 20).padding(.top, 4).padding(.bottom, 32)
            }
        }
    }

    var body: some View {
        // TKL-1100 (TKL-1089 design): no initials bubble over the name it repeats, and the week is the screen's own
        // scroll view, so the large title moves into the bar as it scrolls.
        clientWeek
        .banking(bank, onArrival: land) {
            Label("Sent", systemImage: "checkmark")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(.regularMaterial, in: .capsule)
        }
        .sensoryFeedback(.tap, trigger: arrivals)
        .screenBackground()
        // FIT-374: their latest, so "a newer copy" can be seen where it's said.
        .refreshable {
            do {
                try await roster.reload(id, coach: account.user?.uid ?? "", names: names)
            } catch {
                toast = Toast(text: "Couldn’t load \(first)’s week")
            }
        }
        // FIT-367: their name as the screen's large title, which goes inline as the week scrolls (TKL-1100), and their progress and
        // messages in the toolbar, as a native detail screen has them.
        .navigationTitle(client?.name ?? "")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            if let client {
                ToolbarItemGroup(placement: .primaryAction) {
                    // FIT-337: their goals, lifts, weeks, check-ins and profile.
                    NavigationLink(value: ClientProgressScreen.Ref(client: id)) { Image(systemName: "chart.line.uptrend.xyaxis") }
                        .accessibilityLabel("\(client.name)’s progress")
                    // FIT-331: every message with them, all days, in one conversation, opened on the day shown; what's
                    // sent belongs to that day.
                    NavigationLink(value: DayThread.Ref(client: id, day: day)) { Image(systemName: "bubble.left.and.bubble.right") }
                        .accessibilityLabel("Messages with \(client.name)")
                }
            }
        }
        .overlay(alignment: .bottom) { ToastView(toast: $toast).padding(.bottom, 24) }
        .sheet(isPresented: $coachPaywall) { PaywallView(plan: .coach) }
        // FIT-339: removed (from their progress screen): back to the list.
        .onChange(of: client == nil) { _, gone in if gone && roster.loaded { dismiss() } }
        .sheet(item: $adding) { adding in
            let date = SyncUnits.date(ofKey: "plan#\(day)") ?? .now
            let latest = { roster.clients.first { $0.id == id } }
            switch adding {
            case .workout:
                let units = latest()?.units ?? [:]
                // FIT-379: several in one trip.
                ExercisePicker(title: "Add exercises", excluding: Set(ClientDay.plan(units, day).compactMap(\.template)),
                               settings: ClientDay.settings(units), uses: ClientDay.uses(units), onPickMany: { slugs in
                    guard let client = latest() else { return }
                    send(day, rows: ClientDay.exercises(slugs, on: date, after: ClientDay.plan(client.units, day)), client)
                }, onPick: { _ in })
            case .copy:
                CopySessionSheet(client: id, day: day, names: names) { rows in
                    guard let client = latest() else { return }
                    let copied = ClientDay.appended(ClientDay.shifted(rows, to: date, fresh: true), to: ClientDay.plan(client.units, day))
                    send(day, rows: copied, client, done: "Copied to \(Self.dayTitle(day))")
                }
            case .run:
                PlanRunSheet(day: day) { kind, miles in
                    guard let client = latest() else { return }
                    send(day, rows: ClientDay.run(kind, miles: miles, on: date, after: ClientDay.plan(client.units, day)), client,
                         done: "Run added")
                }
            }
        }
        .sheet(item: $correcting) { lift in
            let log = client.map { ClientDay.log($0.units, day) } ?? []
            CorrectSetsSheet(name: lift.name, sets: log.filter { $0.kind == .workout && $0.template == lift.slug }.sorted { $0.at < $1.at }) { fixes in
                guard let client = roster.clients.first(where: { $0.id == id }) else { return }
                var rows = ClientDay.log(client.units, day)
                for (set, fix) in fixes { rows = ClientDay.fixed(rows, id: set, fix) }
                sendLog(day, rows: rows, client)
            }
        }
        .sheet(item: $weekSheet) { sheet in
            switch sheet {
            case .repeating:
                RepeatWeekSheet { weeks, progress in
                    guard let client = roster.clients.first(where: { $0.id == id }) else { return }
                    let week = ClientWeek.days(client.units, sunday: start)
                    propose(ClientWeek.repeated(week, weeks: weeks, progress: progress), client,
                            done: "Repeated for \(weeks) week\(weeks == 1 ? "" : "s")")
                }
            case .program:
                StartProgramSheet(from: max(Calendar.current.startOfDay(for: .now), start)) { ready, from in
                    guard let client = roster.clients.first(where: { $0.id == id }) else { return }
                    let profile = client.units["profile"].flatMap { try? SyncUnits.decode(SyncUnits.ProfileBody.self, $0) }
                    let logs = client.units.keys.filter { $0.hasPrefix("log#") }.flatMap { ClientDay.log(client.units, String($0.dropFirst(4))) }
                    propose(ClientWeek.program(ready, from: from, profile: profile, logs: logs, templates: templates), client,
                            done: "\(ready.name) starts \(Self.dayTitle(SyncUnits.day(from)))")
                }
            }
        }
        .confirmationDialog(pending.map { "Replace \($0.replacing) planned day\($0.replacing == 1 ? "" : "s")?" } ?? "",
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), titleVisibility: .visible) {
            Button("Replace", role: .destructive) {
                if let pending, let client = roster.clients.first(where: { $0.id == id }) { sendAll(pending.days, client, done: pending.done) }
                pending = nil
            }
        } message: {
            Text("Those days already have a session; this puts the new one in its place.")
        }
        .sheet(item: $dated) { dated in
            PlanDaySheet(title: dated == .move ? "Move to Another Day" : "Copy to Another Day", from: day) { target in
                guard let client = roster.clients.first(where: { $0.id == id }) else { return }
                place(client, at: target, move: dated == .move)
            }
        }
        .animation(.settle, value: toast)
        .animation(reduceMotion ? nil : .settle, value: editorDay == day)
        .task(id: "\(day) \(client?.units["plan#\(day)"]?.hashValue ?? 0)") {
            withMotion(.settle) {
                editor = client.map { ClientDay.Editor(ClientDay.plan($0.units, day), templates: templates) }
                editorDay = day
            }
        }
    }

    @ViewBuilder private func flags(_ client: Roster.Client) -> some View {
        if !client.week.flags.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(client.week.flags.enumerated()), id: \.offset) { index, flag in
                    // FIT-367: accessibility sizes put Reply under the note, so the note keeps the card's width.
                    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                        : AnyLayout(HStackLayout(spacing: 12))
                    let row = layout {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            FlagDot(kind: flag.kind)
                            Text(flag.text).font(.body).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if flag.day != nil { Text("Reply").font(.subheadline.weight(.semibold)).foregroundStyle(Plate.current.mark) }
                    }
                    .padding(.vertical, 14).contentShape(.rect)
                    if let day = flag.day {
                        NavigationLink(value: DayThread.Ref(client: id, day: day)) { row }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("coach.flagReply")
                    } else {
                        row
                    }
                    // FIT-362: from what hurts to the session it changes.
                    if flag.kind == .pain, let next = ClientDay.nextSession(client.units, from: today) {
                        Button { open(next) } label: {
                            Label(Self.changeTitle(next), systemImage: "slider.horizontal.3")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(Plate.current.mark)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        .padding(.leading, typeSize.isAccessibilitySize ? 0 : 22).padding(.bottom, 14)
                    }
                    if index < client.week.flags.count - 1 { Divider() }
                }
            }
            .padding(.horizontal, 16)
            .cardBackground()
        }
    }

    /// "3 of 4 this week", or the week shown's own count: "Nov 2 – 8 · 2 of 3 done".
    private func summary(_ client: Roster.Client) -> String {
        if thisWeek {
            return client.week.planned == 0 ? "Nothing planned this week" : "\(client.week.done) of \(client.week.planned) this week"
        }
        let days = week.map { SyncUnits.day($0) }
        let done = days.filter { ClientDay.trained(client.units, $0) }.count
        let planned = days.filter { ClientDay.trained(client.units, $0) || ClientDay.planned(client.units, $0) }.count
        return planned == 0 ? "Nothing planned" : "\(done) of \(planned) done"
    }

    /// FIT-362: a day in any week, opened as if picked on its strip.
    private func open(_ key: String) {
        guard let date = SyncUnits.date(ofKey: "plan#\(key)") else { return }
        let sunday = Week.start(of: date)
        forward = sunday >= start
        withAnimation(.settle) {
            start = sunday
            day = key
        }
    }

    /// TKL-1100 (TKL-1089 design): Coach Pro where it helps: planning this client's next week from Claude. Without
    /// it, a Coach Pro pill and the paywall; with it, Claude, where nothing changes until the coach agrees.
    @ViewBuilder private var claudeRow: some View {
        if Pilot.sellsPro, mode.offers(.coach) {
            Button {
                if pro.coachPro, let url = Self.claudeURL(client?.name ?? first) { openURL(url) } else { coachPaywall = true }
            } label: {
                // TKL-1100: at accessibility sizes the text takes the full width and the pill goes under it.
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                    : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    if !typeSize.isAccessibilitySize {
                        Image(systemName: "sparkles").font(.body.weight(.semibold)).foregroundStyle(Plate.current.mark)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Self.claudeTitle(first)).font(.subheadline.weight(.semibold))
                        Text(pro.coachPro ? "Open Claude; nothing changes until you agree" : "Claude proposes, you agree, it lands here")
                            .font(.footnote).foregroundStyle(Color.inkMuted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if pro.coachPro {
                        Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.inkFaint)
                            .accessibilityHidden(true)
                    } else {
                        ProPill(title: "Coach Pro")
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 14)
                .frame(minHeight: 60)
                .background(Color.fill, in: .rect(cornerRadius: 18))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("coach.planFromClaude")
        }
    }

    /// "Friday": a day's weekday, also for today and tomorrow, so an action says which day it changes.
    private static func weekday(_ key: String) -> String? {
        SyncUnits.date(ofKey: "plan#\(key)")?.formatted(.dateTime.weekday(.wide))
    }

    /// TKL-1100 (TKL-1089 design): the note card's action names the day it changes, whichever day is picked.
    static func changeTitle(_ key: String) -> String {
        weekday(key).map { "Change \($0)’s session" } ?? "Change the next session"
    }

    /// TKL-1100: what a rest day says under its title.
    static func restLine(_ key: String) -> String {
        weekday(key).map { "Nothing planned for \($0)." } ?? "Nothing planned."
    }

    static func claudeTitle(_ first: String) -> String { "Plan \(first)’s next week from Claude" }

    /// Claude with the ask already typed; the Barbrabell connector proposes, and nothing changes until the coach agrees.
    static func claudeURL(_ name: String) -> URL? {
        var components = URLComponents(string: "https://claude.ai/new")
        components?.queryItems = [URLQueryItem(name: "q", value: "Plan \(name)’s next week in Barbrabell")]
        return components?.url
    }

    /// To another week, on the same weekday as the day picked; on this week, today.
    private func go(to sunday: Date) {
        guard sunday != start else { return }
        let picked = week.firstIndex { SyncUnits.day($0) == day } ?? 0
        forward = sunday > start
        withAnimation(.settle) {
            start = sunday
            day = sunday == Week.start(of: .now) ? today : SyncUnits.day(Calendar.current.date(byAdding: .day, value: picked, to: sunday)!)
        }
    }

    /// Sunday to Saturday, as on Today: a dot under a day they trained, a ring under one still to do.
    private func strip(_ client: Roster.Client) -> some View {
        HStack(spacing: 0) {
            ForEach(week, id: \.self) { date in
                let key = SyncUnits.day(date)
                Button { withAnimation(.tap) { day = key } } label: {
                    VStack(spacing: 6) {
                        Text(date.formatted(.dateTime.weekday(.narrow))).font(.caption).foregroundStyle(Color.inkMuted)
                        Text(date.formatted(.dateTime.day())).font(.body.weight(key == day ? .semibold : .regular)).monospacedDigit()
                            .foregroundStyle(key == day ? Color.surface : key == today ? Plate.current.mark : Color.ink)
                            .frame(width: 34, height: 34)
                            .background(key == day ? Color.ink : .clear, in: .circle)
                            // What's sent lands on the day it changed (the avatar it flew to went, TKL-1100).
                            .bankTarget(key == day ? "day" : "day.\(key)")
                        Group {
                            if ClientDay.trained(client.units, key) {
                                Circle().fill(Color.ink)
                            } else if ClientDay.planned(client.units, key) {
                                Circle().strokeBorder(Color.inkFaint, lineWidth: 1.5)
                            } else {
                                Color.clear
                            }
                        }
                        .frame(width: 5, height: 5)
                        .background {
                            if changedDays.contains(key) {
                                Circle().fill(Plate.current.mark.opacity(0.3)).frame(width: 15, height: 15)
                                    .transition(.scale.combined(with: .opacity))
                            }
                        }
                        .animation(reduceMotion ? nil : .settle, value: changedDays.contains(key))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("coach.day.\(key)")
            }
        }
    }

    @ViewBuilder private func dayCard(_ client: Roster.Client) -> some View {
        let log = ClientDay.log(client.units, day)
        let lifts = ClientDay.lifts(log, names: names)
        if !lifts.isEmpty {
            let estimates = Training.estimated1RMs(ClientProgress.sets(client.units, patterns: [:]).filter {
                SyncUnits.day($0.date) == day
            })
            // FIT-367: the day's name over what they logged, as over a planned day.
            Label(Self.dayTitle(day), systemImage: "checkmark.circle.fill").font(.headline).padding(.horizontal, 4)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(lifts.enumerated()), id: \.element.slug) { index, lift in
                    // FIT-337: a set logged wrong is corrected here, as on the dashboard (FIT-200).
                    Button { correcting = Correcting(slug: lift.slug, name: lift.name) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(lift.name).font(.headline)
                            Spacer(minLength: 8)
                            VStack(alignment: .trailing, spacing: 3) {
                                Text(lift.sets)
                                if let max = estimates[lift.slug] {
                                    Text("Est. \(Coach.number(max.rounded())) lb").font(.caption)
                                }
                            }
                            .font(.subheadline).foregroundStyle(Color.inkMuted)
                            .monospacedDigit().multilineTextAlignment(.trailing)
                            .contentTransition(reduceMotion ? .opacity : .numericText())
                            Image(systemName: "pencil").font(.footnote).foregroundStyle(Color.inkFaint)
                        }
                        .padding(.vertical, 14).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Correct what was logged")
                    .accessibilityIdentifier("coach.correct.\(lift.slug)")
                    if index < lifts.count - 1 { Divider() }
                }
            }
            .padding(.horizontal, 20)
            .cardBackground()
        } else if editorDay != day {
            Color.clear.frame(height: 80)
        } else if let session = editor?.session {
            // A day gone by is as it was planned; today and later can change, and move, copy or clear (FIT-335).
            if day >= today { dayBar(client) }
            if let note = ClientDay.sessionNote(ClientDay.plan(client.units, day)) { SessionNote(text: note) }
            SessionList(session: session, names: names, previous: [:], checked: nil,
                        onEdit: day >= today ? { save($0, client) } : nil)
                .padding(.horizontal, 20).padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardBackground()
            if day < today { Text("Not logged").font(.subheadline).foregroundStyle(Color.inkMuted).padding(.horizontal, 4) }
        } else {
            // TKL-1100 (TKL-1089 design): a rest day says which day, and from today on offers Add a session (a workout
            // or a run, FIT-335) and Copy a day (another of their days, or another client's, FIT-379).
            VStack(alignment: .leading, spacing: 8) {
                Text("Rest day").font(.title3.weight(.bold))
                Text(Self.restLine(day)).font(.subheadline).foregroundStyle(Color.inkMuted)
                if day >= today {
                    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
                    layout {
                        Menu {
                            Button("Workout", systemImage: "dumbbell") { adding = .workout }
                            Button("Run", systemImage: "figure.run") { adding = .run }
                        } label: {
                            Text("Add a session").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.fill)
                        .accessibilityIdentifier("coach.addSession")
                        Button { adding = .copy } label: { Text("Copy a day").frame(maxWidth: .infinity) }
                            .buttonStyle(.fill)
                            .accessibilityIdentifier("coach.copyDay")
                    }
                    .padding(.top, 6)
                }
            }
            .padding(20).frame(maxWidth: .infinity, alignment: .leading).cardBackground()
        }
    }

    /// FIT-335: what can be done to the whole day: move it, copy it, add a run, or clear it.
    private func dayBar(_ client: Roster.Client) -> some View {
        HStack {
            Text(Self.dayTitle(day)).font(.headline)
            Spacer()
            Menu {
                Button("Move to Another Day", systemImage: "calendar") { dated = .move }
                Button("Copy to Another Day", systemImage: "plus.square.on.square") { dated = .copy }
                Button("Add a Run", systemImage: "figure.run") { adding = .run }
                // FIT-377: one short instruction they see with the session.
                let note = ClientDay.sessionNote(ClientDay.plan(client.units, day))
                Button(note == nil ? "Add a Note for \(first)" : "Change the Note", systemImage: "text.quote") {
                    noteText = note ?? ""
                    noting = true
                }
                Divider()
                Button("Clear Day", systemImage: "trash", role: .destructive) { clearing = true }
                // FIT-363: the week's actions here too, so there's one ⋯.
                Section("This Week") { weekActions(client) }
            } label: {
                Image(systemName: "ellipsis").font(.body.weight(.semibold)).foregroundStyle(Color.inkMuted)
                    .frame(width: 44, height: 32).background(Color.fill, in: .capsule)
            }
            .accessibilityLabel("Change \(Self.dayTitle(day))")
            .accessibilityIdentifier("coach.dayActions")
        }
        .padding(.horizontal, 4)
        .confirmationDialog("Clear \(Self.dayTitle(day))?", isPresented: $clearing, titleVisibility: .visible) {
            Button("Clear Day", role: .destructive) { send(day, rows: [], client, done: "Cleared \(Self.dayTitle(day))") }
        } message: {
            Text("Its session comes off their plan.")
        }
        .alert("Note on \(Self.dayTitle(day))", isPresented: $noting) {
            TextField("Keep the bar speed up", text: $noteText)
            Button("Send") {
                guard let latest = roster.clients.first(where: { $0.id == id }) else { return }
                let said = noteText.trimmingCharacters(in: .whitespacesAndNewlines)
                send(day, rows: ClientDay.noted(ClientDay.plan(latest.units, day), said), latest, done: said.isEmpty ? "Note removed" : "Note sent")
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(first) sees it with the session on Today and when they start it.")
        }
    }

    static func dayTitle(_ day: String) -> String {
        let date = SyncUnits.date(ofKey: "plan#\(day)") ?? .now
        return Calendar.current.isDateInToday(date) ? "Today" : date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }

    /// Move or copy the day's session to `target`, after anything already planned there.
    private func place(_ client: Roster.Client, at target: Date, move: Bool) {
        let key = SyncUnits.day(target)
        guard key != day else { return }
        let rows = ClientDay.plan(client.units, day)
        let landed = ClientDay.appended(ClientDay.shifted(rows, to: target, fresh: !move), to: ClientDay.plan(client.units, key))
        let name = Self.dayTitle(key)
        guard move else {
            send(key, rows: landed, client, done: "Copied to \(name)")
            return
        }
        let source = day
        let sourceKey = "plan#\(source)"
        let original = client.units[sourceKey]
        let coach = account.user?.uid ?? ""
        changedDays = [source, key]
        Task {
            let copied = await roster.send(["plan#\(key)": SyncUnits.encode(landed)], to: id, coach: coach, names: names)
            guard case .sent = copied else {
                showDelivery(copied, done: nil, days: [])
                return
            }
            guard roster.clients.first(where: { $0.id == id })?.units[sourceKey] == original else {
                showDelivery(copied, done: "Copied to \(name). The original was edited.", days: [key])
                return
            }
            let cleared = await roster.send([sourceKey: nil], to: id, coach: coach, names: names)
            showDelivery(cleared, done: "Moved to \(name)", days: [source, key])
        }
    }


    /// The day as changed by hand, sent to their phone.
    private func save(_ session: SessionPlan, _ client: Roster.Client) {
        guard let editor else { return }
        send(day, rows: editor.save(session), client)
    }

    /// A day's plan as it now is, sent to their phone (none clears it). `done` is said once it's sent.
    private func send(_ day: String, rows: [SyncUnits.PlanRow], _ client: Roster.Client, done: String? = nil) {
        sendAll([day: rows], client, done: done)
    }

    /// Days' plans as they now are, sent to their phone.
    private func sendAll(_ days: [String: [SyncUnits.PlanRow]], _ client: Roster.Client, done: String? = nil) {
        let affected = days.keys.sorted()
        deliver(days.map { (key: "plan#\($0.key)", body: $0.value.isEmpty ? nil : SyncUnits.encode($0.value)) },
                client, done: done ?? "Sent", days: affected)
    }

    /// FIT-337: a day's log as corrected, sent to their phone.
    private func sendLog(_ day: String, rows: [SyncUnits.LogRow], _ client: Roster.Client) {
        deliver([(key: "log#\(day)", body: rows.isEmpty ? nil : SyncUnits.encode(rows))], client, done: "Corrected")
    }

    /// Units as they now are, sent to their phone (FIT-374: or marked unsent, with Retry).
    private func deliver(_ units: [(key: String, body: String?)], _ client: Roster.Client, done: String?,
                         days: [String] = []) {
        let units = Dictionary(units.map { ($0.key, $0.body) }, uniquingKeysWith: { _, b in b })
        changedDays = Set(days)
        Task {
            let result = await roster.send(units, to: id, coach: account.user?.uid ?? "", names: names)
            showDelivery(result, done: done, days: days)
        }
    }

    private func showDelivery(_ result: Roster.Sent, done: String?, days: [String]) {
        said(result, done: done)
        guard case .sent = result, !days.isEmpty else {
            changedDays = []
            return
        }
        sentWeeks = CoachMotion.weeks(for: days)
        if let flight = Bank.flight(to: "day", from: dayOrigin, reduceMotion: reduceMotion) {
            bank = flight
        } else {
            bank = nil
            arrivals += 1
            changedDays = []
        }
    }

    private func land(_ id: Bank.ID) {
        guard bank?.id == id else { return }
        arrivals += 1
        withAnimation(.out) {
            bank = nil
            changedDays = []
        }
    }

    private func said(_ sent: Roster.Sent, done: String?) {
        switch sent {
        case .sent: if let done { toast = Toast(text: done) }
        case .theirsWasNewer: toast = Toast(text: "\(first)’s phone had a newer copy, shown here")
        case .failed: toast = Toast(text: "Couldn’t send that to \(first)")
        }
    }

    private var first: String { client?.person.name.map { $0.split(separator: " ").first.map(String.init) ?? $0 } ?? "your client" }

    /// FIT-336: what can be done to the whole week shown, from today on.
    @ViewBuilder private func weekActions(_ client: Roster.Client) -> some View {
        let week = ClientWeek.days(client.units, sunday: start)
        if !week.isEmpty {
            Button("Copy to Next Week", systemImage: "arrow.right.square") {
                propose(ClientWeek.repeated(week, weeks: 1, progress: false), client, done: "Copied to next week")
            }
            Button("Copy to Next Week, +5 lb", systemImage: "arrow.up.right.square") {
                propose(ClientWeek.repeated(week, weeks: 1, progress: true), client, done: "Copied to next week, 5 lb heavier")
            }
            Button("Repeat for More Weeks…", systemImage: "repeat") { weekSheet = .repeating }
            Button("Make It a Deload Week", systemImage: "arrow.down.right.circle") {
                let days = week.filter { $0.key >= today }.mapValues(ClientWeek.deloaded)
                sendAll(days, client, done: "Deload week")
            }
            .disabled(!week.keys.contains { $0 >= today })
        }
        Button("Start a Program…", systemImage: "list.bullet.rectangle") { weekSheet = .program }
        if week.keys.contains(where: { $0 >= today }) {
            Divider()
            Button("Clear This Week", systemImage: "trash", role: .destructive) {
                sendAll(week.filter { $0.key >= today }.mapValues { _ in [] }, client, done: "Week cleared")
            }
        }
    }

    /// New plans for days, sent at once, or after "Replace?" when some of those days already have a session.
    private func propose(_ days: [String: [SyncUnits.PlanRow]], _ client: Roster.Client, done: String) {
        // Only today and later: what's gone by is as it was.
        let days = days.filter { $0.key >= today }
        guard !days.isEmpty else { toast = Toast(text: "Those days have gone by"); return }
        let replacing = days.keys.filter { !ClientDay.plan(client.units, $0).isEmpty }.count
        if replacing == 0 { sendAll(days, client, done: done) } else { pending = Pending(days: days, replacing: replacing, done: done) }
    }
}
