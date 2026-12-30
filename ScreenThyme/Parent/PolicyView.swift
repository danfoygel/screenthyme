import BugFilerUI
import SwiftUI
import ThymeCore

/// ScreenThyme's replacement for Apple's Screen Time settings for one kid (PLAN.md §15): Downtime, App Limits, limit
/// warnings, categories, groups, Always Allowed, Uncounted, Blocked and Content & Privacy. Edits a draft; Save asks whether it's
/// for good or for some days (PLAN.md §15.10), then sends it to the kid's phone. The three lists show where they differ
/// from the other kids', whose lists can change too (`familyEdits`, saved with the draft).
struct PolicyView: View {
    @Environment(AppModel.self) private var model
    let kid: Kid
    @State private var draft: Policy?
    /// The kid's stored policy when the draft began, so a save fetched from another parent meanwhile isn't undone.
    @State private var draftBase: Policy?
    /// Changes to the other kids' lists, made from this kid's (PLAN.md §15.1, "The family's lists").
    @State private var familyEdits: [FamilyListEdit] = []
    @State private var editingGroup: ItemGroup?
    @State private var editingWindow: DowntimeWindow?
    @State private var editingLimit: AppLimit?

    var body: some View {
        let stored = model.data.policy(for: kid.id)
        // Settings › Categories saves at once, while a draft is open too: the draft follows it.
        let policy = draft.map { $0.keepingCategories(of: stored) } ?? stored
        let items = model.data.items(for: kid.id)
        Form {
            RebuildingNotice()
            Section {
                Toggle("Enforce on \(kid.displayName)'s phone", isOn: binding(policy, \.enabled))
                    .walkthroughTarget("policy.enforce")
            } footer: {
                Text("ScreenThyme blocks apps itself because it holds \(kid.displayName)'s usage data, which Apple's Screen Time then can't use. Don't set up Screen Time for \(kid.displayName) in Settings: it would take the data back.")
            }
            .disabled(model.editsBlocked)
        Section {
            ForEach(policy.downtime) { window in
                Button { editingWindow = window } label: {
                    LabeledContent {
                        Text(window.schedule())
                    } label: {
                        Text(window.name)
                        if !window.isWholePhone { Text(PolicyView.names(window.items, items: items, groups: policy.groups)) }
                    }
                    .walkthroughArea("policy.downtime")
                }
                .swipeActions {
                    Button("Delete", role: .destructive) {
                        update(policy) { $0.downtime.removeAll { $0.id == window.id } }
                    }
                }
            }
            Button("Add Downtime") {
                editingWindow = DowntimeWindow(name: "Bedtime", startMinute: 21 * 60 + 30, endMinute: 7 * 60)
            }
            .walkthroughArea("policy.downtime")
        } header: {
            Text("Downtime").walkthroughScrollAnchor("policy.downtime")
        }
        .disabled(model.editsBlocked)
        Section {
            let goalDays = model.data.limitGoalDays(for: kid.id)
            let today = model.data.grants.values.filter { $0.kidID == kid.id && Calendar.current.isDateInToday($0.at) }
            ForEach(policy.limits) { limit in
                Button { editingLimit = limit } label: {
                    LabeledContent {
                        // A limit with a goal has its minutes in the summary below its name
                        if !limit.enabled {
                            Text("Off")
                        } else if limit.goal == nil {
                            Text(Format.minutes(limit.minutes) + " a day")
                        }
                    } label: {
                        Text(limit.name)
                        if limit.enabled {
                            LimitGoalSummary(limit: limit, days: goalDays)
                            switch EnforcementPlanner.extraMinutes(for: limit.id, grants: today) {
                            case 0?: EmptyView()
                            case let extra?:
                                let selfGiven = EnforcementPlanner.selfApprovedMinutes(for: limit.id, grants: today) ?? 0
                                Text(selfGiven > 0
                                     ? "\(Format.minutes(extra)) extra today, \(Format.minutes(selfGiven)) self-approved"
                                     : "\(Format.minutes(extra)) extra today")
                            case nil:
                                Text(EnforcementPlanner.selfApprovedMinutes(for: limit.id, grants: today) == nil
                                     ? "No limit for the rest of today, self-approved"
                                     : "No limit for the rest of today")
                            }
                            let forApps = Set(today.filter { $0.approved && $0.reason == .limit(limit.id) }.compactMap(\.itemID))
                            if !forApps.isEmpty {
                                Text("More time today for \(PolicyView.names(forApps, items: items, groups: []))")
                            }
                        }
                    }
                    .walkthroughArea("policy.limits")
                }
                .swipeActions {
                    Button("Delete", role: .destructive) {
                        update(policy) { $0.limits.removeAll { $0.id == limit.id } }
                    }
                }
            }
            Button("Add limit") { editingLimit = AppLimit(name: "", items: [], minutes: 60) }
                .walkthroughArea("policy.limits")
        } header: {
            Text("App Limits").walkthroughScrollAnchor("policy.limits")
        } footer: {
            Text("Always Allowed apps, ScreenThyme and Phone don't count toward limits. Extra time is what a parent gave today when \(kid.displayName) asked for more, plus any \(kid.displayName) approved for themselves when no parent answered; time asked from one app is for that app only.")
        }
        .disabled(model.editsBlocked)
        Section {
            // By position, checked: a swipe's delete can redraw a row whose index is gone.
            ForEach(Array(policy.limitWarningPercents.enumerated()), id: \.offset) { index, percent in
                Stepper {
                    Text("When \(percent)% is used")
                } onIncrement: {
                    stepWarning(policy, index, up: true)
                } onDecrement: {
                    stepWarning(policy, index, up: false)
                }
                .walkthroughArea("policy.warnings")
                .swipeActions {
                    Button("Delete", role: .destructive) {
                        update(policy) {
                            if $0.limitWarningPercents.indices.contains(index) { $0.limitWarningPercents.remove(at: index) }
                        }
                    }
                }
            }
            if let next = policy.nextLimitWarning {
                Button("Add a warning") { update(policy) { $0.limitWarningPercents.append(next) } }
                    .walkthroughArea("policy.warnings")
            }
        } header: {
            Text("Limit warnings").walkthroughScrollAnchor("policy.warnings")
        } footer: {
            Text("A notification on \(kid.displayName)'s phone once that much of a limit's time is used today, for each limit. Each comes once a day; more time starts them over.")
        }
        .disabled(model.editsBlocked)
        Section { WalkthroughRows("policy.selfApproval") {
            let rule = policy.selfApproval
            let selfApproval = Binding(get: { rule }, set: { rule in update(draft ?? policy) { $0.selfApproval = rule } })
            Toggle("Can approve their own time", isOn: selfApproval.enabled)
            if rule.enabled {
                MinutesStepper(minutes: selfApproval.waitMinutes, range: 0...120) {
                    Text(rule.waitMinutes == 0 ? "No wait" : "After waiting \(Format.minutes(rule.waitMinutes))")
                }
            }
        } } header: {
            Text("Self-approval").walkthroughScrollAnchor("policy.selfApproval")
        } footer: {
            if !policy.selfApproval.enabled {
                Text("\(kid.displayName) can only ask: a request no parent answers stays waiting.")
            } else if policy.selfApproval.waitMinutes == 0 {
                Text("When no parent answers, \(kid.displayName) can approve a request for more time right away, with a reason. You're alerted at once. Never for Blocked apps or Always Allow.")
            } else {
                Text("After asking, \(kid.displayName) sees a countdown. Until it ends, only a parent can answer; after it, \(kid.displayName) can approve the request with a reason, and you're alerted at once. Never for Blocked apps or Always Allow.")
            }
        }
        .disabled(model.editsBlocked)
            let reverts = stored.reverts(through: .distantFuture).filter { !$0.edits.isEmpty }
            if !reverts.isEmpty {
                Section { WalkthroughRows("policy.temporary") {
                    ForEach(reverts, id: \.change.id) { step in
                        let name = PolicyHistoryRow.namer(groups: step.before.groups + step.after.groups, items: items, places: model.data.places,
                                                  familyPolicies: model.data.familyPolicies)
                        VStack(alignment: .leading, spacing: 2) {
                            Label("Changes back \(PolicyHistoryRow.end(step.change.until))", systemImage: "timer")
                            ForEach(Array(step.edits.enumerated()), id: \.offset) { _, edit in
                                Text(edit.describe(name: name).title).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                } } header: {
                    Text("Temporary changes").walkthroughScrollAnchor("policy.temporary")
                } footer: {
                    Text("Each changes back by itself at midnight, on \(kid.displayName)'s phone too. What's changed again before then stays.")
                }
            }
            Section {
                WalkthroughRows("policy.lists") {
                let others = model.familyMembers(besides: kid, edits: familyEdits)
                listLink(.alwaysAllowed, policy: policy, items: items, others: others,
                         footer: "These work during Downtime and don't count toward limits. ScreenThyme and Phone are always allowed too.")
                listLink(.uncounted, policy: policy, items: items, others: others,
                         footer: "Always Allowed apps whose time is left out of \(kid.displayName)'s total for the day. Their own time still shows. Taking one off Always Allowed takes it off here too.",
                         choices: policy.alwaysAllowed)
                    .disabled(policy.alwaysAllowed.isEmpty)
                listLink(.blocked, policy: policy, items: items, others: others,
                         footer: "These never open.")
                NavigationLink {
                    InAppSitesView(items: items, entries: binding(policy, \.inAppSites))
                } label: {
                    LabeledContent("Websites inside apps", value: "\(policy.inAppSites.count)")
                }
                }
                // The family's own lists (`ItemGroup`, PLAN.md §15.8): stored as groups, shown as lists.
                ForEach(policy.groups.filter { !$0.isCategory }) { group in
                    Button { editingGroup = group } label: {
                        LabeledContent { Text("\(group.items.count)") } label: { GroupName(group: group) }
                            .walkthroughArea("policy.lists")
                    }
                    .swipeActions { Button("Delete", role: .destructive) { update(policy) { $0.removeGroup(group.id) } } }
                }
                Button("Add list") { editingGroup = ItemGroup(name: "") }.walkthroughArea("policy.lists")
            } header: {
                Text("Lists").walkthroughScrollAnchor("policy.lists")
            } footer: {
                Text("Always Allowed apps work during Downtime and don't count toward limits. Uncounted ones, chosen from those, don't count toward the day's total either. Blocked apps never open. Websites inside apps follow their app's rules there. ScreenThyme and Phone are always allowed. Lists you add do nothing by themselves: choose one in Downtime, a limit, Always Allowed, Uncounted or Blocked to use all of it at once, and a change to it changes everything that uses it.")
            }
            .disabled(model.editsBlocked)
            Section {
                NavigationLink("Content & Privacy") { RestrictionsView(restrictions: binding(policy, \.restrictions)) }
                    .walkthroughTarget("policy.content")
            }
            .disabled(model.editsBlocked)
            Section {
                NavigationLink { PolicyHistoryView(kid: kid) } label: {
                    Label("Change history", systemImage: "clock.arrow.circlepath")
                }
                .walkthroughTarget("policy.history")
            }
        }
        // Editing is blocked section by section (`.disabled(model.editsBlocked)` above), not on the whole Form: a disabled
        // Form can't scroll, and a draft started from a mirror being re-fetched would replace the kid's policy when saved.
        .navigationTitle("Screen Time")
        .walkthrough(Walkthroughs.policy(hasTemporary: stored.reverts(through: .distantFuture).contains { !$0.edits.isEmpty }), help: .policy)
        .bugButton()
        .modifier(PolicyDraftToolbar(kid: kid, stored: stored, draft: $draft, draftBase: draftBase, familyEdits: $familyEdits))
        .sheet(item: $editingWindow) { window in
            DowntimeEditor(window: window, items: items, groups: policy.groups) { saved in
                update(draft ?? policy) { policy in
                    if let index = policy.downtime.firstIndex(where: { $0.id == saved.id }) {
                        policy.downtime[index] = saved
                    } else {
                        policy.downtime.append(saved)
                    }
                }
            }
        }
        .sheet(item: $editingLimit) { limit in
            LimitEditor(limit: limit, items: items, groups: policy.groups,
                        goalDays: model.data.limitGoalDays(for: kid.id).history(of: limit.id)) { saved in
                update(draft ?? policy) { policy in
                    if let index = policy.limits.firstIndex(where: { $0.id == saved.id }) {
                        policy.limits[index] = saved
                    } else {
                        policy.limits.append(saved)
                    }
                }
            }
        }
        .sheet(item: $editingGroup) { group in
            GroupEditor(group: group, items: items, usedBy: Self.uses(of: group.id, in: policy)) { saved in
                update(policy) { policy in
                    if let index = policy.groups.firstIndex(where: { $0.id == saved.id }) {
                        policy.groups[index] = saved
                    } else {
                        policy.groups.append(saved)
                    }
                }
            }
        }
    }

    /// "Games, YouTube and 2 more": groups first, then items.
    static func names(_ ids: Set<UUID>, items: [UUID: TrackedItem], groups: [ItemGroup]) -> String {
        let names = groups.filter { ids.contains($0.id) }.map(\.name).sorted()
            + ids.compactMap { items[$0].map { AppCatalog.shared.name(of: $0, in: items) ?? $0.displayName } }.sorted()
        guard names.count > 2 else { return names.joined(separator: ", ") }
        return "\(names[0]), \(names[1]) and \(names.count - 2) more"
    }

    /// What uses group `id`: Downtime windows, limits, Always Allowed, Uncounted and Blocked.
    static func uses(of id: UUID, in policy: Policy) -> [String] {
        policy.downtime.filter { $0.items.contains(id) }.map { "Downtime \u{201C}\($0.name)\u{201D}" }
            + policy.limits.filter { !$0.allApps && $0.items.contains(id) }.map { "Limit \u{201C}\($0.name)\u{201D}" }
            + (policy.alwaysAllowed.contains(id) ? ["Always Allowed"] : [])
            + (policy.uncounted.contains(id) ? ["Uncounted"] : [])
            + (policy.blocked.contains(id) ? ["Blocked"] : [])
    }

    /// A row for one of the kid's lists, with how many entries aren't the same as the other kids'.
    private func listLink(_ list: PolicyList, policy: Policy, items: [UUID: TrackedItem],
                          others: [(kid: Kid, member: FamilyMember)], footer: String, choices: Set<UUID>? = nil) -> some View {
        let context = familyContext(list, policy: policy, items: items, others: others)
        let comparison = context.comparison
        let differences = comparison.leftOutBy.count + comparison.onlyIn.count
        return NavigationLink {
            SelectedItemsView(title: list.title, items: items, footer: footer, groups: policy.groups,
                              selection: binding(policy, list.keyPath), choices: choices, family: context)
        } label: {
            LabeledContent {
                Text("\(policy[keyPath: list.keyPath].count)")
            } label: {
                Text(list.title)
                if differences > 0 {
                    Text(differences == 1 ? "1 not the same as \(context.names(context.everyone))"
                         : "\(differences) not the same as \(context.names(context.everyone))")
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    /// `list` beside the other kids' (PLAN.md §15.15, "The family's lists"). A change for this kid goes to the draft, a
    /// change for the others to `familyEdits`.
    private func familyContext(_ list: PolicyList, policy: Policy, items: [UUID: TrackedItem],
                               others: [(kid: Kid, member: FamilyMember)]) -> FamilyListContext {
        FamilyListContext(list: list, kidName: kid.displayName, kid: FamilyMember(policy: policy, items: items),
                          others: others) { id, adding, kids, here in
            let current = FamilyMember(policy: draft ?? policy, items: items)
            let entry = current.entry(of: id)
            if here {
                update(draft ?? policy) { policy in
                    if adding {
                        policy[keyPath: list.keyPath].insert(id)
                    } else {
                        policy[keyPath: list.keyPath].remove(id)
                        if let entry { policy[keyPath: list.keyPath].subtract(current.ids(of: entry, in: list)) }
                    }
                }
            }
            guard let entry else { return }
            for kidID in kids {
                familyEdits = FamilyListEdit.appending(FamilyListEdit(kidID: kidID, list: list, entry: entry, adding: adding),
                                                       to: familyEdits)
            }
        }
    }

    private func stepWarning(_ policy: Policy, _ index: Int, up: Bool) {
        guard let percent = policy.steppingLimitWarning(index, up: up) else { return }
        update(policy) { $0.limitWarningPercents[index] = percent }
    }

    private func update(_ policy: Policy, _ change: (inout Policy) -> Void) {
        if draft == nil { draftBase = model.data.storedPolicy(for: kid.id) }
        var policy = policy
        change(&policy)
        draft = policy
    }

    private func binding<Value>(_ policy: Policy, _ keyPath: WritableKeyPath<Policy, Value>) -> Binding<Value> {
        Binding(get: { (draft ?? policy)[keyPath: keyPath] }, set: { value in update(policy) { $0[keyPath: keyPath] = value } })
    }
}

/// Save and Revert for the draft of a kid's policy, on the Screen Time and Schedule screens, and for the changes to
/// other kids' lists made beside it (`familyEdits`), saved with it.
struct PolicyDraftToolbar: ViewModifier {
    @Environment(AppModel.self) private var model
    let kid: Kid
    let stored: Policy
    @Binding var draft: Policy?
    let draftBase: Policy?
    @Binding var familyEdits: [FamilyListEdit]
    @State private var saving = false

    func body(content: Content) -> some View {
        // With the categories saved since it began (Settings › Categories), which saving mustn't undo.
        let changed = draft.map { $0.keepingCategories(of: stored) }.flatMap { $0 != stored ? $0 : nil }
        let others = model.familyChanges(besides: kid, edits: familyEdits)
        content
            .toolbar {
                if changed != nil || !others.isEmpty {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") { saving = true }
                    }
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Revert") {
                            draft = nil
                            familyEdits = []
                        }
                    }
                }
            }
            .sheet(isPresented: $saving) {
                let name = PolicyHistoryRow.namer(groups: (changed?.groups ?? []) + stored.groups,
                                                  items: model.data.items(for: kid.id), places: model.data.places,
                                                  familyPolicies: model.data.familyPolicies)
                SavePolicySheet(kidName: kid.displayName,
                                changes: changed.map { PolicyEdit.between(stored, $0).map { $0.describe(name: name) } } ?? [],
                                others: others.map { other in
                                    let before = model.data.policy(for: other.kid.id)
                                    let name = PolicyHistoryRow.namer(groups: before.groups,
                                                                      items: model.data.items(for: other.kid.id))
                                    return (other.kid.displayName,
                                            PolicyEdit.between(before, other.policy).map { $0.describe(name: name) })
                                }) { until in
                    Task {
                        // Kept when not saved (no Face ID match), to save again.
                        if let changed {
                            guard await model.save(changed, until: until, startedFrom: draftBase) else { return }
                            draft = nil
                        }
                        if await model.saveFamilyEdits(familyEdits, besides: kid, until: until) { familyEdits = [] }
                    }
                }
            }
    }
}

/// Asks on Save whether the changes are permanent or for some days, and lists them: the kid's, then each other kid's
/// changed beside them.
struct SavePolicySheet: View {
    @Environment(\.dismiss) private var dismiss
    let kidName: String
    let changes: [(title: String, details: [String])]
    var others: [(name: String, changes: [(title: String, details: [String])])] = []
    /// The midnight the changes end, or nil for permanent ones.
    let onSave: (Date?) -> Void
    @State private var temporary = false
    @State private var days = 1

    var body: some View {
        NavigationStack {
            Form {
                Section { WalkthroughRows("savePolicy.keep") {
                    Picker("Keep", selection: $temporary) {
                        Text("Permanent").tag(false)
                        Text("Temporary").tag(true)
                    }
                    .pickerStyle(.segmented).walkthroughScrollAnchor("savePolicy.keep")
                    if temporary {
                        Stepper(days == 1 ? "Today only" : "For \(days) days, from today", value: $days, in: 1...30)
                    }
                } } footer: {
                    Text(temporary ? "Changes back by itself \(PolicyHistoryRow.end(until)), on \(kidName)'s phone too. What's changed again before then stays."
                         : "Stays until someone changes it.")
                }
                if !changes.isEmpty {
                    WalkthroughSection(others.isEmpty ? "Changes" : "For \(kidName)", "savePolicy.changes") { lines(changes) }
                }
                ForEach(Array(others.enumerated()), id: \.offset) { _, other in
                    Section("Also for \(other.name)") { lines(other.changes) }
                }
            }
            .navigationTitle("Save changes")
            .navigationBarTitleDisplayMode(.inline)
            .walkthrough(Walkthroughs.savePolicy, help: .savePolicy)
            .bugButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(temporary ? until : nil)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var until: Date { TemporaryChange.until(days: days, from: Date()) }

    private func lines(_ changes: [(title: String, details: [String])]) -> some View {
        ForEach(Array(changes.enumerated()), id: \.offset) { _, line in
            VStack(alignment: .leading, spacing: 2) {
                Text(line.title)
                ForEach(line.details, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }
}

struct DowntimeEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var window: DowntimeWindow
    /// Blocks only `window.items`, not the whole phone.
    @State private var onlySome: Bool
    let items: [UUID: TrackedItem]
    let groups: [ItemGroup]
    let onSave: (DowntimeWindow) -> Void

    init(window: DowntimeWindow, items: [UUID: TrackedItem], groups: [ItemGroup], onSave: @escaping (DowntimeWindow) -> Void) {
        _window = State(initialValue: window)
        _onlySome = State(initialValue: !window.isWholePhone)
        self.items = items
        self.groups = groups
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                WalkthroughRows("downtime.times") {
                    TextField("Name", text: $window.name).walkthroughScrollAnchor("downtime.times")
                    MinutePicker(title: "From", minute: $window.startMinute)
                    MinutePicker(title: "Until", minute: $window.endMinute)
                }
                Section {
                    Picker("Blocks", selection: $onlySome) {
                        Text("Whole phone").tag(false)
                        Text("Some apps").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .walkthroughArea("downtime.blocks")
                    if onlySome {
                        NavigationLink {
                            ItemSelectionView(title: "Downtime", items: items, groups: groups, selection: $window.items)
                        } label: {
                            LabeledContent("Included", value: "\(window.items.count)")
                        }
                        .walkthroughArea("downtime.blocks")
                        SelectionRows(ids: $window.items, items: items, groups: groups)
                    }
                } header: {
                    Text("Blocks").walkthroughScrollAnchor("downtime.blocks")
                } footer: {
                    Text(onlySome ? "Only these, so other apps keep working. Always Allowed apps work too."
                         : "Everything but Always Allowed, ScreenThyme and Phone.")
                }
                Section { WalkthroughRows("downtime.days") {
                    WeekdayToggles(weekdays: $window.weekdays)
                } } header: {
                    Text("Days").walkthroughScrollAnchor("downtime.days")
                } footer: {
                    Text("None selected means every day. A window past midnight belongs to the day it starts.")
                }
            }
            .navigationTitle("Downtime")
            .walkthrough(Walkthroughs.downtimeEditor, help: .downtimeEditor)
            .bugButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if !onlySome { window.items = [] }
                        onSave(window)
                        dismiss()
                    }
                    .disabled(window.name.isEmpty || window.startMinute == window.endMinute || onlySome && window.items.isEmpty)
                }
            }
        }
    }
}

struct LimitEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var limit: AppLimit
    let items: [UUID: TrackedItem]
    var groups: [ItemGroup] = []
    /// The days judged of its goal, newest first.
    var goalDays: [LimitGoalDay] = []
    let onSave: (AppLimit) -> Void

    var body: some View {
        NavigationStack {
            Form {
                WalkthroughRows("limit.time") {
                    TextField("Name", text: $limit.name, prompt: Text(suggestedName)).walkthroughScrollAnchor("limit.time")
                    Toggle("On", isOn: $limit.enabled)
                    MinutesStepper("\(Format.minutes(limit.minutes)) a day", minutes: $limit.minutes, range: 0...720)
                }
                Section {
                    ForEach(1...7, id: \.self) { weekday in
                        let custom = limit.weekdayMinutes[weekday]
                        MinutesStepper(minutes: Binding(get: { custom ?? limit.minutes },
                                                        set: { limit.weekdayMinutes[weekday] = $0 }),
                                       range: 0...720) {
                            LabeledContent(Calendar.current.weekdaySymbols[weekday - 1],
                                           value: custom.map(Format.minutes) ?? "same")
                        }
                        .walkthroughArea("limit.days")
                        .swipeActions { Button("Same") { limit.weekdayMinutes[weekday] = nil } }
                    }
                } header: {
                    Text("Other days").walkthroughScrollAnchor("limit.days")
                }
                LimitGoalSection(limit: $limit, days: goalDays)
                if !goalDays.isEmpty { LimitGoalHistorySection(days: goalDays, preview: 7) }
                Section {
                    Toggle("All apps and websites", isOn: $limit.allApps)
                        .walkthroughArea("limit.apps")
                    if !limit.allApps {
                        NavigationLink {
                            ItemSelectionView(title: "Limit", items: items, groups: groups, selection: $limit.items)
                        } label: {
                            LabeledContent("Included", value: "\(limit.items.count)")
                        }
                        .walkthroughArea("limit.apps")
                        SelectionRows(ids: $limit.items, items: items, groups: groups)
                    }
                } header: {
                    Text("Apps, websites, categories and lists").walkthroughScrollAnchor("limit.apps")
                } footer: {
                    if limit.allApps {
                        Text("Everything but Always Allowed, ScreenThyme and Phone. Checked every minute of use.")
                    } else if oneByOneCount > ShieldBudget.cap {
                        Text("An iPhone blocks at most \(ShieldBudget.cap) apps one by one, for limits, Downtime and Blocked together. Past that, ScreenThyme blocks the ones used most recently, and any other about a minute after it's opened. Categories and All apps have no such cap.")
                    }
                }
            }
            .navigationTitle("App Limit")
            .walkthrough(Walkthroughs.limitEditor(hasHistory: !goalDays.isEmpty), help: .limitEditor)
            .bugButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if limit.name.isEmpty { limit.name = suggestedName }
                        limit.keepGoalBelowLimit()
                        onSave(limit)
                        dismiss()
                    }
                    .disabled(!limit.allApps && limit.items.isEmpty)
                }
            }
        }
    }

    /// A scanned app goes by the app it's matched to; an unmatched one has no name, so it only counts.
    private var suggestedName: String {
        if limit.allApps { return "All apps" }
        let chosenGroups = groups.filter { limit.items.contains($0.id) }
        let chosenItems = limit.items.compactMap { items[$0] }
        let names = chosenGroups.map(\.name).sorted()
            + chosenItems.compactMap { AppCatalog.shared.name(of: $0, in: items) }.sorted()
        let count = chosenGroups.count + chosenItems.count
        guard let first = names.first ?? chosenItems.first?.displayName else { return "Limit" }
        return count > 1 ? "\(first) and \(count - 1) more" : first
    }

    /// Apps and websites the limit names, directly or through its groups: iOS shields them one by one.
    private var oneByOneCount: Int {
        let ids = limit.items.union(groups.filter { limit.items.contains($0.id) }.flatMap(\.members))
        return ids.filter { items[$0].map { $0.kind != .category } == true }.count
    }
}

/// The groups and items of a selection, groups first. Swipe a row left to take it out.
struct SelectionRows: View {
    @Binding var ids: Set<UUID>
    let items: [UUID: TrackedItem]
    let groups: [ItemGroup]

    var body: some View {
        ForEach(groups.filter { ids.contains($0.id) }.sorted { $0.name < $1.name }) { group in
            GroupName(group: group).swipeActions { removeButton(group.id) }
        }
        ForEach(ids.compactMap { items[$0] }.sorted { $0.displayName < $1.displayName }) { item in
            ItemName(item: item).swipeActions { removeButton(item.id) }
        }
    }

    private func removeButton(_ id: UUID) -> some View {
        Button("Remove", role: .destructive) { ids.remove(id) }
    }
}

/// One of the family's own lists (a group, `ItemGroup`): a name and apps, websites and Apple's categories (PLAN.md §15.8).
struct GroupEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var group: ItemGroup
    let items: [UUID: TrackedItem]
    /// Downtime windows, limits and lists that use the group.
    let usedBy: [String]
    let onSave: (ItemGroup) -> Void

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $group.name, prompt: Text("Games")).walkthroughTarget("group.name")
                Section {
                    NavigationLink {
                        ItemSelectionView(title: group.name.isEmpty ? "List" : group.name, items: items, selection: $group.items)
                    } label: {
                        LabeledContent("Included", value: "\(group.items.count)")
                    }
                    .walkthroughTarget("group.items")
                    SelectionRows(ids: $group.items, items: items, groups: [])
                } header: {
                    Text("Apps, websites and categories")
                } footer: {
                    Text(usedBy.isEmpty ? "Choose the list in Downtime, limits, Always Allowed, Uncounted or Blocked."
                         : "Used by \(usedBy.joined(separator: ", ")).")
                }
            }
            .navigationTitle("List")
            .walkthrough(Walkthroughs.groupEditor, help: .groupEditor)
            .bugButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        group.name = group.name.trimmingCharacters(in: .whitespaces)
                        onSave(group)
                        dismiss()
                    }
                    .disabled(group.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

/// Multi-select over the kid's categories, apps and websites, as found in Apple's data, and the parents' groups. For a
/// list the family shares (`family`), a switch makes each tick and untick for the other kids too.
struct ItemSelectionView: View {
    let title: String
    let items: [UUID: TrackedItem]
    var groups: [ItemGroup] = []
    /// The items and groups to choose from; nil for all of them.
    var choices: Set<UUID>?
    /// Shown when `choices` is empty.
    var emptyMessage = "Nothing is Always Allowed yet."
    @Binding var selection: Set<UUID>
    var family: FamilyListContext?
    @State private var search = ""
    @State private var forEveryone = false

    var body: some View {
        // Only items with a token can be shielded: those from the app scan on the kid's phone (PLAN.md §15.3).
        // Scanned apps get a name to sort and search by once matched to Apple's data (§15.6).
        let catalog = AppCatalog.shared
        let named = items.values.filter { $0.tokenData != nil && choices?.contains($0.id) != false }
            .map { ($0, catalog.name(of: $0, in: items)) }
        let groups = groups.filter { choices?.contains($0.id) != false }
        // With custom categories set up, they stand in for Apple's (PLAN.md §15.14).
        let hasCategories = groups.contains(where: \.isCategory)
        List {
            if let family, !family.others.isEmpty {
                Section {
                    Toggle("Also for \(family.names(family.everyone))", isOn: $forEveryone)
                        .walkthroughTarget("select.everyone")
                } footer: {
                    Text(family.list == .uncounted
                         ? "Each tick and untick changes their lists too, where it's Always Allowed for them. Saved with \(family.kidName)'s changes."
                         : "Each tick and untick changes their lists too, where their phone has it. Saved with \(family.kidName)'s changes.")
                }
            }
            if choices?.isEmpty == true {
                Text(emptyMessage).foregroundStyle(.secondary)
            } else if named.isEmpty && groups.isEmpty {
                Text("On the kid's phone, open ScreenThyme and scan apps under Apps for Screen Time.")
                    .foregroundStyle(.secondary)
            }
            let shownGroups = groups.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            ForEach([true, false], id: \.self) { categories in
                let section = shownGroups.filter { $0.isCategory == categories }
                if !section.isEmpty {
                    Section(categories ? "Categories" : "Lists") {
                        ForEach(section) { group in
                            Button { toggle(group.id) } label: {
                                HStack {
                                    GroupName(group: group)
                                    Spacer()
                                    if !group.isCategory { Text("\(group.items.count)").foregroundStyle(.secondary) }
                                    if selection.contains(group.id) { Image(systemName: "checkmark").foregroundStyle(.tint) }
                                }
                                .walkthroughArea("select.items")
                            }
                            .tint(.primary)
                        }
                    }
                }
            }
            ForEach(hasCategories ? [ItemKind.app, .domain] : [ItemKind.category, .app, .domain], id: \.self) { kind in
                let group = named.filter { $0.0.kind == kind && $0.1 != nil
                    && (search.isEmpty || $0.1!.localizedCaseInsensitiveContains(search)) }
                    .sorted { $0.1!.localizedCaseInsensitiveCompare($1.1!) == .orderedAscending }
                if !group.isEmpty {
                    Section(kind.pluralTitle) {
                        ForEach(group, id: \.0.id) { row($0.0) }
                    }
                }
            }
            // Never used since the scan (or a category): only Apple's label knows the name.
            let unnamed = named.filter { $0.1 == nil && !(hasCategories && $0.0.kind == .category) }.map(\.0)
                .sorted { $0.kind.rawValue < $1.kind.rawValue }
            if search.isEmpty, !unnamed.isEmpty {
                Section {
                    ForEach(unnamed) { row($0) }
                } header: {
                    Text("Not matched yet")
                } footer: {
                    Text("Apps get a name to search by the first time they're used for a minute after the scan.")
                }
            }
        }
        .searchable(text: $search)
        .navigationTitle(title)
        .walkthrough(Walkthroughs.itemSelection(sharesList: family.map { !$0.others.isEmpty } ?? false), help: .itemSelection(title))
        .bugButton()
    }

    private func row(_ item: TrackedItem) -> some View {
        Button { toggle(item.id) } label: {
            HStack {
                ItemName(item: item)
                Spacer()
                if selection.contains(item.id) { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
            .walkthroughArea("select.items")
        }
        .tint(.primary)
    }

    /// Chooses `id`, or takes it out; with the switch on, for the other kids too.
    private func toggle(_ id: UUID) {
        let adding = !selection.contains(id)
        if adding { selection.insert(id) } else { selection.remove(id) }
        if forEveryone, let family { family.apply(id, adding, family.everyone, false) }
    }
}

/// Content & Privacy restrictions available to third-party apps.
struct RestrictionsView: View {
    @Binding var restrictions: Restrictions

    var body: some View {
        Form {
            WalkthroughSection("App Store", "content.appStore") {
                Toggle("Block installing apps", isOn: $restrictions.denyAppInstallation)
                Toggle("Block deleting apps", isOn: $restrictions.denyAppRemoval)
                Toggle("Block in-app purchases", isOn: $restrictions.denyInAppPurchases)
                Toggle("Always require password", isOn: $restrictions.requirePasswordForPurchases)
                Picker("Apps up to", selection: $restrictions.maximumAppRating) {
                    Text("All").tag(Int?.none)
                    ForEach(Restrictions.appRatings, id: \.0) { Text($0.1).tag(Int?.some($0.0)) }
                }
            }
            WalkthroughSection("Media", "content.media") {
                Toggle("Block explicit music, podcasts and books", isOn: $restrictions.denyExplicitContent)
                Picker("Movies up to", selection: $restrictions.maximumMovieRating) {
                    Text("All").tag(Int?.none)
                    ForEach(Restrictions.movieRatings, id: \.0) { Text($0.1).tag(Int?.some($0.0)) }
                }
                Picker("TV shows up to", selection: $restrictions.maximumTVShowRating) {
                    Text("All").tag(Int?.none)
                    ForEach(Restrictions.tvRatings, id: \.0) { Text($0.1).tag(Int?.some($0.0)) }
                }
                Toggle("Block sexual content in books", isOn: $restrictions.denyBookstoreErotica)
                Toggle("Block Apple Music", isOn: $restrictions.denyMusicService)
            }
            WalkthroughSection("Web", "content.web") {
                Picker("Websites", selection: Binding(get: { WebMode(restrictions.webFilter) }, set: { mode in
                    restrictions.webFilter = mode.filter(keeping: restrictions.webFilter)
                })) {
                    ForEach(WebMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                switch restrictions.webFilter {
                case .unrestricted:
                    EmptyView()
                case let .limitAdult(allowed, blocked):
                    DomainListLink(title: "Always allow", domains: Binding(get: { allowed }, set: {
                        restrictions.webFilter = .limitAdult(allowed: $0, blocked: blocked)
                    }))
                    DomainListLink(title: "Never allow", domains: Binding(get: { blocked }, set: {
                        restrictions.webFilter = .limitAdult(allowed: allowed, blocked: $0)
                    }))
                case let .allowedOnly(allowed):
                    DomainListLink(title: "Allowed websites", domains: Binding(get: { allowed }, set: {
                        restrictions.webFilter = .allowedOnly($0)
                    }))
                }
                Toggle("Block Safari AutoFill", isOn: $restrictions.denySafariAutoFill)
            }
            WalkthroughSection("Other", "content.other") {
                Toggle("Block Siri", isOn: $restrictions.denySiri)
                Toggle("Block multiplayer games", isOn: $restrictions.denyMultiplayerGaming)
                Toggle("Block adding Game Center friends", isOn: $restrictions.denyAddingFriends)
            }
            Section { WalkthroughRows("content.changes") {
                Toggle("Lock accounts", isOn: $restrictions.lockAccounts)
                Toggle("Lock passcode", isOn: $restrictions.lockPasscode)
                Toggle("Lock cellular data per app", isOn: $restrictions.lockAppCellularData)
                Toggle("Lock cellular plan", isOn: $restrictions.lockCellularPlan)
                Toggle("Lock eSIM", isOn: $restrictions.lockESIM)
                Toggle("Require automatic date and time", isOn: $restrictions.requireAutomaticDateAndTime)
            } } header: {
                Text("Changes").walkthroughScrollAnchor("content.changes")
            } footer: {
                Text("Automatic date and time keeps Downtime and limits from being dodged by changing the clock.")
            }
        }
        .navigationTitle("Content & Privacy")
        .walkthrough(Walkthroughs.contentPrivacy, help: .contentPrivacy)
        .bugButton()
    }

    enum WebMode: CaseIterable {
        case unrestricted, limitAdult, allowedOnly

        init(_ filter: WebFilter) {
            switch filter {
            case .unrestricted: self = .unrestricted
            case .limitAdult: self = .limitAdult
            case .allowedOnly: self = .allowedOnly
            }
        }

        var title: String { filter(keeping: .unrestricted).modeTitle }

        func filter(keeping old: WebFilter) -> WebFilter {
            switch (self, old) {
            case (.unrestricted, _): .unrestricted
            case (.limitAdult, .limitAdult): old
            case (.limitAdult, _): .limitAdult(allowed: [], blocked: [])
            case (.allowedOnly, .allowedOnly): old
            case (.allowedOnly, _): .allowedOnly([])
            }
        }
    }
}

struct DomainListLink: View {
    let title: String
    @Binding var domains: [String]

    var body: some View {
        NavigationLink {
            DomainListView(title: title, domains: $domains)
        } label: {
            LabeledContent(title, value: "\(domains.count)")
        }
    }
}

struct DomainListView: View {
    let title: String
    @Binding var domains: [String]
    @State private var newDomain = ""

    var body: some View {
        List {
            ForEach(domains, id: \.self) { Text($0) }
                .onDelete { domains.remove(atOffsets: $0) }
            HStack {
                TextField("example.com", text: $newDomain)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    .autocorrectionDisabled()
                Button("Add") {
                    domains.append(newDomain.trimmingCharacters(in: .whitespaces).lowercased())
                    newDomain = ""
                }
                .disabled(newDomain.isEmpty)
            }
            .walkthroughTarget("domains.add")
        }
        .navigationTitle(title)
        .walkthrough(Walkthroughs.websiteList, help: .websiteList(title))
        .bugButton()
    }
}

struct MinutePicker: View {
    let title: String
    @Binding var minute: Int

    var body: some View {
        let start = Calendar.current.startOfDay(for: Date())
        DatePicker(title, selection: Binding(
            get: { start.addingTimeInterval(Double(minute) * 60) },
            set: {
                let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
                minute = parts.hour! * 60 + parts.minute!
            }), displayedComponents: .hourAndMinute)
    }
}

struct WeekdayToggles: View {
    @Binding var weekdays: Set<Int>

    var body: some View {
        ForEach(1...7, id: \.self) { weekday in
            Toggle(Calendar.current.weekdaySymbols[weekday - 1], isOn: Binding(
                get: { weekdays.contains(weekday) },
                set: { if $0 { weekdays.insert(weekday) } else { weekdays.remove(weekday) } }))
        }
    }
}

extension ItemKind {
    var pluralTitle: String {
        switch self {
        case .app: "Apps"
        case .domain: "Websites"
        case .category: "Categories"
        }
    }
}
