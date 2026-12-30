import BugFilerUI
import SwiftUI
import ThymeCore

/// The family's policies (PLAN.md, "Family policies"), by name: each opens to its utilization and its setting for every
/// category. Shared by every kid; a kid's phone enforces the one in effect: its utilization and prohibited categories.
struct FamilyPoliciesView: View {
    @Environment(AppModel.self) private var model
    @State private var opened: FamilyPolicyID?

    var body: some View {
        let policies = model.data.familyPolicies.listed
        let categories = FamilyPolicies.categories(family: model.data.categoryFamily)
        let family = model.data.categoryFamily
        List {
            RebuildingNotice()
            Section {
                if policies.isEmpty {
                    Text("No policies yet. Tap + to add one.").foregroundStyle(.secondary)
                }
                ForEach(policies) { policy in
                    // A link with its destination, not a value: Settings opens this screen the same way, and a value
                    // pushed here finds no destination (a blank screen with a warning).
                    NavigationLink { FamilyPolicyView(id: policy.id) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                Text(policy.name)
                                if policy.isFavorite {
                                    Image(systemName: "star.fill").font(.caption)
                                        .foregroundStyle(policy.color?.color ?? .orange)
                                        .accessibilityLabel("Favorite")
                                }
                            }
                            Text(Self.summary(policy, categories: categories, family: family))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .walkthroughArea(policy.id == policies.first?.id ? "policies.first" : nil)
                    }
                }
                .onDelete { offsets in
                    let deleting = offsets.map { policies[$0] }
                    Task { for policy in deleting { await model.delete(familyPolicy: policy) } }
                }
            } footer: {
                Text("A policy sets how much of the time a phone can be used, and each category, Apple's and your "
                     + "own, to allowed or prohibited. Policies are for the whole family: give one to a kid's Default "
                     + "or scheduled policy in Settings › Kids › the kid › Schedule. The kid's phone enforces the one in "
                     + "effect. Favorites (★) are buttons on each kid's page, to apply for a while in place of the schedule.")
            }
        }
        .navigationTitle("Policies")
        .walkthrough(Walkthroughs.familyPolicies, help: .familyPolicies)
        .bugButton()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    Task {
                        if let policy = await model.addFamilyPolicy() { opened = FamilyPolicyID(id: policy.id) }
                    }
                } label: {
                    Label("Add policy", systemImage: "plus")
                }
                .disabled(model.editsBlocked)
            }
        }
        .navigationDestination(item: $opened) { FamilyPolicyView(id: $0.id) }
    }

    /// "75% of each hour · Prohibits Games and Social", or that it allows everything.
    static func summary(_ policy: FamilyPolicy, categories: [String], family: FamilyCategories) -> String {
        let prohibited = policy.prohibited(of: categories).map(family.name(of:))
        let settings = prohibited.isEmpty ? "Allows every category"
            : "Prohibits " + prohibited.formatted(.list(type: .and))
        return policy.utilization.isLimited ? "\(policy.utilization.summary) · \(settings)" : settings
    }
}

/// Opens one policy: a value of its own, so it doesn't open another screen's `UUID` destination.
struct FamilyPolicyID: Hashable, Identifiable {
    let id: UUID
}

/// One family policy: its name, utilization and setting for each category, each saved at once.
struct FamilyPolicyView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let id: UUID
    @State private var nameText = ""
    @State private var confirmingDelete = false

    var body: some View {
        let policies = model.data.familyPolicies
        Form {
            RebuildingNotice()
            if let policy = policies.all[id], !policy.isDeleted {
                content(policy, policies: policies)
            } else {
                Text("This policy was deleted.").foregroundStyle(.secondary)
            }
        }
        .navigationTitle(policies.all[id]?.name ?? "Policy")
        .navigationBarTitleDisplayMode(.inline)
        .walkthrough(Walkthroughs.familyPolicy, help: .familyPolicy)
        .bugButton()
        .onAppear { nameText = policies.all[id]?.name ?? "" }
        .onDisappear { saveName() }
        .confirmationDialog("Delete this policy?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete policy", role: .destructive) {
                guard let policy = policies.all[id] else { return }
                Task {
                    if await model.delete(familyPolicy: policy) { dismiss() }
                }
            }
        } message: {
            let count = model.uses(of: id).count
            // Kids this policy is applied to now, in place of their schedule (PLAN.md "Overrides").
            let overridden = model.data.sortedKids.filter { kid in
                model.data.policy(for: kid.id).schedule.override(at: Date())?.policy == id
            }.map(\.displayName)
            Text("It's deleted on every parent's phone." + (count == 0 ? ""
                : " \(count == 1 ? "A kid's schedule uses" : "Kids' schedules use") it \(count == 1 ? "once" : "\(count) times"), "
                + "and will show it as deleted until you choose another.")
                + (overridden.isEmpty ? "" : " \(overridden.formatted(.list(type: .and))) \(overridden.count == 1 ? "goes" : "go") back to "
                    + "their schedule, in place of this policy."))
        }
    }

    @ViewBuilder
    private func content(_ policy: FamilyPolicy, policies: FamilyPolicies) -> some View {
        Section {
            TextField("Name", text: $nameText)
                .onSubmit(saveName)
                .submitLabel(.done)
                .walkthroughTarget("familyPolicy.name")
        } header: {
            Text("Name")
        } footer: {
            if FamilyPolicy.cleaned(nameText) == nil {
                Text("A policy needs a name.").foregroundStyle(.orange)
            } else if policies.isTaken(nameText, except: id) {
                Text("Another policy has this name.").foregroundStyle(.orange)
            }
        }
        FavoriteSection(policy: policy)
        UtilizationSection(id: id, policy: policy)
        PolicyCategoriesSection(id: id, policy: policy)
        let users = model.uses(of: id)
        Section { WalkthroughRows("familyPolicy.users") {
            if users.isEmpty {
                Text("No kid's schedule uses this policy.").foregroundStyle(.secondary)
            }
            ForEach(users) { use in
                NavigationLink { ScheduleView(kid: use.kid) } label: {
                    LabeledContent(use.name, value: use.kid.displayName)
                }
            }
        } } header: {
            Text("Used by").walkthroughScrollAnchor("familyPolicy.users")
        } footer: {
            Text("\(Schedule.defaultModeName) and each scheduled policy choose their family policy in Settings › Kids › the kid › Schedule.")
        }
        Section {
            Button("Delete policy", role: .destructive) { confirmingDelete = true }
                .disabled(model.editsBlocked)
        }
    }

    /// Saves the name typed, when it's a new one that's not blank or another policy's. Without Face ID the old name
    /// comes back.
    private func saveName() {
        let policies = model.data.familyPolicies
        guard let policy = policies.all[id], !policy.isDeleted, !policies.isTaken(nameText, except: id),
              FamilyPolicy.cleaned(nameText) != policy.name, let renamed = policy.renamed(nameText) else { return }
        Task {
            if await !model.save(familyPolicy: renamed) { nameText = model.data.familyPolicies.all[id]?.name ?? policy.name }
        }
    }
}

/// Whether the policy is a favorite: a button on each kid's page (Kids › the kid) that applies it for a while, in place
/// of the kid's schedule (PLAN.md "Overrides"), and that button's color. Each saved at once, after Face ID.
private struct FavoriteSection: View {
    @Environment(AppModel.self) private var model
    let policy: FamilyPolicy

    var body: some View {
        Section { WalkthroughRows("familyPolicy.favorite") {
            Toggle(isOn: Binding(get: { policy.isFavorite }, set: { favorite in
                Task { await model.save(familyPolicy: policy.setting(favorite: favorite)) }
            })) {
                Label("Favorite", systemImage: "star")
            }
            .disabled(model.editsBlocked)
            .walkthroughScrollAnchor("familyPolicy.favorite")
            if policy.isFavorite {
                PolicyColorPicker(selection: policy.color) { color in
                    Task { await model.save(familyPolicy: policy.setting(color: color)) }
                }
                .disabled(model.editsBlocked)
            }
        } } footer: {
            Text("A favorite is a button on each kid's page (Kids › the kid), to apply this policy for a while, until a time or until you end it, in place of the kid's schedule."
                 + (policy.isFavorite ? " Its color is the button's, and the policy's wherever it shows as applied." : ""))
        }
    }
}

/// A policy's Utilization section (PLAN.md "Utilization"): how much of any window of the clock the phone can be used,
/// enforced with breaks on the kid's phone. Each change is saved at once, as the categories' are.
private struct UtilizationSection: View {
    @Environment(AppModel.self) private var model
    let id: UUID
    let policy: FamilyPolicy

    var body: some View {
        let utilization = policy.utilization
        Section { WalkthroughRows("familyPolicy.utilization") {
            Picker("Use", selection: binding(\.percent)) {
                ForEach(Utilization.percents.reversed(), id: \.self) { percent in
                    Text(percent == 100 ? "No limit" : "\(percent)% of the time").tag(percent)
                }
            }
            .disabled(model.editsBlocked)
            if utilization.isLimited {
                Picker("Measured over", selection: binding(\.windowMinutes)) {
                    ForEach(Utilization.windows, id: \.self) { Text("Any \(Utilization.windowName($0))").tag($0) }
                }
                .disabled(model.editsBlocked)
            }
        } } header: {
            Text("Utilization").walkthroughScrollAnchor("familyPolicy.utilization")
        } footer: {
            if utilization.isLimited {
                Text("At most \(Utilization.duration(utilization.budgetSeconds)) of use in any "
                     + "\(Utilization.windowName(utilization.windowMinutes)): \(utilization.example) when used without a rest. "
                     + "A shorter break comes after rests too short to make room. During a break everything but "
                     + "Always Allowed apps is blocked; Always Allowed apps, ScreenThyme and Phone don't count. "
                     + "Kids can ask for more time or take one more minute. The kid's phone enforces it itself, "
                     + "even offline, whenever this policy is in effect.")
            } else {
                Text("Choose less than all of the time for breaks: at 75% of any hour, 45 minutes of use means a 15 minute break.")
            }
        }
    }

    /// One of the utilization's parts, saved on change.
    private func binding(_ part: WritableKeyPath<Utilization, Int>) -> Binding<Int> {
        Binding(get: { policy.utilization[keyPath: part] }, set: { value in
            guard let current = model.data.familyPolicies.all[id], current.utilization[keyPath: part] != value else { return }
            var utilization = current.utilization
            utilization[keyPath: part] = value
            Task { await model.save(familyPolicy: current.setting(utilization: utilization)) }
        })
    }
}

/// A policy's Categories section: each category's setting, with its most used apps and websites under it. A view of
/// its own, so typing the policy's name doesn't recount the family's week (`FamilyData.categoryExamples`).
private struct PolicyCategoriesSection: View {
    @Environment(AppModel.self) private var model
    let id: UUID
    let policy: FamilyPolicy

    var body: some View {
        let family = model.data.categoryFamily
        let examples = model.data.categoryExamples()
        Section {
            ForEach(FamilyPolicies.categories(family: family), id: \.self) { key in
                VStack(alignment: .leading, spacing: 6) {
                    Picker(selection: Binding(
                        get: { policy.setting(for: key) },
                        set: { setting in
                            guard let current = model.data.familyPolicies.all[id], current.setting(for: key) != setting else { return }
                            Task { await model.save(familyPolicy: current.setting(key, to: setting)) }
                        }
                    )) {
                        ForEach(FamilyPolicy.Setting.allCases, id: \.self) { Text($0.label).tag($0) }
                    } label: {
                        Text(family.name(of: key))
                        if family.own.contains(key) {
                            Text("Your category").font(.caption)
                        } else if family.name(of: key) != key {
                            Text("Apple's \(key)").font(.caption)
                        }
                    }
                    .disabled(model.editsBlocked)
                    // Under the picker, not in its label: token labels don't render inside menus.
                    if let examples = examples[key] {
                        CategoryExamplesList(examples: examples)
                    }
                }
                .walkthroughArea("familyPolicy.categories")
            }
        } header: {
            Text("Categories").walkthroughScrollAnchor("familyPolicy.categories")
        } footer: {
            Text("Under each category, the apps and websites your kids used most in it in the last 7 days, or 30 when "
                 + "a category has few. Rename "
                 + "categories and add your own in Settings › Categories. A category added later starts "
                 + "allowed. While this policy is in effect, a prohibited category is blocked on the kid's phone, "
                 + "except Always Allowed apps; your kid can ask for more time.")
        }
    }
}

/// A category's most used apps and websites (`CategoryExamples`), icon and name, one to a line.
private struct CategoryExamplesList: View {
    let examples: [CategoryExamples.Example]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(examples, id: \.item.id) { example in
                ItemName(item: example.item, iconSlot: 22)
                    .lineLimit(1)
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }
}
