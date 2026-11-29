import SwiftUI
import ThymeCore

struct ParentRootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        TabView {
            Tab("Kids", systemImage: "person.2") { ParentHomeView() }
            Tab("Alerts", systemImage: "bell") { AlertsView() }
            Tab("Places", systemImage: "map") { PlacesView() }
            Tab("Settings", systemImage: "gear") { ParentSettingsView() }
        }
        // While open, poll every 30 s on top of push-triggered fetches (PLAN.md §4.3).
        .task {
            while !Task.isCancelled {
                await model.refresh()
                await AppCatalog.shared.lookUp(model.data.kids.keys.flatMap { model.data.items(for: $0).values })
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }
}

/// One card per kid: live status, today's total, top apps, health (PLAN.md §4.8).
struct ParentHomeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            List {
                RebuildingNotice()
                OfflineNoticeView()
                OutdatedBuildsNotice()
                if model.config.family == nil {
                    Section {
                        Text("Set up your family in Settings, then send the invite to each kid's Apple Account.")
                    }
                }
                ForEach(model.data.sortedKids) { kid in
                    NavigationLink { KidDayView(kid: kid) } label: { KidCard(kid: kid) }
                }
            }
            .navigationTitle("Kids")
            .bugButton(help: .kids)
            .refreshable { await model.refresh() }
            .overlay {
                if model.data.kids.isEmpty && model.config.family != nil {
                    ContentUnavailableView("No kids yet", systemImage: "iphone",
                                           description: Text("Kids appear once their phone joins the family."))
                }
            }
        }
    }
}

/// Shown while the mirror is re-fetched from scratch (`FamilyData.isRebuilding`): until it ends, what's shown may be
/// incomplete and parents can't change policies or rules.
struct RebuildingNotice: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.data.isRebuilding {
            Section {
                Label {
                    Text("Syncing with iCloud. Kids, limits and history may be missing until it finishes; changes to Screen Time, rules and places wait until then.")
                } icon: {
                    ProgressView()
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        }
    }
}

/// Shown when a family phone runs an older ScreenThyme build than the newest one (`BuildCheck`), wherever that was
/// installed first. Settings › Phones lists every phone's build.
struct OutdatedBuildsNotice: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let check = model.buildCheck()
        if !check.isEmpty, let latest = check.latest {
            let names = check.behind.map(model.phoneName)
                + check.unknownKids.compactMap { model.data.kids[$0] }.map { "\($0.displayName)'s phone (build unknown, from before builds were reported)" }
            let list = names.formatted(.list(type: .and))
            Section {
                Label {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(list.prefix(1).uppercased() + list.dropFirst()
                             + (names.count == 1 ? " is" : " are") + " on an older build of ScreenThyme.")
                        Text("Newest: \(latest.build.summary), on \(model.phoneName(latest)).")
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "arrow.down.app")
                }
                .font(.subheadline)
                .foregroundStyle(.orange)
            }
        }
    }
}

/// Shown while iCloud can't be reached: the cards are from the last sync, except for kids connected nearby.
struct OfflineNoticeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let notice = SyncStatus.notice(syncedAt: model.lastSyncAt, isOffline: model.isOffline,
                                          kids: Set(model.data.kids.keys),
                                          nearby: Set(model.nearby.peers.compactMap(\.hello.kidID)),
                                          bluetoothOn: model.nearby.bluetoothProblem == nil) {
            Section {
                Label {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(notice.headline(time: Format.time))
                        if let hint = notice.hint { Text(hint) }
                    }
                } icon: {
                    Image(systemName: "icloud.slash")
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        }
    }
}

struct KidCard: View {
    @Environment(AppModel.self) private var model
    let kid: Kid

    var body: some View {
        let today = DayKey(Date())
        let (input, timeline) = model.timeline(kid: kid.id, day: today)
        let items = model.data.items(for: kid.id)
        let live = LiveStatus.compute(timeline, input: input, now: Date())
        let issues = model.healthIssues(for: kid)
        let top = timeline.attributed.sorted { $0.value.seconds > $1.value.seconds }.prefix(3)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Circle().fill(kid.color).frame(width: 10, height: 10)
                Text(kid.displayName).font(.headline)
                if kid.isTest { Text("TEST").font(.caption2.bold()).foregroundStyle(.orange) }
                Spacer()
                if let battery = model.battery(for: kid), battery.isRecent(now: Date()) {
                    BatteryLabel(reading: battery).font(.caption)
                }
                if model.nearby.isConnected(kid: kid.id) {
                    Label("Nearby", systemImage: "antenna.radiowaves.left.and.right")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Image(systemName: issues.contains(where: \.flagsCard) ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(issues.contains(where: \.flagsCard) ? .orange : .green)
            }
            HStack(spacing: 4) {
                if live.inUse {
                    Image(systemName: "dot.radiowaves.left.and.right").foregroundStyle(.green)
                    Text("In use")
                    if let item = live.probableItem {
                        Text("·")
                        ItemName(item: items[item], showIcon: false)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if let since = live.probableSince {
                            Text("for \(Format.minutes(max(1, Int((Date().timeIntervalSince(since) / 60).rounded()))))")
                        }
                    }
                } else if let last = live.lastActiveAt ?? model.data.lastFireAt[kid.id] {
                    Text("Idle · last active \(Format.relative(last))").foregroundStyle(.secondary)
                } else {
                    Text("No use today").foregroundStyle(.secondary)
                }
            }
            .font(.subheadline)
            if let policy = model.data.storedPolicy(for: kid.id)?.current(at: Date()), policy.enabled {
                RuleSetBadge(policy: policy).font(.subheadline)
            }
            if let night = Overnight.rest(yesterday: model.timeline(kid: kid.id, day: today.adding(days: -1)).timeline.runs,
                                          today: timeline.runs, dayStart: today.start()) {
                Label("Not used \(Format.time(night.start)) – \(Format.time(night.end)) (\(Format.hours(night.duration)))",
                      systemImage: "moon.zzz")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            let mirrored = model.data.webMirrored(kid: kid.id, items: items, today: DayKey(Date()))
            let total = DayTotal(timeline, items: items, policy: model.data.policy(for: kid.id), mirrored: mirrored)
            Text("Today: \(Format.minutes(total.minutes))")
                .font(.subheadline.monospacedDigit())
            let selfApproved = model.data.grants.values.filter {
                $0.kidID == kid.id && $0.isSelfApproved && Calendar.current.isDateInToday($0.at)
            }.count
            if !model.delivery(for: kid.id).waiting(longerThan: AppModel.deliveryBadgeAfter, now: Date()).isEmpty {
                Label("Waiting for \(kid.displayName)'s phone", systemImage: "hourglass")
                    .font(.caption.bold())
                    .foregroundStyle(.orange)
            }
            if selfApproved > 0 {
                Label(selfApproved == 1 ? "Self-approved more time today" : "Self-approved more time \(selfApproved) times today",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.bold())
                    .foregroundStyle(.orange)
            }
            // Each row as tall as its icon and a gap: Apple's icons don't shrink with the caption font.
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(top), id: \.key) { id, usage in
                    HStack {
                        ItemName(item: items[id], iconSlot: 22)
                        Spacer()
                        Text(Format.minutes(usage.minutes)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .font(.caption)
                    .frame(minHeight: 26)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

struct KidDayView: View {
    @Environment(AppModel.self) private var model
    let kid: Kid
    @State private var day = DayKey(Date())

    var body: some View {
        let (_, timeline) = model.timeline(kid: kid.id, day: day)
        let items = model.data.items(for: kid.id)
        // A browser's time on a website is the site's.
        let used = timeline.attributed.sorted { $0.value.seconds > $1.value.seconds }
        List {
            Section {
                HStack {
                    Button { day = day.adding(days: -1) } label: { Image(systemName: "chevron.left") }
                    Spacer()
                    Text(day.start().formatted(date: .complete, time: .omitted))
                    Spacer()
                    Button { day = day.adding(days: 1) } label: { Image(systemName: "chevron.right") }
                        .disabled(day >= DayKey(Date()))
                }
                .buttonStyle(.borderless)
                let mirrored = model.data.webMirrored(kid: kid.id, items: items, today: day)
                let total = DayTotal(timeline, items: items, policy: model.data.policy(on: day, kid: kid.id), mirrored: mirrored)
                LabeledContent("Apps (Apple's count)", value: Format.minutes(total.appMinutes))
                LabeledContent("Phone in use", value: Format.minutes(total.inUseMinutes))
                if total.uncountedMinutes > 0 {
                    LabeledContent("Uncounted", value: Format.minutes(total.uncountedMinutes))
                }
            } footer: {
                if model.data.policy(on: day, kid: kid.id).uncounted.isEmpty == false {
                    Text("Uncounted apps are left out of the day's total. Their time still shows under each one.")
                }
            }
            let unmatched = model.unmatchedApps(for: kid)
            if !unmatched.toScan.isEmpty {
                Section {
                    UnmatchedNames(items: unmatched.toScan)
                } header: {
                    Text("Not installed")
                } footer: {
                    Text("Apple counted time under these apps this week, but they aren't installed on \(kid.displayName)'s phone: Apple also files time on an app's website under the app. Limit or block the website instead. Downtime and limits on their category or on all apps cover them too.")
                }
            }
            Section {
                NavigationLink { KidTimelineView(source: .family(kid), day: day) } label: {
                    Label("Day timeline", systemImage: "calendar.day.timeline.left")
                }
                NavigationLink { CategoryTimeView(source: .family(kid), day: day) } label: {
                    Label("Time by category", systemImage: "chart.bar.horizontal.page")
                }
                NavigationLink { PickupsView(kid: kid, day: day) } label: {
                    LabeledContent {
                        if let pickups = model.data.pickups(kid: kid.id, day: day) {
                            Text("\(pickups.pickups) · \(pickups.notifications)").monospacedDigit()
                        }
                    } label: {
                        Label("Pickups and notifications", systemImage: "iphone.gen3.radiowaves.left.and.right")
                    }
                }
                NavigationLink { PolicyHistoryView(kid: kid) } label: {
                    Label("Change history", systemImage: "clock.arrow.circlepath")
                }
            }
            let location = model.locationDay(kid: kid.id, day: day, timeline: timeline)
            Section {
                TimelineLanes(timeline: timeline, items: items, dayStart: day.start(), tint: kid.color,
                              location: location, placeName: model.name(of:))
            } footer: {
                Text("Apple counts each app's use between two of the phone's check-ins (every minute of use); each block puts that count on the minutes just before an on-time check-in. Fainter means the app was in use for only part of that time."
                     + (location == nil ? "" : " Colours show where the phone was: the day's five places with the most use, grey for the rest.")
                     + " An app's use under 2 min is left out; turn off Hide short use in the Day timeline to show it. Tap a block for times. Pinch to zoom.")
            }
            Section {
                UsageHeatmapView(tint: kid.color, placeName: model.name(of:), refresh: model.data.revision) { range in
                    let today = DayKey(Date())
                    let days = range.days(today: today, first: model.data.firstSampleDay(kid: kid.id))
                    return UsageHeatmap.build(today: today, now: Date(), days: days,
                                              stays: model.heatmapStays(kid: kid.id, days: days),
                                              samples: { model.data.samples(kid: kid.id, day: $0) },
                                              counts: { items[$0.itemID].map { $0.kind != .domain && !$0.isOverlay } ?? true })
                }
            } header: {
                Text("When")
            } footer: {
                Text("All apps. " + UsageHeatmapView.footer)
            }
            DayLocationsSection(kid: kid, day: day, location: location)
            Section("Apps and websites") {
                let shielded = day == DayKey(Date()) ? timeShielded(used.map(\.key), items: items)
                    : limitsReached(used.map(\.key), items: items)
                ForEach(used, id: \.key) { id, usage in
                    ItemDetailsLink(item: items[id]) {
                        LabeledContent {
                            HStack(spacing: 6) {
                                TimeShieldIcon(status: shielded[id])
                                Text(Format.minutes(usage.minutes)).monospacedDigit()
                            }
                        } label: { ItemName(item: items[id]) }
                    }
                }
            }
            Section {
                NavigationLink("Rules and health") { KidSettingsView(kid: kid) }
            }
        }
        .navigationTitle(kid.displayName)
        .bugButton(help: .kidDay)
        .refreshable { await model.refresh() }
    }

    /// The apps Downtime or a limit shields now, as worked out from what has synced, with why.
    private func timeShielded(_ ids: [UUID], items: [UUID: TrackedItem]) -> [UUID: AppDetails.Status] {
        let policy = model.data.policy(for: kid.id)
        guard policy.enabled else { return [:] }
        let plan = AppDetailsData.parentPlan(model.data, kid: kid.id, items: items, policy: policy)
        let exempt = Enforcer.exemptItems(items)
        var result: [UUID: AppDetails.Status] = [:]
        for id in ids {
            guard let item = items[id] else { continue }
            let status = AppDetails(item: item, items: items, policy: policy, exempt: exempt).status(in: plan, policy: policy)
            switch status {
            case .downtime, .limit: result[id] = status
            default: break
            }
        }
        return result
    }

    /// On an earlier day, the apps that went over a limit, by the policy in force at the day's end and that day's use
    /// and answers.
    private func limitsReached(_ ids: [UUID], items: [UUID: TrackedItem]) -> [UUID: AppDetails.Status] {
        let end = day.end().addingTimeInterval(-1)
        guard let policy = model.data.storedPolicy(for: kid.id, at: end)?.followingNewTokens(items: items), policy.enabled
        else { return [:] }
        let plan = AppDetailsData.parentPlan(model.data, kid: kid.id, items: items, policy: policy, now: end)
        let exempt = Enforcer.exemptItems(items)
        var result: [UUID: AppDetails.Status] = [:]
        for id in ids {
            guard let item = items[id], let limit = AppDetails(item: item, items: items, policy: policy, exempt: exempt)
                .limitReached(in: plan, policy: policy) else { continue }
            result[id] = .limit(name: limit.name)
        }
        return result
    }
}

/// The first few of a kid's unmatched apps, then how many more.
private struct UnmatchedNames: View {
    let items: [TrackedItem]

    var body: some View {
        ForEach(items.prefix(5)) { item in ItemName(item: item).font(.subheadline) }
        if items.count > 5 {
            Text("and \(items.count - 5) more").font(.subheadline).foregroundStyle(.secondary)
        }
    }
}

struct AlertsView: View {
    @Environment(AppModel.self) private var model
    @State private var kidFilter: UUID?

    var body: some View {
        let alerts = model.data.alerts.values
            .filter { kidFilter == nil || $0.kidID == kidFilter }
            .sorted { $0.at > $1.at }
        NavigationStack {
            List {
                Picker("Kid", selection: $kidFilter) {
                    Text("All").tag(UUID?.none)
                    ForEach(model.data.sortedKids) { Text($0.displayName).tag(UUID?.some($0.id)) }
                }
                let requests = model.data.openRequests.filter { kidFilter == nil || $0.kidID == kidFilter }
                if !requests.isEmpty {
                    Section("Asking for more time") {
                        ForEach(requests) { RequestRow(request: $0) }
                    }
                }
                let running = model.data.grants.values
                    .filter { (kidFilter == nil || $0.kidID == kidFilter) && $0.mightBeRunning(at: Date()) }
                    .sorted { $0.at > $1.at }
                if !running.isEmpty {
                    Section {
                        ForEach(running) { RunningGrantRow(grant: $0) }
                    } header: {
                        Text("More time running now")
                    } footer: {
                        Text("Time given today that may not have run out yet. End it and the kid's phone blocks again at its next minute of use, or at once when it's nearby.")
                    }
                }
                ForEach(alerts) { alert in
                    let selfApproved = TimeGrant.selfApproved(with: alert, from: model.data.grants.values)
                    VStack(alignment: .leading, spacing: 2) {
                        if selfApproved != nil {
                            Label("Self-approved, no parent answered", systemImage: "exclamationmark.triangle.fill")
                                .font(.caption.bold()).foregroundStyle(.orange)
                        }
                        // The caption above already marks a self-approval, so its title's ⚠️ isn't shown twice.
                        Text(selfApproved == nil ? alert.title : alert.listTitle).font(.headline)
                        // What it's about: older kid builds' requests name only the limit, not what the time is for.
                        if let item = alert.itemID.flatMap({ model.data.items[$0] }), !alert.namesItem(ItemName.plainName(for: item)) {
                            ItemName(item: item)
                        }
                        Text(alert.body)
                        if let request = TimeRequest.sent(with: alert, from: model.data.requests.values) {
                            let answer = model.data.grants[request.id]
                            Text(MoreTime.outcome(of: request, answer: answer))
                                .font(.subheadline)
                                .foregroundStyle(answer.map { $0.isSelfApproved || $0.approved && $0.minutes != request.minutes } == true
                                                 ? .orange : .secondary)
                        }
                        Text(alert.at.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .listRowBackground(selfApproved == nil ? nil : SelfApproval.background)
                }
            }
            .navigationTitle("Alerts")
            .bugButton(help: .alerts)
            .refreshable { await model.refresh() }
            .overlay {
                if alerts.isEmpty { ContentUnavailableView("No alerts", systemImage: "bell.slash") }
            }
        }
    }
}

/// How parents' phones mark a kid's approval of their own request (PLAN.md §15.11).
enum SelfApproval {
    static let background = Color.orange.opacity(0.15)
}

/// An approval that may still be running, a parent's or the kid's own, with End now (PLAN.md §15.12).
struct RunningGrantRow: View {
    @Environment(AppModel.self) private var model
    let grant: TimeGrant

    var body: some View {
        let kid = model.data.kids[grant.kidID]?.displayName ?? "Your kid"
        let item = grant.itemID.flatMap { model.data.items[$0] }
        let reason = RequestRow.describe(grant.reason, itemID: grant.itemID, policy: model.data.policy(for: grant.kidID))
        let amount = ShieldContext.describe(minutes: grant.minutes)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if let item { ItemName(item: item) }
                Spacer()
                Text(Format.relative(grant.at)).font(.caption).foregroundStyle(.secondary)
            }
            if let why = grant.selfApproval {
                Label("\(kid) self-approved \(amount) \(reason)", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text("\u{201C}\(why)\u{201D}").italic()
            } else {
                Text("\(grant.by) gave \(kid) \(amount) \(reason).")
            }
            EndGrantButton(grant: grant)
        }
        .listRowBackground(grant.isSelfApproved ? SelfApproval.background : nil)
    }
}

/// Ends a running approval, after asking.
struct EndGrantButton: View {
    @Environment(AppModel.self) private var model
    let grant: TimeGrant
    @State private var confirming = false

    var body: some View {
        let kid = model.data.kids[grant.kidID]?.displayName ?? "your kid"
        Button("End now", role: .destructive) { confirming = true }
            .buttonStyle(.bordered)
            .confirmationDialog("End this time now?", isPresented: $confirming, titleVisibility: .visible) {
                Button("End it now", role: .destructive) { Task { await model.end(grant) } }
            } message: {
                Text("What it let through is blocked again on \(kid)'s phone. The change history keeps both.")
            }
    }
}

/// A kid's request for more time, with the answers a parent can give.
struct RequestRow: View {
    @Environment(AppModel.self) private var model
    let request: TimeRequest
    @State private var changing = false

    var body: some View {
        let kid = model.data.kids[request.kidID]?.displayName ?? "Your kid"
        let item = request.itemID.flatMap { model.data.items[$0] }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if let item { ItemName(item: item) }
                Spacer()
                Text(Format.relative(request.at)).font(.caption).foregroundStyle(.secondary)
            }
            if request.reason == .alwaysAllow {
                Text("\(kid) asks for this app to be Always Allowed: it would work during Downtime and over limits.")
            } else {
                Text("\(kid) asks for \(ShieldContext.describe(minutes: request.minutes)) \(reason)\(forItemOnly(item)).")
            }
            if let note = request.note {
                Text("\u{201C}\(note)\u{201D}").italic()
            }
            if request.reason == .alwaysAllow {
                HStack {
                    Button("Always allow") { answer(true, nil) }
                        .buttonStyle(.borderedProminent)
                    Spacer()
                    Button("Decline", role: .destructive) { answer(false, nil) }
                        .buttonStyle(.bordered)
                }
            } else {
                HStack {
                    Button("Approve") { answer(true, request.minutes) }
                        .buttonStyle(.borderedProminent)
                    Button("Change") { changing = true }
                        .buttonStyle(.bordered)
                    Spacer()
                    Button("Decline", role: .destructive) { answer(false, nil) }
                        .buttonStyle(.bordered)
                }
            }
        }
        .sheet(isPresented: $changing) {
            ChangeTimeSheet(request: request, kid: kid) { minutes in answer(true, minutes) }
        }
    }

    private var reason: String {
        Self.describe(request.reason, itemID: request.itemID, policy: model.data.policy(for: request.kidID))
    }

    /// A limit's time asked from an app (or a category's shield) lets only that through.
    private func forItemOnly(_ item: TrackedItem?) -> String {
        guard case .limit = request.reason, let item else { return "" }
        return item.kind == .category ? ", for this category only" : ", for this app only"
    }

    /// "during Bedtime", "over the Games limit".
    static func describe(_ reason: BlockReason, itemID: UUID?, policy: Policy) -> String {
        switch reason {
        case let .downtime(id):
            let name = policy.downtime.first { $0.id == id }?.name ?? "Downtime"
            return itemID == nil ? "during \(name), for the whole phone" : "during \(name)"
        case let .limit(id): return "over the \(policy.limits.first { $0.id == id }?.name ?? "time") limit"
        case .blocked: return "for a blocked app"
        case .breakTime: return itemID == nil ? "during a break, for the whole phone" : "during a break"
        case .alwaysAllow: return "to always allow it"
        }
    }

    private func answer(_ approved: Bool, _ minutes: Int?) {
        Task { await model.answer(request, approved: approved, minutes: minutes) }
    }
}

/// Approving a request with more or less time than the kid asked for.
private struct ChangeTimeSheet: View {
    @Environment(\.dismiss) private var dismiss
    let request: TimeRequest
    let kid: String
    let give: (Int?) -> Void
    @State private var minutes: Int?

    init(request: TimeRequest, kid: String, give: @escaping (Int?) -> Void) {
        self.request = request
        self.kid = kid
        self.give = give
        _minutes = State(initialValue: request.minutes)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    MoreTimePicker(minutes: $minutes, restLabel: MoreTime.restLabel(for: request.reason))
                } header: {
                    Text("How much more time")
                } footer: {
                    Text("\(kid) asked for \(MoreTime.describe(minutes: request.minutes)).")
                }
            }
            .navigationTitle("Change the time")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Approve") {
                        give(minutes)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
