import SwiftUI
import ThymeCore

/// What ScreenThyme enforces right now and the kid's requests for more time or to always allow an app (PLAN.md §15). While a request waits,
/// the app uploads it and checks for the answer every few seconds. The form presents the sheets for asking: on this
/// Section, SwiftUI would give each row its own, and they'd close each other's.
struct KidScreenTimeSection: View {
    @Environment(AppModel.self) private var model
    @State private var applied = Enforcer.loadApplied()
    @State private var requests = KidSync.openRequests()
    @State private var answers: [AppliedGrant] = Enforcer.loadState().grants
    @State private var goalDays = AppGroup.limitGoalDays.readAll()
    /// The form's sheets: `AskForTimeView` and `AskAlwaysAllowView`.
    @Binding var asking: Bool
    @Binding var askingAlwaysAllow: Bool

    var body: some View {
        let items = Dictionary(AppGroup.loadNamedItems().map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        Section { WalkthroughRows("kidHome.screenTime") {
            if let schedule = AppGroup.loadPolicy()?.schedule {
                KidModeRow(schedule: schedule).font(.headline)
            }
            if let plan = applied?.plan, let policy = AppGroup.loadPolicy()?.resolved(items: items), policy.enabled {
                if let downtime = plan.downtime {
                    LabeledContent(downtime.name, value: "until \(Format.time(downtime.interval.end))")
                }
                ForEach(plan.scopedDowntime, id: \.windowID) { downtime in
                    NavigationLink {
                        SelectedItemsView(title: downtime.name, ids: downtime.items, items: items,
                                          footer: "These are off until \(Format.time(downtime.interval.end)).")
                    } label: {
                        LabeledContent(downtime.name, value: "\(downtime.items.count) off until \(Format.time(downtime.interval.end))")
                    }
                }
                if let breakTime = plan.breakTime {
                    LabeledContent("Break", value: "until \(Format.time(breakTime.end))")
                }
                ForEach(policy.limits.filter(\.enabled)) { limit in
                    let used = plan.used[limit.id] ?? 0
                    LimitGoalLink(limit: limit, days: goalDays) {
                        LabeledContent {
                            Text(plan.budgets[limit.id].map { "\(Format.minutes(used)) of \(Format.minutes($0))" }
                                ?? "no limit today")
                        } label: {
                            Text(limit.name)
                            LimitGoalSummary(limit: limit, days: goalDays)
                        }
                    }
                }
                let inEffect = Enforcer.modeNow(policy: policy)?.inEffect
                if let prohibited = plan.prohibited, let inEffect {
                    let custom = CustomCategories(policy: policy, items: items)
                    let names = inEffect.policy.prohibited.map(custom.name(of:)).sorted()
                    NavigationLink {
                        SelectedItemsView(title: "Not allowed", ids: prohibited.items, items: items,
                                          footer: prohibited.until.map { "These are off until \(Format.time($0)), as \(inEffect.policy.name) says." }
                                            ?? "These are off, as \(inEffect.policy.name) says.")
                    } label: {
                        LabeledContent("Not allowed now", value: ListFormatter.localizedString(byJoining: names))
                    }
                }
                let utilization = inEffect.flatMap { $0.policy.utilization.isLimited ? $0.policy.utilization : nil }
                if let utilization {
                    // The window's use as the Enforcer last took it in (each minute of use).
                    let used = Enforcer.loadState().breaks.used(at: Date(), windowMinutes: utilization.windowMinutes)
                    LabeledContent {
                        Text(utilization.summary)
                    } label: {
                        Text("Utilization")
                        Text("\(Utilization.duration((min(used, utilization.budgetSeconds) / 60).rounded(.down) * 60)) of \(Utilization.duration(utilization.budgetSeconds)) used in the last \(Utilization.windowName(utilization.windowMinutes))")
                    }
                }
                if !plan.hasDowntime && policy.limits.isEmpty && utilization == nil && plan.prohibited == nil {
                    Text("No Downtime now and no limits.").foregroundStyle(.secondary)
                }
                itemList("Always Allowed", ids: policy.alwaysAllowed, items: items,
                         footer: "These work during Downtime and don't count toward limits. ScreenThyme and Phone are always allowed too.")
                if !policy.uncounted.isEmpty {
                    itemList("Uncounted", ids: policy.uncounted, items: items,
                             footer: "Always allowed, and their time isn't added to your total for the day.")
                }
                itemList("Blocked", ids: policy.blocked, items: items, footer: "These never open.")
            } else {
                Text("No limits on this phone.").foregroundStyle(.secondary)
            }
            if let plan = applied?.plan, plan.hasDowntime || !plan.exhaustedLimits.isEmpty || !plan.blockedItems.isEmpty
                || plan.breakTime != nil {
                Button("Ask for more time") { asking = true }.walkthroughArea("kidHome.ask")
            }
            if applied?.plan != nil, AppGroup.loadPolicy()?.enabled == true {
                Button("Ask to always allow an app") { askingAlwaysAllow = true }
                    .walkthroughTarget("kidHome.ask")
            }
            ForEach(requests) { request in
                let name = request.itemID.flatMap { items[$0] }.map { AppCatalog.shared.name(of: $0, in: items) ?? $0.displayName } ?? "an app"
                if request.reason == .alwaysAllow {
                    Label("Asked to always allow \(name) · waiting", systemImage: "hourglass")
                } else {
                    Label("Asked for \(ShieldContext.describe(minutes: request.minutes)) of \(name) · waiting",
                          systemImage: "hourglass")
                    if request.canSelfApprove {
                        SelfApproveRow(request: request, done: reload)
                    }
                }
            }
            ForEach(answers.suffix(3).reversed(), id: \.grant.requestID) { answer in
                let name = answer.grant.itemID.flatMap { items[$0] }.map { AppCatalog.shared.name(of: $0, in: items) ?? $0.displayName } ?? "an app"
                if answer.grant.reason == .alwaysAllow {
                    if answer.grant.approved {
                        Label("\(answer.grant.by) always allowed \(name)", systemImage: "checkmark.circle").foregroundStyle(.green)
                    } else {
                        Label("\(answer.grant.by) said no to always allowing \(name)", systemImage: "xmark.circle")
                            .foregroundStyle(.secondary)
                    }
                } else if answer.grant.isSelfApproved {
                    Label("You approved \(ShieldContext.describe(minutes: answer.grant.givenMinutes)) of \(name) yourself",
                          systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                } else if answer.grant.approved {
                    Label("\(answer.grant.by) gave \(ShieldContext.describe(minutes: answer.grant.givenMinutes)) of \(name)",
                          systemImage: "checkmark.circle").foregroundStyle(.green)
                } else {
                    Label("\(answer.grant.by) said no to more time for \(name)", systemImage: "xmark.circle")
                        .foregroundStyle(.secondary)
                }
                if let changed = answer.grant.changed, let title = MoreTime.changeTitle(of: answer.grant) {
                    Label("\(title) at \(Format.time(changed.at))", systemImage: "pencil.circle")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if let ended = answer.grant.endedAt {
                    Label("\(answer.grant.endedBy ?? "A parent") ended it early at \(Format.time(ended))", systemImage: "stop.circle")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
        } } header: {
            Text("Screen Time").walkthroughScrollAnchor("kidHome.screenTime")
        }
        // A closed sheet may have left a new request.
        .onChange(of: asking) { if !asking { reload() } }
        .onChange(of: askingAlwaysAllow) { if !askingAlwaysAllow { reload() } }
        .task(id: requests.map(\.id)) {
            reload()
            while !requests.isEmpty, !Task.isCancelled {
                await model.flush()
                await model.syncRules()
                reload()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    @ViewBuilder
    private func itemList(_ title: String, ids: Set<UUID>, items: [UUID: TrackedItem], footer: String) -> some View {
        if ids.isEmpty {
            LabeledContent(title, value: "none")
        } else {
            NavigationLink {
                SelectedItemsView(title: title, ids: ids, items: items, footer: footer)
            } label: {
                LabeledContent(title, value: "\(ids.count)")
            }
        }
    }

    private func reload() {
        applied = Enforcer.loadApplied()
        requests = KidSync.openRequests()
        answers = Enforcer.loadState().grants
        goalDays = AppGroup.limitGoalDays.readAll()
    }
}

