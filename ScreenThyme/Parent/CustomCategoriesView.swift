import BugFilerUI
import SwiftUI
import ThymeCore

/// The family's custom categories (PLAN.md §15.14), in ScreenThyme › Settings › Categories: each of Apple's categories,
/// and the family's own, with every kid's last 7 days' use added up (`FamilyCategoryList`), opening to its apps and
/// websites, most used first. Tapping one moves it to another category for every kid (`FamilyCategoryMoves`), saved at
/// once and noted in each kid's change history; moved ones are marked. Categories can be renamed and added (the
/// family's own, removable), and apps hidden from lists come last, to show again.
struct CustomCategoriesView: View {
    @Environment(AppModel.self) private var model
    @State private var expanded: Set<String> = []
    /// The category being renamed (its key), or "" while adding one.
    @State private var naming: String?
    @State private var nameText = ""
    /// The family's own category being removed: its key and name.
    @State private var removing: (key: String, name: String)?

    var body: some View {
        let uses = model.data.categoryUses()
        let rows = FamilyCategoryList.build(uses, family: model.data.categoryFamily, hidden: model.data.appNames)
        let targets = rows.filter(\.isSetUp).sorted {
            ($0.name ?? "").localizedCaseInsensitiveCompare($1.name ?? "") == .orderedAscending
        }
        let most = rows.map(\.seconds).max() ?? 1
        List {
            RebuildingNotice()
            if targets.isEmpty {
                Section { Text("No categories yet: they come from the kids' use.").foregroundStyle(.secondary) }
            } else {
                Section {
                    ForEach(rows) { row in
                        DisclosureGroup(isExpanded: isExpanded(row.id)) {
                            if row.members.isEmpty {
                                Text(row.seconds > 0
                                     ? "Its use in the last 7 days was in apps hidden from lists."
                                     : "Nothing used in the last 7 days.").foregroundStyle(.secondary)
                            }
                            ForEach(row.members) { member in
                                memberRow(member, in: row, targets: targets)
                            }
                            if row.isSetUp, let key = row.key {
                                Button("Rename\u{2026}", systemImage: "pencil") {
                                    nameText = row.name ?? key
                                    naming = key
                                }
                                if row.isOwn {
                                    Button("Remove category\u{2026}", systemImage: "trash", role: .destructive) {
                                        removing = (key, row.name ?? key)
                                    }
                                }
                            }
                        } label: {
                            VStack(spacing: 6) {
                                LabeledContent {
                                    Text(Format.minutes(Int((row.seconds / 60).rounded()))).monospacedDigit()
                                } label: {
                                    if row.isSetUp, let key = row.key {
                                        Label(row.name ?? key, systemImage: "square.grid.2x2.fill")
                                        if row.isOwn {
                                            Text("Your category").font(.caption)
                                        } else if key != row.name {
                                            Text("Apple's \(key)").font(.caption)
                                        }
                                    } else {
                                        Text(row.name ?? "No category").foregroundStyle(.secondary)
                                    }
                                }
                                ProgressView(value: min(row.seconds / max(most, 1), 1))
                            }
                        }
                    }
                } header: {
                    Text("Last 7 days, every kid")
                } footer: {
                    Text("For the whole family: each kid's phone sorts apps and websites the same way. Tap one to move it to another category; Downtime, limits, Always Allowed and Blocked then treat it as that category's, and the move is in each kid's change history. \(Image(systemName: "arrow.uturn.right")) marks one moved. A browser's time on a website is the website's.")
                }
                hiddenSection(uses: uses)
            }
        }
        .disabled(model.editsBlocked)
        .navigationTitle("Categories")
        .bugButton(help: .categories)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add category", systemImage: "plus") {
                    nameText = ""
                    naming = ""
                }
                .disabled(model.editsBlocked)
            }
        }
        .alert(naming == "" ? "New category" : "Rename category", isPresented: isNaming) {
            TextField("Name", text: $nameText)
            Button("Cancel", role: .cancel) {}
            Button(naming == "" ? "Add" : "Rename") {
                let (key, name) = (naming ?? "", nameText)
                Task {
                    if key.isEmpty { await model.addCategory(name) } else {
                        await model.renameCategory(key, to: name)
                    }
                }
            }
            .disabled(naming == "" && nameText.trimmingCharacters(in: .whitespaces).isEmpty)
        } message: {
            Text(naming == "" ? "A category of your own, for every kid. Move apps and websites into it, then use it in Downtime, limits and lists like Apple's."
                 : naming.map { CustomCategories.appleCategories.contains($0) ? "For every kid. Leave it empty for Apple's name, \u{201C}\($0)\u{201D}." : "For every kid." } ?? "")
        }
        .confirmationDialog("Remove \u{201C}\(removing?.name ?? "")\u{201D}?", isPresented: isRemoving, titleVisibility: .visible) {
            Button("Remove category", role: .destructive) {
                if let key = removing?.key { Task { await model.removeCategory(key) } }
            }
        } message: {
            Text("For every kid. Its apps and websites go back to Apple's categories, and Downtime, limits, Always Allowed and Blocked stop naming it.")
        }
        .task {
            // What a kid's Categories screen set up for that kid when it opened, for every kid.
            for kid in model.data.sortedKids { await model.setUpCustomCategories(for: kid) }
        }
        .refreshable { await model.refresh() }
    }

    private func memberRow(_ member: FamilyCategoryList.Member, in row: FamilyCategoryList.Row,
                           targets: [FamilyCategoryList.Row]) -> some View {
        let apple = member.appleCategory
        return Menu {
            Section("Move to") {
                ForEach(targets.filter { $0.key != row.key }) { target in
                    if let key = target.key {
                        let name = target.name ?? key
                        Button(key == apple ? "\(name) (Apple's)" : name) {
                            Task { await model.move(member.item, to: key) }
                        }
                    }
                }
            }
        } label: {
            LabeledContent {
                Text(member.seconds > 0 ? RawUsageView.duration(member.seconds) : "").monospacedDigit()
            } label: {
                ItemName(item: member.item)
                if member.isMoved {
                    Label("Moved from \(apple.map(model.data.categoryFamily.name) ?? "no category")", systemImage: "arrow.uturn.right")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
        .tint(.primary)
    }

    /// Every kid's apps and websites hidden from lists (`AppNames.hidden`), to show again.
    @ViewBuilder
    private func hiddenSection(uses: [FamilyCategoryList.KidUse]) -> some View {
        let hidden = FamilyCategoryList.hidden(uses, names: model.data.appNames)
        if !hidden.isEmpty {
            Section {
                ForEach(hidden) { item in
                    Menu {
                        Button("Show in lists", systemImage: "eye") { Task { await model.setHidden(false, item) } }
                    } label: {
                        ItemName(item: item)
                    }
                    .tint(.primary)
                }
            } header: {
                Text("Hidden")
            } footer: {
                Text("Left out of lists on every phone; their time still counts toward totals, categories and limits. Hide one from its details screen.")
            }
        }
    }

    private var isNaming: Binding<Bool> {
        Binding { naming != nil } set: { if !$0 { naming = nil } }
    }

    private var isRemoving: Binding<Bool> {
        Binding { removing != nil } set: { if !$0 { removing = nil } }
    }

    private func isExpanded(_ id: String) -> Binding<Bool> {
        Binding {
            expanded.contains(id)
        } set: { open in
            if open { expanded.insert(id) } else { expanded.remove(id) }
        }
    }
}
