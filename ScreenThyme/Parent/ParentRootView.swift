import BugFilerUI
import SwiftUI
import ThymeCore

struct ParentRootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        TabView {
            Tab("Kids", systemImage: "person.2") { ParentHomeView() }
            Tab("Alerts", systemImage: "bell") { AlertsView() }
                .badge(model.unseenAlerts)
            Tab("Places", systemImage: "map") { PlacesView() }
            Tab("Settings", systemImage: "gear") { ParentSettingsView() }
        }
        // While open, poll every 30 s on top of push-triggered fetches (PLAN.md §4.3).
        .task {
            while !Task.isCancelled {
                await model.refresh(.poll)
                await AppCatalog.shared.lookUp(model.data.kids.keys.flatMap { model.data.items(for: $0).values })
                await model.alertFeed.listIssues(with: model.bugFiler, store: model.store)
                try? await Task.sleep(for: .seconds(30))
            }
        }
        // Summaries of the apps and websites that have none (`AppSummary`), when this phone writes them; apart from
        // the poll above, which a summary's page load and Apple Intelligence would hold up.
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                await model.summarizeNewApps()
                try? await Task.sleep(for: .seconds(45))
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
                CatchUpNoticeView()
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
                    VStack(alignment: .leading, spacing: 6) {
                        // Every half minute too, so the time left counts down between pages.
                        TimelineView(.periodic(from: .now, by: 30)) { context in
                            progress(now: context.date)
                        }
                        Text("Kids, limits and history may be missing until it finishes; changes to Screen Time and rules wait until then.")
                    }
                } icon: {
                    ProgressView()
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        }
    }

    /// "Syncing with iCloud: 62%", a bar, the time left while the app is open and how far it has come
    /// (`RebuildProgress`); just "Syncing with iCloud." until the first page.
    @ViewBuilder private func progress(now: Date) -> some View {
        if let progress = model.data.rebuildProgress, let fraction = progress.fraction(now: now) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Syncing with iCloud: \(fraction.formatted(.percent.precision(.fractionLength(0))))")
                    .foregroundStyle(.primary)
                ProgressView(value: fraction)
                Text(progress.remaining(now: now)
                    .map { "\(RebuildProgress.describe(remaining: $0)) left while ScreenThyme is open" }
                     ?? "Working out the time left")
                    .foregroundStyle(.primary)
                Text(fetched(progress))
            }
            .monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
        } else {
            Text("Syncing with iCloud.")
                .foregroundStyle(.primary)
        }
    }

    /// "22,800 records so far, up to Jun 24"
    private func fetched(_ progress: RebuildProgress) -> String {
        let records = "\(progress.records.formatted()) records so far"
        guard let last = progress.lastChange else { return records }
        return "\(records), up to \(last.formatted(.dateTime.month(.abbreviated).day()))"
    }
}

/// Shown while a fetch brings a backlog of changes, after the app wasn't open for a while: the cards fill in as it
/// arrives, and may be missing the latest use until it ends.
struct CatchUpNoticeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let notice = SyncStatus.catchUp(syncedAt: model.lastSyncAt, isCatchingUp: model.isCatchingUp,
                                           isOffline: model.isOffline, isRebuilding: model.data.isRebuilding) {
            Section {
                Label {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(notice.headline)
                        Text(notice.detail(relative: Format.relative))
                    }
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
        // Not from the previous launch's copy: the phones may have reported newer builds since.
        if model.hasFetchedThisLaunch, !check.isEmpty, let latest = check.latest {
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
        let hidden = model.data.categoryMoves
        let top = timeline.attributed.filter { items[$0.key].map { !hidden.isHidden($0, in: items) } ?? true }
            .sorted { $0.value.seconds > $1.value.seconds }.prefix(3)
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
                    Text("In use").fixedSize()
                    if let item = live.probableItem {
                        Text("·")
                        ItemName(item: items[item], showIcon: false)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        if let since = live.probableSince {
                            Text("for \(Format.minutes(max(1, Int((Date().timeIntervalSince(since) / 60).rounded()))))")
                                .lineLimit(1)
                                .layoutPriority(1)
                        }
                    }
                } else if let last = live.lastActiveAt ?? model.data.lastFireAt[kid.id] {
                    Text("Idle · last active \(Format.relative(last))").foregroundStyle(.secondary)
                } else {
                    Text("No use today").foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                LastHeardLabel(at: model.lastHeard(kid: kid.id))
            }
            .font(.subheadline)
            if let mode = model.modeNow(kid: kid.id) {
                ModeLabel(now: mode, policies: model.data.familyPolicies.all, placeName: model.placeName).font(.subheadline)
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

/// How long ago a kid's phone was last heard from, as a circular arrow and a short time ("5 min"), or "never".
private struct LastHeardLabel: View {
    let at: Date?

    var body: some View {
        // The age counts up even when nothing new arrives.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let age = at.map { HealthEvaluator.shortAge(since: $0, now: context.date) }
            HStack(spacing: 2) {
                Image(systemName: "arrow.clockwise")
                Text(age ?? "never").monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(age.map { $0 == "now" ? "Heard from just now" : "Heard from \($0) ago" }
                                ?? "Never heard from")
        }
        .fixedSize()
    }
}

struct KidDayView: View {
    @Environment(AppModel.self) private var model
    let kid: Kid
    @State private var day = DayKey(Date())
    /// The favorite policy being applied, or the override being changed (`FavoritePoliciesSection`).
    @State private var applying: OverrideChoice?

    var body: some View {
        let (_, timeline) = model.timeline(kid: kid.id, day: day)
        let items = model.data.items(for: kid.id)
        // A browser's time on a website is the site's. Apps in the Hidden category aren't listed, and their time
        // counts nowhere (`DayTotal`).
        let hidden = model.data.categoryMoves
        let used = timeline.attributed.filter { items[$0.key].map { !hidden.isHidden($0, in: items) } ?? true }
            .sorted { $0.value.seconds > $1.value.seconds }
        let mirrored = model.data.webMirrored(kid: kid.id, items: items, today: day)
        let total = DayTotal(timeline, items: items, policy: model.data.policy(on: day, kid: kid.id), mirrored: mirrored)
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
                LabeledContent("Apps (Apple's count)", value: Format.minutes(total.appMinutes))
                LabeledContent("Phone in use", value: Format.minutes(total.inUseMinutes))
                if total.uncountedMinutes > 0 {
                    LabeledContent("Uncounted", value: Format.minutes(total.uncountedMinutes))
                }
                if total.hiddenMinutes > 0 {
                    LabeledContent("Hidden", value: Format.minutes(total.hiddenMinutes))
                }
            } footer: {
                if model.data.policy(on: day, kid: kid.id).uncounted.isEmpty == false {
                    Text("Uncounted apps are left out of the day's total. Their time still shows under each one.")
                } else if total.hiddenMinutes > 0 {
                    Text("Apps in Settings › Categories › Hidden are left out of the day's total and every list.")
                }
            }
            if day == DayKey(Date()) { FavoritePoliciesSection(kid: kid, applying: $applying) }
            DayScheduleSection(kid: kid, day: day)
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
        .sheet(item: $applying) { OverrideSheet(kid: kid, choice: $0) }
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
            let details = AppDetails(item: item, items: items, policy: policy, exempt: exempt)
            // An app over a limit shows the limit even in Downtime: the limit is the more useful news.
            if let limit = details.limitReached(in: plan, policy: policy) {
                result[id] = .limit(name: limit.name)
                continue
            }
            let status = details.status(in: plan, policy: policy)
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

/// How parents' phones mark a kid's approval of their own request (PLAN.md §15.11).
enum SelfApproval {
    static let background = Color.orange.opacity(0.15)
}

/// An approval that may still be running, a parent's or the kid's own, with Change and End now (PLAN.md §15.12).
struct RunningGrantRow: View {
    @Environment(AppModel.self) private var model
    let grant: TimeGrant
    /// The request this answers is new to the parent (Alerts › Requests).
    var isNew = false
    /// The kid's note on the request, when it's shown here.
    var note: String?

    var body: some View {
        let kid = model.data.kids[grant.kidID]?.displayName ?? "Your kid"
        let item = grant.itemID.flatMap { model.data.items[$0] }
        let reason = RequestRow.describe(grant.reason, itemID: grant.itemID, policy: model.data.policy(for: grant.kidID),
                                        familyPolicies: model.data.familyPolicies.all)
        let amount = ShieldContext.describe(minutes: grant.givenMinutes)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if isNew { Circle().fill(.blue).frame(width: 8, height: 8).accessibilityLabel("New") }
                if let item { ItemName(item: item, name: AppCatalog.shared.name(of: item, in: model.data.items) ?? item.displayName) }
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
            if let note, note != grant.selfApproval { Text("\u{201C}\(note)\u{201D}").italic() }
            if let changed = grant.changed, let title = MoreTime.changeTitle(of: grant) {
                Text("\(title) at \(Format.time(changed.at)).").foregroundStyle(.secondary)
            }
            RunningGrantButtons(grant: grant)
        }
        .listRowBackground(grant.isSelfApproved ? SelfApproval.background : nil)
    }
}

/// Change and End now, side by side, for an approval that may still be running.
struct RunningGrantButtons: View {
    let grant: TimeGrant

    var body: some View {
        HStack {
            ChangeGrantButton(grant: grant)
            Spacer()
            EndGrantButton(grant: grant)
        }
    }
}

/// Changes how long a running approval lasts, longer or shorter (PLAN.md §15.12).
struct ChangeGrantButton: View {
    @Environment(AppModel.self) private var model
    let grant: TimeGrant
    @State private var changing = false

    var body: some View {
        let kid = model.data.kids[grant.kidID]?.displayName ?? "Your kid"
        Button("Change") { changing = true }
            .buttonStyle(.bordered)
            .sheet(isPresented: $changing) {
                ChangeTimeSheet(minutes: grant.minutes, reason: grant.reason, title: "Change the time",
                                header: "How long it lasts", confirm: "Change", footer: Self.footer(grant, kid: kid)) { minutes in
                    Task { await model.change(grant, to: minutes) }
                }
            }
    }

    static func footer(_ grant: TimeGrant, kid: String) -> String {
        let given = grant.isSelfApproved ? "\(kid) self-approved \(MoreTime.describe(minutes: grant.givenMinutes))"
            : "\(grant.by) gave \(MoreTime.describe(minutes: grant.givenMinutes))"
        let now = grant.changed == nil ? ""
            : ", now \(grant.minutes.map(MoreTime.length) ?? MoreTime.restPhrase(for: grant.reason))"
        return "\(given)\(now). The new time counts from when it started, so less than \(kid) has used ends it at once."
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

/// Under a waiting request: when the kid can approve it themself if no parent answers first (PLAN.md §15.11).
private struct SelfApprovalNotice: View {
    let request: TimeRequest
    let kid: String
    let rule: SelfApprovalRule

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            switch rule.availability(for: request, at: context.date) {
            case .never:
                EmptyView()
            case let .after(opens):
                Label("\(kid) can approve it themself at \(Format.time(opens)) if no parent answers",
                      systemImage: "timer")
                    .font(.caption).foregroundStyle(.secondary)
            case .now:
                Label("\(kid) can approve it themself now", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
            }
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
                if let apps = Self.limitApps(request.reason, itemID: request.itemID,
                                             policy: model.data.policy(for: request.kidID), items: model.data.items) {
                    Text("Limit covers: \(apps)").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            if let note = request.note {
                Text("\u{201C}\(note)\u{201D}").italic()
            }
            SelfApprovalNotice(request: request, kid: kid, rule: model.data.policy(for: request.kidID).selfApproval)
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
            ChangeTimeSheet(minutes: request.minutes, reason: request.reason, title: "Change the time",
                            header: "How much more time", confirm: "Approve",
                            footer: "\(kid) asked for \(MoreTime.describe(minutes: request.minutes)).") { minutes in
                answer(true, minutes)
            }
        }
    }

    private var reason: String {
        Self.describe(request.reason, itemID: request.itemID, policy: model.data.policy(for: request.kidID),
                      familyPolicies: model.data.familyPolicies.all)
    }

    /// A limit's time asked from an app (or a category's shield) lets only that through.
    private func forItemOnly(_ item: TrackedItem?) -> String {
        guard case .limit = request.reason, let item else { return "" }
        return item.kind == .category ? ", for this category only" : ", for this app only"
    }

    /// "during Bedtime", "over the Games limit". `familyPolicies` name the policy that prohibited an app.
    static func describe(_ reason: BlockReason, itemID: UUID?, policy: Policy,
                         familyPolicies: [UUID: FamilyPolicy] = [:]) -> String {
        switch reason {
        case let .downtime(id):
            let name = policy.downtime.first { $0.id == id }?.name ?? "Downtime"
            return itemID == nil ? "during \(name), for the whole phone" : "during \(name)"
        case let .limit(id): return policy.limits.first(where: { $0.id == id }).map { "over the \($0.name) limit" } ?? "over a deleted limit"
        case .blocked: return "for a blocked app"
        case let .prohibited(id):
            let name = familyPolicies[id]?.name
            return name.map { "for an app \($0) doesn't allow" } ?? "for an app its policy doesn't allow"
        case .breakTime: return itemID == nil ? "during a break, for the whole phone" : "during a break"
        case .alwaysAllow: return "to always allow it"
        }
    }

    /// For more time on a whole limit (no app named): what the limit covers, "Games, YouTube and 2 more". Nil for
    /// anything else, or a limit deleted since.
    static func limitApps(_ reason: BlockReason, itemID: UUID?, policy: Policy, items: [UUID: TrackedItem]) -> String? {
        guard itemID == nil, case let .limit(id) = reason, let limit = policy.limits.first(where: { $0.id == id }) else { return nil }
        if limit.allApps { return "All apps and websites" }
        let names = PolicyView.names(limit.items, items: items, groups: policy.groups)
        return names.isEmpty ? nil : names
    }

    private func answer(_ approved: Bool, _ minutes: Int?) {
        Task { await model.answer(request, approved: approved, minutes: minutes) }
    }
}

/// More or less time: approving a request with other than the kid asked for, or changing a running approval.
struct ChangeTimeSheet: View {
    @Environment(\.dismiss) private var dismiss
    let reason: BlockReason
    let title: String
    let header: String
    let confirm: String
    let footer: String
    let give: (Int?) -> Void
    @State private var minutes: Int?

    init(minutes: Int?, reason: BlockReason, title: String, header: String, confirm: String, footer: String,
         give: @escaping (Int?) -> Void) {
        self.reason = reason
        self.title = title
        self.header = header
        self.confirm = confirm
        self.footer = footer
        self.give = give
        _minutes = State(initialValue: minutes)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    MoreTimePicker(minutes: $minutes, restLabel: MoreTime.restLabel(for: reason))
                } header: {
                    Text(header)
                } footer: {
                    Text(footer)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(confirm) {
                        give(minutes)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
