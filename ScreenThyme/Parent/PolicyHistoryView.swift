import BugFilerUI
import SwiftUI
import ThymeCore

/// Everything that changed what a kid's phone enforces, oldest first: each parent's saves of the policy (Downtime,
/// limits, Always Allowed, blocked apps, Content & Privacy), temporary ones changing back (those still to come last,
/// as scheduled) and their answers to requests for more time, with the kid's own approvals marked.
struct PolicyHistoryView: View {
    @Environment(AppModel.self) private var model
    let kid: Kid

    var body: some View {
        let entries = model.data.policyHistory(for: kid.id)
        let delivery = model.delivery(for: kid.id)
        // Only the latest save can still be on its way; earlier ones were replaced by it.
        let latestChange = entries.last { if case .change = $0 { true } else { false } }?.id
        let days = Dictionary(grouping: entries) { Calendar.current.startOfDay(for: $0.at) }
        // Opens on the latest change.
        ScrollViewReader { proxy in
            List {
                ForEach(days.keys.sorted(), id: \.self) { day in
                    let title = day.formatted(date: .complete, time: .omitted)
                    Section(day > Date() ? "\(title) · Coming up" : title) {
                        ForEach(days[day] ?? []) { entry in
                            PolicyHistoryRow(entry: entry, kid: kid,
                                             delivery: Self.delivery(of: entry, latestChange: latestChange, in: delivery))
                                .walkthroughArea(entry.id == entries.last?.id ? "history.last" : nil)
                        }
                    }
                }
            }
            .onAppear { if let last = entries.last { proxy.scrollTo(last.id, anchor: .bottom) } }
        }
        .navigationTitle("Change history")
        .walkthrough(Walkthroughs.changeHistory, help: .changeHistory)
        .bugButton()
        .refreshable { await model.refresh() }
        .overlay {
            if entries.isEmpty {
                ContentUnavailableView("No changes yet", systemImage: "clock.arrow.circlepath",
                                       description: Text("Each saved change to \(kid.displayName)'s Screen Time, when a temporary one changes back, and each answer to a request for more time, shows here with who made it."))
            }
        }
    }

    /// Whether the entry reached the kid's phone, for the latest save and each parent's answer.
    static func delivery(of entry: PolicyHistoryEntry, latestChange: UUID?, in status: PolicyDelivery.Status)
        -> DeliveryStatus? {
        switch entry {
        case let .change(change): change.id == latestChange ? status.policy : nil
        case .revert: nil
        case let .grant(grant): status.grants[grant.requestID]
        }
    }
}

struct PolicyHistoryRow: View {
    @Environment(AppModel.self) private var model
    let entry: PolicyHistoryEntry
    let kid: Kid
    /// Whether it reached the kid's phone; nil when there's nothing to say.
    var delivery: DeliveryStatus?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(header, systemImage: icon).font(.subheadline.bold())
                    .foregroundStyle(isSelfApproved ? .orange : .primary)
                Spacer()
                Text(Format.time(entry.at)).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.title)
                    ForEach(line.details, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
                }
            }
            switch entry {
            case let .change(change):
                if let until = change.until {
                    Label("Temporary: \(Self.days(from: change.at, to: until)), changes back \(Self.end(until))",
                          systemImage: "timer")
                        .font(.caption).foregroundStyle(.orange)
                }
            case let .revert(revert):
                Text("Ends \(revert.change.by)'s change of \(revert.change.at.formatted(.dateTime.weekday(.abbreviated).month().day())), made for \(Self.days(from: revert.change.at, to: revert.at)).")
                    .font(.caption).foregroundStyle(.secondary)
            case let .grant(grant):
                if let reason = grant.selfApproval {
                    Text("Why: \u{201C}\(reason)\u{201D}").italic().font(.subheadline)
                    Label("No parent answered: \(grant.by) approved this without a parent", systemImage: "person.fill.questionmark")
                        .font(.caption).foregroundStyle(.orange)
                }
                if let changed = grant.changed {
                    Label("Changed to \(grant.minutes.map(MoreTime.length) ?? MoreTime.restPhrase(for: grant.reason)) by \(changed.by) at \(Format.time(changed.at))",
                          systemImage: "pencil.circle")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let ended = grant.endedAt {
                    Label("Ended early by \(grant.endedBy ?? "a parent") at \(Format.time(ended))", systemImage: "stop.circle")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            switch delivery {
            case let .onPhone(at):
                Label("On \(kid.displayName)'s phone\(at.map { " at \(Format.time($0))" } ?? "")",
                      systemImage: "checkmark.icloud")
                    .font(.caption).foregroundStyle(.secondary)
            case .waiting:
                Label("Not on \(kid.displayName)'s phone yet", systemImage: "hourglass")
                    .font(.caption).foregroundStyle(.orange)
            case .unknown, nil:
                EmptyView()
            }
        }
        .padding(.vertical, 2)
        .listRowBackground(isSelfApproved ? SelfApproval.background : nil)
    }

    private var isSelfApproved: Bool {
        guard case let .grant(grant) = entry else { return false }
        return grant.isSelfApproved
    }

    private var header: String {
        if isSelfApproved { return "\(entry.by) · self-approved" }
        guard case let .revert(revert) = entry else { return entry.by }
        return revert.at > Date() ? "Scheduled: changes back" : "Changed back"
    }

    private var icon: String {
        switch entry {
        case .change: "slider.horizontal.3"
        case let .revert(revert): revert.at > Date() ? "calendar.badge.clock" : "arrow.uturn.backward.circle"
        case let .grant(grant): grant.isSelfApproved ? "exclamationmark.triangle.fill" : grant.approved ? "checkmark.circle" : "xmark.circle"
        }
    }

    /// "1 day" or "3 days": the days a temporary change lasts, counting the day it was made.
    static func days(from start: Date, to until: Date) -> String {
        let calendar = Calendar.current
        let days = max(1, calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: until).day ?? 1)
        return days == 1 ? "1 day" : "\(days) days"
    }

    /// "at the end of today" or "at the end of Tuesday, Nov 24": the day before the midnight a temporary change ends.
    static func end(_ until: Date) -> String {
        let last = until.addingTimeInterval(-1)
        if Calendar.current.isDateInToday(last) { return "at the end of today" }
        return "at the end of \(last.formatted(.dateTime.weekday(.wide).month().day()))"
    }

    /// Names items as matched apps and groups by `groups`; for edits and answers. A renamed app has Apple's name after
    /// the parent's ("Calculator (Gmail)"), so a name can't hide what an edit let through.
    static func namer(groups: [ItemGroup], items: [UUID: TrackedItem], places: [Place] = [],
                      familyPolicies: FamilyPolicies = FamilyPolicies()) -> (UUID) -> String {
        { id in
            if let group = groups.first(where: { $0.id == id }) {
                return "\(group.isCategory ? "category" : "list") \u{201C}\(group.name)\u{201D}"
            }
            // A mode's geofence names a family place, and its policy one of the family's (deleted ones too).
            if let place = places.first(where: { $0.id == id }) { return place.name }
            if let policy = familyPolicies.all[id] { return "\u{201C}\(policy.name)\u{201D}" }
            guard let item = items[id] else { return "a removed item" }
            return AppCatalog.shared.nameWithApple(of: item, in: items)
        }
    }

    private var lines: [(title: String, details: [String])] {
        let items = model.data.items(for: kid.id)
        // Groups by their names before or after the change (or now, for a grant).
        let groups: [ItemGroup] = switch entry {
        case let .change(change): change.after.groups + (change.before?.groups ?? [])
        case let .revert(revert): revert.change.after.groups + (revert.change.before?.groups ?? [])
            + model.data.policy(for: kid.id).groups
        case .grant: model.data.policy(for: kid.id).groups
        }
        let name = Self.namer(groups: groups, items: items, places: model.data.places, familyPolicies: model.data.familyPolicies)
        switch entry {
        case let .change(change):
            // Every save changed something (`send` skips one with no edits), but this build may no longer compare what.
            let lines = change.edits.map { $0.describe(name: name) }
            return lines.isEmpty ? [("Changed settings this version no longer shows", [])] : lines
        case let .revert(revert):
            return revert.edits.map { $0.describe(name: name) }
        case let .grant(grant):
            if grant.reason == .alwaysAllow {
                let what = grant.itemID.map(name) ?? "an app"
                return [(grant.approved ? "Always allowed \(what), as asked" : "Said no to always allowing \(what)", [])]
            }
            let what = grant.itemID.map { " for \(name($0))" } ?? ""
            let reason = RequestRow.describe(grant.reason, itemID: grant.itemID, policy: model.data.policy(for: kid.id),
                                            familyPolicies: model.data.familyPolicies.all)
            let title = grant.isSelfApproved ? "Took \(ShieldContext.describe(minutes: grant.givenMinutes))\(what) \(reason)"
                : grant.approved ? "Gave \(ShieldContext.describe(minutes: grant.givenMinutes))\(what) \(reason)"
                : "Said no to more time\(what) \(reason)"
            return [(title, [])]
        }
    }
}
