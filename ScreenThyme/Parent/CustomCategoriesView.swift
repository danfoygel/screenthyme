import BugFilerUI
import SwiftUI
import ThymeCore

/// The family's custom categories (PLAN.md §15.14), in ScreenThyme › Settings › Categories: each of Apple's categories,
/// and the family's own, with the use over the last week, month or year of every kid or one (`CategoryRange`, the
/// filters at the top) added up (`FamilyCategoryList`), opening to its apps and websites, most used first. The use is
/// worked out off the main thread (`CategoryTallies`) when a filter or the data changes. Tapping one moves it to another category for every kid (`FamilyCategoryMoves`), saved at
/// once and noted in each kid's change history; moved ones are marked. Categories can be renamed and added (the
/// family's own, removable). Hidden is listed like the rest (fixed: no rename or remove), with every app and website in
/// it (out of lists elsewhere, their time counted nowhere); moving one out shows it again. An app's menu also opens its
/// name and icon (`AppLookSheet`).
struct CustomCategoriesView: View {
    @Environment(AppModel.self) private var model
    @State private var expanded: Set<String> = []
    /// The app or website whose name and icon are being edited (`AppLookSheet`), from its menu.
    @State private var editingLook: TrackedItem?
    /// The category being renamed (its key), or "" while adding one.
    @State private var naming: String?
    @State private var nameText = ""
    /// The family's own category being removed: its key and name.
    @State private var removing: (key: String, name: String)?
    /// The range shown: the last week when the screen opens.
    @State private var range: CategoryRange = .week
    /// The kid shown; nil for every kid.
    @State private var kidFilter: UUID?
    /// The use last worked out, and for which filters and data.
    @State private var loaded: Loaded?

    private struct Loaded {
        var key: TallyKey
        var tallies: [UUID: FamilyCategoryList.KidTally]
        var keptSince: DayKey?
    }

    /// What the use is worked out for: a change to any of it works it out again.
    private struct TallyKey: Hashable {
        var range: CategoryRange
        var kid: UUID?
        var today: DayKey
        var revision: Int
    }

    var body: some View {
        let kid = kidFilter.flatMap { model.data.kids[$0] }
        let key = TallyKey(range: range, kid: kid?.id, today: DayKey(Date()), revision: model.data.revision)
        // Numbers worked out for other filters aren't shown: until this range and kid's are, the list waits. A newer
        // sync's are worked out while the last ones stay.
        let current = loaded.flatMap { $0.key.range == key.range && $0.key.kid == key.kid ? $0 : nil }
        let uses = model.data.categoryUses(kid: kid?.id, tallies: current?.tallies ?? [:])
        let rows = FamilyCategoryList.build(uses, family: model.data.categoryFamily)
        let targets = rows.filter(\.isSetUp).sorted {
            ($0.name ?? "").localizedCaseInsensitiveCompare($1.name ?? "") == .orderedAscending
        }
        let most = rows.map(\.seconds).max() ?? 1
        List {
            RebuildingNotice()
            if targets.isEmpty {
                Section { Text("No categories yet: they come from the kids' use.").foregroundStyle(.secondary) }
            } else {
                filters
                if current == nil {
                    Section {
                        ProgressView("Adding up the last \(range.dayCount) days\u{2026}")
                            .frame(maxWidth: .infinity)
                    }
                } else {
                    Section {
                        ForEach(rows) { row in
                            DisclosureGroup(isExpanded: isExpanded(row.id)) {
                                if row.isHidden {
                                    Text("For ads, trackers and sign-in pages: left out of lists on every phone, and their time counts nowhere, not in day totals, categories or limits. Move one here, or hide it from its details screen; tap one and choose Show in lists to put it back in Apple's category.")
                                        .font(.footnote).foregroundStyle(.secondary)
                                } else if row.members.isEmpty {
                                    let span = current?.keptSince.map { "since \(Self.date($0))" }
                                        ?? "in the last \(range.dayCount) days"
                                    Text("Nothing used \(span).").foregroundStyle(.secondary)
                                }
                                ForEach(row.members) { member in
                                    memberRow(member, in: row, targets: targets)
                                }
                                if row.isSetUp, !row.isHidden, let key = row.key {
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
                                        if row.isHidden {
                                            Text("Not counted").foregroundStyle(.secondary)
                                        } else {
                                            Text(Format.minutes(Int((row.seconds / 60).rounded()))).monospacedDigit()
                                        }
                                    } label: {
                                        if row.isSetUp, let key = row.key {
                                            Label(row.name ?? key, systemImage: row.isHidden ? "eye.slash" : "square.grid.2x2.fill")
                                            if row.isHidden {
                                                Text("Can't be renamed or removed").font(.caption)
                                            } else if row.isOwn {
                                                Text("Your category").font(.caption)
                                            } else if key != row.name {
                                                Text("Apple's \(key)").font(.caption)
                                            }
                                        } else {
                                            Text(row.name ?? "No category").foregroundStyle(.secondary)
                                        }
                                    }
                                    if !row.isHidden {
                                        ProgressView(value: min(row.seconds / max(most, 1), 1))
                                    }
                                }
                                .walkthroughArea(row.id == rows.first?.id ? "categories.first" : nil)
                            }
                        }
                    } header: {
                        Text(header(kid: kid, keptSince: current?.keptSince))
                    } footer: {
                        Text("For the whole family: each kid's phone sorts apps and websites the same way. Tap one to move it to another category, for every kid; Downtime, limits, Always Allowed and Blocked then treat it as that category's, and the move is in each kid's change history. \(Image(systemName: "arrow.uturn.right")) marks one moved. A browser's time on a website is the website's.")
                    }
                }
            }
        }
        .disabled(model.editsBlocked)
        .navigationTitle("Categories")
        .walkthrough(Walkthroughs.categories, help: .categories)
        .bugButton()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    nameText = ""
                    naming = ""
                } label: {
                    Label("Add category", systemImage: "plus")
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
        .sheet(item: $editingLook) { item in
            AppLookSheet(item: item, items: model.data.items(for: item.kidID))
        }
        .task {
            // What a kid's Categories screen set up for that kid when it opened, for every kid.
            for kid in model.data.sortedKids { await model.setUpCustomCategories(for: kid) }
        }
        .task(id: key) {
            let inputs = model.data.categoryTallyInputs(kid: key.kid, range: key.range, today: key.today)
            guard let tallies = await CategoryTallies.load(inputs) else { return }
            loaded = Loaded(key: key, tallies: tallies, keptSince: inputs.keptSince)
        }
        .refreshable { await model.refresh() }
    }

    /// The range and kid to show.
    private var filters: some View {
        Section { WalkthroughRows("categories.filters") {
            Picker("Range", selection: $range) {
                ForEach(CategoryRange.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden().walkthroughScrollAnchor("categories.filters")
            if model.data.sortedKids.count > 1 {
                Picker("Kid", selection: $kidFilter) {
                    Text("All kids").tag(UUID?.none)
                    ForEach(model.data.sortedKids) { Text($0.displayName).tag(UUID?.some($0.id)) }
                }
            }
        } }
    }

    /// "Last 30 days, every kid", or from the first day this phone has use for when that's later than the range's.
    private func header(kid: Kid?, keptSince: DayKey?) -> String {
        let period = keptSince.map { "Since \(Self.date($0)) (all this phone has)" } ?? "Last \(range.dayCount) days"
        return period + ", " + (kid?.displayName ?? "every kid")
    }

    private static func date(_ day: DayKey) -> String {
        day.start().formatted(date: .abbreviated, time: .omitted)
    }

    private func memberRow(_ member: FamilyCategoryList.Member, in row: FamilyCategoryList.Row,
                           targets: [FamilyCategoryList.Row]) -> some View {
        let apple = member.appleCategory
        return Menu {
            if row.isHidden {
                // Back to Apple's category, even for one Apple named none (no "(Apple's)" choice below).
                Button("Show in lists", systemImage: "eye") { Task { await model.setHidden(false, member.item) } }
            }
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
            Button("Name and icon\u{2026}", systemImage: "pencil") { editingLook = member.item }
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
