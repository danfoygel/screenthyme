import BugFilerUI
import SwiftUI
import ThymeBugs
import ThymeCore

/// The parent's Alerts tab in five parts (PLAN.md §15.18): Edits (every kid's change history), Requests (open ones to
/// answer, time running now, answered ones), Alerts (what kids' phones flagged), New (apps and websites a kid used for
/// the first time, each opening its details) and Bugs (the family's reports). Each
/// part's chip counts what's new since this phone last showed it, leaving out this parent's own; the tab's badge
/// (and the Kids screen's bell) is their sum. New rows get a dot while the part is open.
struct AlertsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var kidFilter: UUID?
    @State private var part: AlertFeedKind = .alerts
    /// When each part was last seen before this visit, to mark its new rows.
    @State private var seenBefore: [AlertFeedKind: Date] = [:]
    /// Whether the Alerts tab is on screen: `TabView` keeps a hidden tab alive, and its `onChange`s still fire.
    @State private var isShown = false

    var body: some View {
        NavigationStack {
            List {
                if part != .bugs {
                    Picker("Kid", selection: $kidFilter) {
                        Text("All").tag(UUID?.none)
                        ForEach(model.data.sortedKids) { Text($0.displayName).tag(UUID?.some($0.id)) }
                    }
                    .walkthroughTarget("alerts.kid")
                }
                switch part {
                case .edits: edits
                case .requests: requests
                case .alerts: alerts
                case .newApps: newApps
                case .bugs: AlertsBugsList(isNew: isNew)
                }
            }
            // Pinned under the inline title. Not a `safeAreaBar`: on iOS 27 that reserved a tall band at once but drew
            // the chips only a moment later, so the screen opened with an empty band.
            .safeAreaInset(edge: .top, spacing: 0) { chips.walkthroughTarget("alerts.chips") }
            .contentMargins(.top, 4, for: .scrollContent)
            .navigationTitle("Alerts")
            .navigationBarTitleDisplayMode(.inline)
            .walkthrough(Walkthroughs.alerts(part), help: .alerts)
            .bugButton()
            .refreshable {
                await model.refresh()
                if part == .bugs {
                    await model.bugFiler.sync()
                    await model.alertFeed.listIssues(with: model.bugFiler, store: model.store, now: true)
                }
            }
            .overlay { if isEmpty { empty } }
        }
        .onAppear {
            isShown = true
            seenBefore = [:]
            if model.unseen(part) == 0, let first = AlertFeedKind.allCases.first(where: { model.unseen($0) > 0 }) {
                part = first
            }
            open(part)
        }
        .onChange(of: part) { old, new in
            model.alertFeed.markSeen(old)
            open(new)
        }
        .onDisappear {
            isShown = false
            model.alertFeed.markSeen(part)
        }
        // What arrives while the part is on screen has been seen.
        .onChange(of: model.data.revision) { if isOnScreen { model.alertFeed.markSeen(part) } }
        .onChange(of: model.bugFiler.issues) { if isOnScreen && part == .bugs { model.alertFeed.markSeen(.bugs) } }
        .task(id: part) {
            if part == .bugs { await model.alertFeed.listIssues(with: model.bugFiler, store: model.store) }
        }
    }

    private var isOnScreen: Bool { isShown && scenePhase == .active }

    private func open(_ kind: AlertFeedKind) {
        if seenBefore[kind] == nil { seenBefore[kind] = model.alertFeed.seen.seen(kind) }
        model.alertFeed.markSeen(kind)
    }

    /// Whether a row is new since the part was last seen before this visit.
    private func isNew(_ item: AlertFeedItem) -> Bool {
        AlertFeed.isNew(item, seen: seenBefore[part] ?? .distantFuture, me: model.senderName, now: Date())
    }

    private func matches(_ kid: UUID) -> Bool { kidFilter == nil || kid == kidFilter }

    // MARK: - Chips

    /// The chips in one row. Not in a horizontal `ScrollView`: on iOS 27 that drew only a moment after the screen
    /// opened, leaving an empty band under the title. A tighter row takes over where the roomy one doesn't fit (a
    /// small phone with every chip's count showing), and a scrolling one where neither does (large text), so no chip is
    /// ever out of reach.
    private var chips: some View {
        ViewThatFits(in: .horizontal) {
            chipRow(spacing: 8, padding: 12)
            chipRow(spacing: 4, padding: 8)
            ScrollView(.horizontal) { chipRow(spacing: 4, padding: 8) }
                .scrollIndicators(.hidden)
        }
        .padding(.horizontal)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.systemGroupedBackground))
    }

    private func chipRow(spacing: CGFloat, padding: CGFloat) -> some View {
        HStack(spacing: spacing) {
            ForEach(AlertFeedKind.allCases, id: \.self) { kind in
                let count = kind == part ? 0 : model.unseen(kind)
                Button { part = kind } label: {
                    HStack(spacing: 4) {
                        Text(kind.title)
                        if count > 0 {
                            Text("\(count)").font(.caption2.bold()).monospacedDigit()
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(Capsule().fill(.red))
                                .foregroundStyle(.white)
                        }
                    }
                    .font(.subheadline.weight(kind == part ? .semibold : .regular))
                    .lineLimit(1)
                    .padding(.horizontal, padding).padding(.vertical, 6)
                    .background(Capsule().fill(kind == part ? Color.accentColor : Color(.secondarySystemFill)))
                    .foregroundStyle(kind == part ? .white : .primary)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(kind == part ? .isSelected : [])
                .accessibilityValue(count > 0 ? "\(count) new" : "")
            }
        }
        .fixedSize()
    }

    // MARK: - Parts

    /// Each kid's edits, and under "All" parents' changes to apps' names and icons, which cover every kid.
    private var editEntries: [EditEntry] {
        let policy = model.data.familyHistory().filter { entry in kid(of: entry).map { matches($0) } ?? false }
            .map(EditEntry.policy)
        guard kidFilter == nil else { return policy }
        return (policy + model.data.appLookChanges.map(EditEntry.look))
            .sorted { ($0.at, $0.id.uuidString) > ($1.at, $1.id.uuidString) }
    }

    private func kid(of entry: PolicyHistoryEntry) -> UUID? {
        switch entry {
        case let .change(change): change.kidID
        case let .revert(revert): revert.change.kidID
        case let .grant(grant): grant.kidID
        }
    }

    @ViewBuilder private var edits: some View {
        ForEach(editEntries) { entry in
            let day = entry.at.formatted(.dateTime.weekday(.abbreviated).month().day())
            let fresh = isNew(AlertFeedItem(at: entry.at, by: entry.by))
            switch entry {
            case let .policy(entry):
                if let kid = kid(of: entry).flatMap({ model.data.kids[$0] }) {
                    VStack(alignment: .leading, spacing: 4) {
                        NewCaption(text: "\(kid.displayName) · \(day)", isNew: fresh)
                        PolicyHistoryRow(entry: entry, kid: kid)
                    }
                }
            case let .look(change):
                VStack(alignment: .leading, spacing: 4) {
                    NewCaption(text: "All kids · \(day)", isNew: fresh)
                    AppLookChangeRow(change: change)
                }
            }
        }
    }

    @ViewBuilder private var requests: some View {
        let now = Date()
        let open = model.data.openRequests(now: now).filter { matches($0.kidID) }
        if !open.isEmpty {
            Section("Asking for more time") {
                ForEach(open) { RequestRow(request: $0) }
            }
        }
        let running = model.data.grants.values
            .filter { matches($0.kidID) && $0.mightBeRunning(at: Date()) }
            .sorted { $0.at > $1.at }
        if !running.isEmpty {
            Section {
                ForEach(running) { grant in
                    let request = model.data.requests[grant.id]
                    RunningGrantRow(grant: grant,
                                    isNew: request.flatMap { model.feedItem(for: $0, now: now) }.map(isNew) ?? false,
                                    note: request?.note)
                }
            } header: {
                Text("More time running now")
            } footer: {
                Text("Time given today that may not have run out yet (one that ran past its clock minutes stays under Answered until midnight). End it and the kid's phone blocks again at its next minute of use, or at once when it's nearby.")
            }
        }
        // A grant that may still be running is listed above: its request joins Answered once its minutes pass.
        let closed = model.data.closedRequests(now: now)
            .filter { matches($0.kidID) && model.data.grants[$0.id]?.mightBeRunning(at: now) != true }
        let hasExpired = closed.contains { model.data.state(of: $0, now: now) == .expired }
        if !closed.isEmpty {
            Section {
                ForEach(closed) { request in
                    AnsweredRequestRow(request: request, now: now,
                                       isNew: model.feedItem(for: request, now: now).map(isNew) ?? false)
                }
            } header: {
                Text(hasExpired ? "Answered or expired" : "Answered")
            } footer: {
                if hasExpired {
                    Text("A request no one answered expires at midnight: the kid's phone stops waiting for its answer.")
                }
            }
        }
    }

    private var alertRecords: [AlertRecord] {
        AlertFeed.alerts(model.data.alerts.values.filter { matches($0.kidID) }, requests: Array(model.data.requests.values),
                         grants: Array(model.data.grants.values), rules: model.data.rules)
            .sorted { $0.at > $1.at }
    }

    private var newAppRecords: [AlertRecord] {
        AlertFeed.newApps(model.data.alerts.values.filter { matches($0.kidID) }, rules: model.data.rules)
            .sorted { $0.at > $1.at }
    }

    @ViewBuilder private var newApps: some View {
        let records = newAppRecords
        // Each kid's apps and policy once, not once a row.
        let kids = Dictionary(uniqueKeysWithValues: Set(records.map(\.kidID)).map { ($0, NewAppRow.KidData(model.data, kid: $0)) })
        ForEach(records) { alert in
            if let kid = kids[alert.kidID] {
                NewAppRow(alert: alert, kid: kid, isNew: isNew(AlertFeedItem(at: alert.at)))
            }
        }
    }

    @ViewBuilder private var alerts: some View {
        ForEach(alertRecords) { alert in
            VStack(alignment: .leading, spacing: 2) {
                let kidName = model.data.kids[alert.kidID]?.displayName
                NewCaption(text: kidName ?? "", isNew: isNew(AlertFeedItem(at: alert.at)))
                // The caption names the kid: the title needn't again ("New app", not "Kid: new app").
                Text(DayEvents.alertTitle(alert.title, kidName: kidName)).font(.headline)
                let item = alert.itemID.flatMap { model.data.items[$0] }
                if let item, !alert.namesItem(ItemName.plainName(for: item)) {
                    ItemName(item: item)
                }
                AlertBody(alert: alert, item: item)
                Text(alert.at.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Empty

    private var isEmpty: Bool {
        switch part {
        case .edits: editEntries.isEmpty
        case .requests: !model.data.requests.values.contains { matches($0.kidID) }
        case .alerts: alertRecords.isEmpty
        case .newApps: newAppRecords.isEmpty
        case .bugs: model.bugFiler.issues.isEmpty && model.bugFiler.queue.reports.isEmpty
            && model.bugFiler.listError == nil && !model.bugFiler.isListing
        }
    }

    @ViewBuilder private var empty: some View {
        switch part {
        case .edits:
            ContentUnavailableView("No edits", systemImage: "slider.horizontal.3",
                                   description: Text("Each parent's saved change to a kid's Screen Time shows here, with who made it."))
        case .requests:
            ContentUnavailableView("No requests", systemImage: "hourglass",
                                   description: Text("When a kid asks for more time, you can answer here."))
        case .alerts:
            ContentUnavailableView("No alerts", systemImage: "bell.slash")
        case .newApps:
            ContentUnavailableView("No new apps", systemImage: "sparkles",
                                   description: Text("The first time a kid uses an app or website, it shows here, with what it is and the limits that count it. Turn it on in Settings › Kids › the kid › Alerts › New app used."))
        case .bugs:
            ContentUnavailableView("No bug reports", systemImage: "ladybug",
                                   description: Text(model.bugFiler.isSetUp == false ? "Set up where reports go in Settings › Bug reports."
                                                     : "Reports from the bug button on every family phone show here."))
        }
    }
}

/// An alert's body, with a website's name in it a link that opens the site in Safari ("First time using
/// example.com."). The address comes from the item, not the body, which may show a nickname; when the body names
/// the site by neither, the address follows as its own link.
private struct AlertBody: View {
    let alert: AlertRecord
    let item: TrackedItem?

    var body: some View {
        if let item, let url = item.webURL {
            if let range = alert.rangeNaming([ItemName.plainName(for: item), item.identifier, item.displayName]) {
                Text(Self.linked(alert.body, range, to: url))
            } else {
                Text(alert.body)
                Link(item.identifier, destination: url)
            }
        } else {
            Text(alert.body)
        }
    }

    private static func linked(_ text: String, _ range: Range<String.Index>, to url: URL) -> AttributedString {
        var link = AttributedString(text[range])
        link.link = url
        return AttributedString(text[..<range.lowerBound]) + link + AttributedString(text[range.upperBound...])
    }
}

extension AppModel {
    /// What's new in a part of the Alerts screen since this phone last showed it, for every kid.
    func unseen(_ kind: AlertFeedKind, now: Date = Date()) -> Int {
        let items: [AlertFeedItem] = switch kind {
        case .edits:
            data.familyHistory().map { AlertFeedItem(at: $0.at, by: $0.by) }
                + data.appLookChanges.map { AlertFeedItem(at: $0.at, by: $0.by) }
        case .requests:
            data.requests.values.compactMap { feedItem(for: $0, now: now) }
        case .alerts:
            AlertFeed.alerts(data.alerts.values, requests: Array(data.requests.values), grants: Array(data.grants.values),
                             rules: data.rules)
                .map { AlertFeedItem(at: $0.at) }
        case .newApps:
            AlertFeed.newApps(data.alerts.values, rules: data.rules).map { AlertFeedItem(at: $0.at) }
        case .bugs:
            bugFiler.issues.map { issue in
                AlertFeedItem(at: issue.createdAt, isMine: bugFiler.queue.reports.contains { $0.id == issue.reportID })
            }
        }
        return AlertFeed.unseen(items, seen: alertFeed.seen.seen(kind), me: senderName, now: now)
    }

    /// A request and its answer, one row under Requests: new when the later of the two is, and this parent's own
    /// answer isn't. Nil for one that expired unanswered: it's never new.
    func feedItem(for request: TimeRequest, now: Date) -> AlertFeedItem? {
        if data.state(of: request, now: now) == .expired { return nil }
        guard let grant = data.grants[request.id] else { return AlertFeedItem(at: request.at) }
        return AlertFeedItem(at: max(request.at, grant.at), by: grant.by)
    }

    /// The badge on the Alerts tab and on the Kids screen's bell.
    var unseenAlerts: Int {
        AlertFeedKind.allCases.reduce(0) { $0 + unseen($1) }
    }
}

/// One row of New: the app or website a kid used for the first time, with its icon, what it is (the summary, Apple's
/// category, the App Store's age rating) and the limits that count it. Tap it for its details (`AppDetailsView`).
private struct NewAppRow: View {
    @Environment(AppModel.self) private var model
    let alert: AlertRecord
    let kid: KidData
    let isNew: Bool

    /// What the rows of one kid share.
    struct KidData {
        var name: String
        var items: [UUID: TrackedItem]
        var policy: Policy
        var exempt: Set<UUID>
        var goalDays: [LimitGoalDay]

        @MainActor
        init(_ family: FamilyData, kid: UUID) {
            name = family.kids[kid]?.displayName ?? ""
            items = family.items(for: kid)
            policy = family.policy(for: kid)
            exempt = Enforcer.exemptItems(items)
            goalDays = family.limitGoalDays(for: kid)
        }
    }

    var body: some View {
        let item = alert.itemID.flatMap { kid.items[$0] }
        ItemDetailsLink(item: item) {
            VStack(alignment: .leading, spacing: 4) {
                NewCaption(text: [kid.name, alert.at.formatted(date: .abbreviated, time: .shortened)]
                    .filter { !$0.isEmpty }.joined(separator: " · "), isNew: isNew)
                if let item {
                    about(item, details: AppDetails(item: item, items: kid.items, policy: kid.policy, exempt: kid.exempt))
                } else {
                    Text(alert.body)
                }
            }
            .padding(.vertical, 2)
        }
    }

    @ViewBuilder
    private func about(_ item: TrackedItem, details: AppDetails) -> some View {
        let shown = details.tokenItem ?? item
        ItemName(item: shown, name: AppCatalog.shared.name(of: shown, in: kid.items) ?? item.displayName)
            .font(.headline)
        let summary = AppSummary.id(for: details.usageItem ?? shown, items: kid.items).flatMap { model.data.appSummaries[$0] }
        if let text = summary?.text {
            Text(text).font(.subheadline).lineLimit(4)
        }
        // Websites aren't in the App Store.
        let listing = details.usageItem.flatMap { $0.kind == .app ? AppCatalog.shared.listing(forBundle: $0.identifier) : nil }
        let category = details.categoryName.map(CustomCategories(policy: kid.policy, items: kid.items).name)
        let facts = [item.kind == .domain ? "Website" : nil, category, listing?.ageRating.map { "Rated \($0)" }]
            .compactMap { $0 }
        if !facts.isEmpty {
            Text(facts.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary)
        }
        Label(limits(details), systemImage: "hourglass")
            .font(.subheadline).foregroundStyle(.secondary)
    }

    /// "Limits: Games 1 h a day, Everything 3 h a day", or why none counts it.
    private func limits(_ details: AppDetails) -> String {
        if details.limits.isEmpty {
            return details.isAlwaysAllowed ? "Always allowed: no limit counts it" : "No limit counts it"
        }
        let weekday = Calendar.current.component(.weekday, from: Date())
        let each = details.limits.map { entry -> String in
            let limit = entry.limit
            guard limit.enabled else { return limit.name + " (off)" }
            if let goal = LimitGoalSummary.text(limit, days: kid.goalDays) { return "\(limit.name) (\(goal))" }
            return limit.name + " \(Format.minutes(limit.minutes(on: weekday))) a day"
        }
        return (each.count == 1 ? "Limit: " : "Limits: ") + each.joined(separator: ", ")
    }
}

/// One row of Edits: a kid's policy history, or a parent's change to an app's name or icon (for every kid).
private enum EditEntry: Identifiable {
    case policy(PolicyHistoryEntry)
    case look(AppLookChange)

    var id: UUID {
        switch self {
        case let .policy(entry): entry.id
        case let .look(change): change.id
        }
    }

    var at: Date {
        switch self {
        case let .policy(entry): entry.at
        case let .look(change): change.at
        }
    }

    var by: String {
        switch self {
        case let .policy(entry): entry.by
        case let .look(change): change.by
        }
    }
}

/// A parent's change to an app's name or icon, as `PolicyHistoryRow` shows a policy's.
private struct AppLookChangeRow: View {
    let change: AppLookChange

    var body: some View {
        let line = change.describe()
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(change.by, systemImage: { if case .icon = change.what { "photo" } else { "character.cursor.ibeam" } }())
                    .font(.subheadline.bold())
                Spacer()
                Text(Format.time(change.at)).font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(line.title)
                ForEach(line.details, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
            }
        }
        .padding(.vertical, 2)
    }
}

/// A row's small first line, with a dot when the row is new.
private struct NewCaption: View {
    let text: String
    let isNew: Bool

    var body: some View {
        HStack(spacing: 6) {
            if isNew {
                Circle().fill(.blue).frame(width: 8, height: 8).accessibilityLabel("New")
            }
            Text(text).font(.caption.bold()).foregroundStyle(.secondary)
        }
    }
}

/// A request someone answered, or that expired unanswered: what was asked, the kid's words, and the answer, orange
/// when the kid approved it themselves or got a different amount.
struct AnsweredRequestRow: View {
    @Environment(AppModel.self) private var model
    let request: TimeRequest
    let now: Date
    let isNew: Bool

    var body: some View {
        let answer = model.data.grants[request.id]
        let item = request.itemID.flatMap { model.data.items[$0] }
        let selfApproved = answer?.isSelfApproved == true
        VStack(alignment: .leading, spacing: 4) {
            NewCaption(text: model.data.kids[request.kidID]?.displayName ?? "", isNew: isNew)
            if selfApproved {
                Label("Self-approved, no parent answered", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.bold()).foregroundStyle(.orange)
            }
            if let item { ItemName(item: item, name: AppCatalog.shared.name(of: item, in: model.data.items) ?? item.displayName) }
            Text(request.reason == .alwaysAllow ? "To always allow it"
                 : "More time " + RequestRow.describe(request.reason, itemID: request.itemID,
                                                      policy: model.data.policy(for: request.kidID)))
            if let apps = RequestRow.limitApps(request.reason, itemID: request.itemID,
                                               policy: model.data.policy(for: request.kidID), items: model.data.items) {
                Text("Limit covers: \(apps)").font(.subheadline).foregroundStyle(.secondary)
            }
            let why = answer?.selfApproval
            // The kid's note is often the same words as the self-approval's Why: show them once.
            if let note = request.note, note != why { Text("\u{201C}\(note)\u{201D}").italic() }
            if let why { Text("Why: \u{201C}\(why)\u{201D}").italic().font(.subheadline) }
            if answer == nil {
                Label("Expired", systemImage: "clock.badge.xmark")
                    .font(.caption.bold()).foregroundStyle(.secondary)
            }
            Text(MoreTime.outcome(of: request, answer: answer, now: now))
                .font(.subheadline)
                .foregroundStyle(answer.map { $0.isSelfApproved || $0.approved && $0.minutes != request.minutes } == true
                                 ? .orange : .secondary)
            // Past its minutes of the clock, its use may still be running: it isn't under "More time running now".
            if let answer, answer.mayStillChange(at: now), !answer.mightBeRunning(at: now) {
                RunningGrantButtons(grant: answer)
            }
            Text(request.at.formatted(date: .abbreviated, time: .shortened))
                .font(.caption).foregroundStyle(.secondary)
        }
        .listRowBackground(selfApproved ? SelfApproval.background : nil)
    }
}

/// The family's bug reports: this phone's still waiting to be sent, then every phone's filed ones as GitHub has them,
/// each with where it stands; tap one to read its issue and any replies (`IssueView`).
private struct AlertsBugsList: View {
    @Environment(AppModel.self) private var model
    let isNew: (AlertFeedItem) -> Bool

    var body: some View {
        let filer = model.bugFiler
        let queue = filer.queue
        let waiting = queue.reports.filter { !$0.isFiled }
        if !waiting.isEmpty {
            Section {
                ForEach(waiting) { report in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(filer.summary(of: report)).lineLimit(2)
                        Text("\(Format.relative(report.at)) · \(filer.status(of: report))")
                            .font(.caption).foregroundStyle(.orange)
                    }
                    .swipeActions { Button("Delete", role: .destructive) { queue.remove(report) } }
                }
            } header: {
                Text("Waiting to send")
            } footer: {
                Text("This phone's reports, sent as soon as it can. Swipe one to delete it.")
            }
        }
        // Offline, or GitHub not answering: this phone's own filed reports, as last looked up.
        let fallback = filer.issues.isEmpty && filer.listError != nil
        Section {
            if fallback {
                ForEach(queue.reports.filter(\.isFiled)) { report in
                    row(summary: filer.summary(of: report), by: nil, at: report.at, status: filer.status(of: report),
                        done: filer.isDone(report), url: report.issueURL, isNew: false)
                }
            } else {
                // Filed from this phone since the list was fetched: here at once, until the list has them.
                ForEach(BugReports.unlisted(queue.reports, in: filer.issues)) { report in
                    row(summary: filer.summary(of: report), by: model.bugReporter.name, at: report.at,
                        status: filer.status(of: report), done: filer.isDone(report), url: report.issueURL,
                        isNew: false)
                }
                ForEach(filer.issues) { issue in
                    let mine = queue.reports.contains { $0.id == issue.reportID }
                    row(summary: issue.summary, by: issue.reporter, at: issue.createdAt,
                        status: filer.status(of: issue), done: filer.isDone(issue), url: issue.url,
                        isNew: isNew(AlertFeedItem(at: issue.createdAt, isMine: mine)))
                }
            }
        } header: {
            HStack {
                Text("Filed")
                if filer.isListing { ProgressView().controlSize(.mini) }
            }
        } footer: {
            if let error = filer.listError {
                Text("Couldn't list the family's reports: \(error). Showing this phone's. Pull down to try again.")
            } else if filer.isSetUp == false {
                Text("Set up where reports go in Settings › Bug reports.")
            } else if !filer.issues.isEmpty {
                Text("Every family phone's reports. Tap one to read it and any replies. Pull down to refresh.")
            }
        }
    }

    @ViewBuilder
    private func row(summary: String, by: String?, at: Date, status: String, done: Bool, url: URL?, isNew: Bool) -> some View {
        let content = VStack(alignment: .leading, spacing: 2) {
            NewCaption(text: [by, Format.relative(at)].compactMap { $0 }.joined(separator: " · "), isNew: isNew)
            Text(summary).lineLimit(2).foregroundStyle(.primary)
            Text(status).font(.caption).foregroundStyle(done ? .green : .secondary)
        }
        if let url {
            NavigationLink { IssueView(url: url) } label: { content }
        } else {
            content
        }
    }
}
