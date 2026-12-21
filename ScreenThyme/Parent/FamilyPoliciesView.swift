import BugFilerUI
import SwiftUI
import ThymeCore

/// The family's policies (PLAN.md, "Family policies"), by name: each opens to its setting for every category. Shared by
/// every kid; none is applied to a kid yet.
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
                            Text(policy.name)
                            Text(Self.summary(policy, categories: categories, family: family))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { offsets in
                    let deleting = offsets.map { policies[$0] }
                    Task { for policy in deleting { await model.delete(familyPolicy: policy) } }
                }
            } footer: {
                Text("A policy sets each category, Apple's and your own, to allowed or prohibited. Policies are for "
                     + "the whole family: give one to a kid's scheduled policy in Settings › Kids › the kid › Schedule. None is "
                     + "enforced yet.")
            }
        }
        .navigationTitle("Policies")
        .bugButton(help: .familyPolicies)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add policy", systemImage: "plus") {
                    Task {
                        if let policy = await model.addFamilyPolicy() { opened = FamilyPolicyID(id: policy.id) }
                    }
                }
                .disabled(model.editsBlocked)
            }
        }
        .navigationDestination(item: $opened) { FamilyPolicyView(id: $0.id) }
    }

    /// "Prohibits Games and Social", or that it allows everything.
    static func summary(_ policy: FamilyPolicy, categories: [String], family: FamilyCategories) -> String {
        let prohibited = policy.prohibited(of: categories).map(family.name(of:))
        return prohibited.isEmpty ? "Allows every category"
            : "Prohibits " + prohibited.formatted(.list(type: .and))
    }
}

/// Opens one policy: a value of its own, so it doesn't open another screen's `UUID` destination.
struct FamilyPolicyID: Hashable, Identifiable {
    let id: UUID
}

/// One family policy: its name and its setting for each category, each saved at once.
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
        .bugButton(help: .familyPolicy)
        .onAppear { nameText = policies.all[id]?.name ?? "" }
        .onDisappear { saveName() }
        .confirmationDialog("Delete this policy?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete policy", role: .destructive) {
                guard let policy = policies.all[id] else { return }
                Task {
                    await model.delete(familyPolicy: policy)
                    dismiss()
                }
            }
        } message: {
            let count = model.uses(of: id).count
            Text("It's deleted on every parent's phone." + (count == 0 ? ""
                : " \(count == 1 ? "A kid's schedule uses" : "Kids' schedules use") it \(count == 1 ? "once" : "\(count) times"), "
                + "and will show it as deleted until you choose another."))
        }
    }

    @ViewBuilder
    private func content(_ policy: FamilyPolicy, policies: FamilyPolicies) -> some View {
        Section {
            TextField("Name", text: $nameText)
                .onSubmit(saveName)
                .submitLabel(.done)
        } header: {
            Text("Name")
        } footer: {
            if FamilyPolicy.cleaned(nameText) == nil {
                Text("A policy needs a name.").foregroundStyle(.orange)
            } else if policies.isTaken(nameText, except: id) {
                Text("Another policy has this name.").foregroundStyle(.orange)
            }
        }
        PolicyCategoriesSection(id: id, policy: policy)
        let users = model.uses(of: id)
        Section {
            if users.isEmpty {
                Text("No kid's schedule uses this policy.").foregroundStyle(.secondary)
            }
            ForEach(users) { use in
                NavigationLink { ScheduleView(kid: use.kid) } label: {
                    LabeledContent(use.name, value: use.kid.displayName)
                }
            }
        } header: {
            Text("Used by")
        } footer: {
            Text("\(Schedule.defaultModeName) and each scheduled policy choose their family policy in Settings › Kids › the kid › Schedule.")
        }
        Section {
            Button("Delete policy", role: .destructive) { confirmingDelete = true }
                .disabled(model.editsBlocked)
        }
    }

    /// Saves the name typed, when it's a new one that's not blank or another policy's.
    private func saveName() {
        let policies = model.data.familyPolicies
        guard let policy = policies.all[id], !policy.isDeleted, !policies.isTaken(nameText, except: id),
              FamilyPolicy.cleaned(nameText) != policy.name, let renamed = policy.renamed(nameText) else { return }
        Task { await model.save(familyPolicy: renamed) }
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
            }
        } header: {
            Text("Categories")
        } footer: {
            Text("Under each category, the apps and websites your kids used most in it in the last 7 days, or 30 when "
                 + "a category has few. Rename "
                 + "categories and add your own in Settings › Categories. A category added later starts "
                 + "allowed.")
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
