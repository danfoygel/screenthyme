import BugFilerUI
import SwiftUI
import ThymeCore

/// An Always Allowed, Uncounted or Blocked list, read-only: categories, apps and websites, by name. With a `selection`
/// (on parents' phones), Edit opens the full list to choose from. With `family`, entries other kids' lists don't share
/// are highlighted, with swipes to match them (PLAN.md §15.15, "The family's lists").
struct SelectedItemsView: View {
    let title: String
    var ids: Set<UUID> = []
    let items: [UUID: TrackedItem]
    let footer: String
    /// The parents' groups (their own lists), which a selection may name (parents' phones only).
    var groups: [ItemGroup] = []
    var selection: Binding<Set<UUID>>?
    /// What Edit may choose from (items and groups); nil for every scanned item and group.
    var choices: Set<UUID>?
    var family: FamilyListContext?
    @State private var editing = false

    var body: some View {
        let ids = selection?.wrappedValue ?? ids
        let catalog = AppCatalog.shared
        let stale = Policy.staleItems(ids, items: items)
        let listed = ids.compactMap { items[$0] }.map { ($0, catalog.name(of: $0, in: items) ?? "") }
        let live = listed.filter { !stale.contains($0.0.id) }
        let chosenGroups = groups.filter { ids.contains($0.id) }.sorted { $0.name < $1.name }
        let comparison = family.map(\.comparison) ?? FamilyListComparison()
        List {
            if !chosenGroups.isEmpty {
                Section("Lists") {
                    ForEach(chosenGroups) { group in entryRow(group.id, comparison) { GroupName(group: group) } }
                }
            }
            ForEach([ItemKind.category, .app, .domain], id: \.self) { kind in
                let group = live.filter { $0.0.kind == kind }
                    .sorted { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }
                if !group.isEmpty {
                    Section(kind.pluralTitle) {
                        ForEach(group, id: \.0.id) { item in
                            entryRow(item.0.id, comparison) { ItemDetailsLink(item: item.0) { ItemName(item: item.0) } }
                        }
                    }
                }
            }
            if let family, !comparison.onlyIn.isEmpty {
                othersSection(family, comparison)
            }
            let gone = listed.filter { stale.contains($0.0.id) }
                .sorted { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }
            if !gone.isEmpty {
                Section {
                    ForEach(gone, id: \.0.id) { item in
                        staleRow(item.0)
                            .swipeActions {
                                if let selection {
                                    Button("Remove", role: .destructive) { selection.wrappedValue.remove(item.0.id) }
                                }
                            }
                    }
                    if let selection, gone.count > 1 {
                        Button("Remove these", role: .destructive) { selection.wrappedValue.subtract(stale) }
                    }
                } header: {
                    Text("No longer on the phone")
                } footer: {
                    Text("Deleted, or left out of the latest app scan: these block and allow nothing.")
                }
            }
            // Removed from this phone's items since the parent chose it.
            let missing = ids.count - listed.count - chosenGroups.count
            Section {
                if ids.isEmpty {
                    Text("None").foregroundStyle(.secondary)
                } else if missing > 0 {
                    Text(missing == 1 ? "1 app this phone doesn't know" : "\(missing) apps this phone doesn't know")
                        .foregroundStyle(.secondary)
                }
            } footer: {
                if let family, !family.others.isEmpty {
                    Text(footer + " Orange: not the same on \(family.names(family.everyone))'s lists, counting only what their phones have. Swipe a row to match, or to change it for everyone; changes wait for Save.")
                } else {
                    Text(footer)
                }
            }
        }
        .navigationTitle(title)
        .walkthrough(Walkthroughs.selectedItems(
            canEdit: selection != nil, sharesList: family.map { !$0.others.isEmpty } ?? false, hasOthers: !comparison.onlyIn.isEmpty), help: .selectedItems(title, canEdit: selection != nil, family: family != nil))
        .bugButton()
        .toolbar {
            if selection != nil { Button { editing = true } label: { Text("Edit") } }
        }
        .navigationDestination(isPresented: $editing) {
            if let selection {
                ItemSelectionView(title: title, items: items, groups: groups, choices: choices, selection: selection,
                                  family: family)
            }
        }
    }

    /// An entry of the list: highlighted when other kids' lists leave it out, with swipes to remove it (here, or for
    /// everyone) and to add it for those kids.
    @ViewBuilder
    private func entryRow(_ id: UUID, _ comparison: FamilyListComparison, @ViewBuilder label: () -> some View) -> some View {
        let leftOut = comparison.leftOutBy[id] ?? []
        VStack(alignment: .leading, spacing: 2) {
            label()
            if let family, !leftOut.isEmpty {
                Label("Not for \(family.names(leftOut))", systemImage: "person.2.slash")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .walkthroughArea("selected.items")
        .listRowBackground(leftOut.isEmpty ? nil : Color.orange.opacity(0.12))
        .swipeActions(edge: .trailing) {
            if let family, selection != nil {
                Button("Remove", role: .destructive) { family.apply(id, false, [], true) }
                if !family.others.isEmpty {
                    Button("Remove for all") { family.apply(id, false, family.everyone, true) }
                        .tint(.orange)
                }
            }
        }
        .swipeActions(edge: .leading) {
            if let family, !leftOut.isEmpty {
                Button("Add for \(family.names(leftOut))") { family.apply(id, true, leftOut, false) }
                    .tint(.blue)
            }
        }
    }

    /// What other kids' lists hold and this kid's doesn't, though their phone has it.
    private func othersSection(_ family: FamilyListContext, _ comparison: FamilyListComparison) -> some View {
        let rows = comparison.onlyIn.map { id, kids in
            (id: id, kids: kids, name: groups.first { $0.id == id }?.name
                ?? items[id].map { AppCatalog.shared.name(of: $0, in: items) ?? $0.displayName } ?? "")
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return Section {
            ForEach(rows, id: \.id) { row in
                VStack(alignment: .leading, spacing: 2) {
                    if let group = groups.first(where: { $0.id == row.id }) {
                        GroupName(group: group)
                    } else if let item = items[row.id] {
                        ItemName(item: item)
                    }
                    Label("\(family.list.title) for \(family.names(row.kids))", systemImage: "person.2")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                .walkthroughArea("selected.others")
                .listRowBackground(Color.orange.opacity(0.12))
                .swipeActions(edge: .leading) {
                    Button("Add") { family.apply(row.id, true, [], true) }
                        .tint(.blue)
                }
                .swipeActions(edge: .trailing) {
                    Button("Remove for \(family.names(row.kids))", role: .destructive) {
                        family.apply(row.id, false, row.kids, false)
                    }
                }
            }
        } header: {
            Text("Not for \(family.kidName)").walkthroughScrollAnchor("selected.others")
        } footer: {
            Text("On other kids' lists and on \(family.kidName)'s phone. Swipe right to add it for \(family.kidName), left to take it off theirs.")
        }
    }

    /// A scanned item that lost its token goes by the app it was matched to, if any.
    @ViewBuilder
    private func staleRow(_ item: TrackedItem) -> some View {
        if item.nickname != nil {
            ItemName(item: item)
        } else if let match = item.match.flatMap({ items[$0] }) {
            ItemName(item: match)
        } else {
            Text("Unknown \(item.kind.title.lowercased())").foregroundStyle(.secondary)
        }
    }
}
