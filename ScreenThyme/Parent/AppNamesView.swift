import BugFilerUI
import SwiftUI
import ThymeCore

/// ScreenThyme › Settings › App names and icons: every kid's apps and websites, searchable, those with a parent's
/// name or icon first (`AppNameList`). Tapping one opens the same Name, icon and category sheet as the pencil on its details
/// screen (`AppLookSheet`): a name or icon is the family's, for every kid and on every phone.
struct AppNamesView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var editing: AppNameList.Row?

    var body: some View {
        let all = AppNameList.build(model.data.sortedKids.map { model.data.items(for: $0.id) },
                                    names: model.data.appNames, moves: model.data.categoryMoves,
                                    appleName: { AppCatalog.shared.appleName(of: $0, in: [:]) })
        let rows = AppNameList.matching(all, query: query)
        let changed = rows.filter { $0.isRenamed || AppCatalog.shared.customIcon(for: $0.item) != nil }
        let rest = rows.filter { !$0.isRenamed && AppCatalog.shared.customIcon(for: $0.item) == nil }
        List {
            RebuildingNotice()
            if all.isEmpty {
                Section { Text("No apps yet: they come from the kids' phones.").foregroundStyle(.secondary) }
            } else if rows.isEmpty {
                Section { Text("Nothing matches \u{201C}\(query)\u{201D}.").foregroundStyle(.secondary) }
            }
            if !changed.isEmpty {
                Section {
                    ForEach(changed) { row($0, isFirst: $0.id == changed.first?.id) }
                } header: {
                    Text("Your names and icons")
                }
            }
            if !rest.isEmpty {
                Section {
                    ForEach(rest) { row($0, isFirst: changed.isEmpty && $0.id == rest.first?.id) }
                } header: {
                    Text(changed.isEmpty ? "Apps and websites" : "Apple's names")
                } footer: {
                    Text("Every kid's apps and websites. Tap one to give it a shorter name or a picture of your own, shown on every phone and for every kid, the block page included. You can move it to another category there too.")
                }
            }
        }
        .searchable(text: $query, prompt: "Apps and websites")
        .navigationTitle("App names and icons")
        .walkthrough(Walkthroughs.appNames, help: .appNames)
        .bugButton()
        .sheet(item: $editing) { row in
            AppLookSheet(item: row.item, items: model.data.items(for: row.item.kidID))
        }
        .refreshable { await model.refresh() }
    }

    private func row(_ row: AppNameList.Row, isFirst: Bool) -> some View {
        Button { editing = row } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    // A kid's token label can draw nothing on a parent's phone: the name as text.
                    ItemName(item: row.item, name: row.shownName)
                    if row.isRenamed {
                        Text("Apple's \u{201C}\(row.appleName)\u{201D}").font(.caption).foregroundStyle(.secondary)
                    }
                    if row.isHidden {
                        Label("Hidden", systemImage: "eye.slash").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Image(systemName: "pencil").foregroundStyle(.tint).accessibilityHidden(true)
            }
            .walkthroughArea(isFirst ? "appNames.first" : nil)
        }
        .tint(.primary)
        .accessibilityHint("Edit name and icon")
    }
}
