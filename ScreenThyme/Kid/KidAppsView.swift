import BugFilerUI
import SwiftUI
import ThymeCore

/// The apps and websites this phone used in the last 30 days, most used today first; each opens its details.
struct KidAppsView: View {
    private struct Row: Identifiable {
        var item: TrackedItem
        /// The scan's item for the same app, whose token Apple draws with the app's real name and icon.
        var shown: TrackedItem
        var today: Double
        var month: Double
        var id: UUID { item.id }
    }

    @State private var rows: [Row]?
    /// This phone's samples by day, for the heat map; nil until loaded.
    @State private var byDay: [DayKey: [UsageSample]]?
    @State private var countsInHeatmap: (UsageSample) -> Bool = { _ in true }
    /// Counts the loads, so the heat map is built again after each.
    @State private var loads = 0

    var body: some View {
        List {
            if let byDay, !byDay.isEmpty {
                Section {
                    UsageHeatmapView(refresh: loads) { range in
                        let today = DayKey(Date())
                        return UsageHeatmap.build(today: today, now: Date(), days: range.days(today: today, first: byDay.keys.min()),
                                                  samples: { byDay[$0] ?? [] }, counts: countsInHeatmap)
                    }
                    .walkthroughTarget("kidApps.when")
                } header: {
                    Text("When")
                } footer: {
                    Text("All apps. " + UsageHeatmapView.footer)
                }
            }
            ForEach([ItemKind.app, .domain], id: \.self) { kind in
                let group = (rows ?? []).filter { $0.item.kind == kind }
                if !group.isEmpty {
                    Section {
                        ForEach(group) { row in
                            NavigationLink { AppDetailsView(item: row.item) } label: {
                                LabeledContent {
                                    Text(row.today > 0 ? AppDetailsView.time(row.today) : "").monospacedDigit()
                                } label: {
                                    ItemName(item: row.shown)
                                    Text("\(AppDetailsView.time(row.month)) in 30 days")
                                }
                            }
                            .walkthroughArea(kind == .app && row.id == group.first?.id ? "kidApps.first" : nil)
                        }
                    } header: {
                        Text(kind.pluralTitle).walkthroughScrollAnchor(kind == .app ? "kidApps.first" : nil)
                    }
                }
            }
        }
        .overlay {
            if rows?.isEmpty == true {
                ContentUnavailableView("No apps used yet", systemImage: "square.grid.2x2",
                                       description: Text("Apps show up here once this phone has shared some use."))
            }
        }
        .navigationTitle("Apps")
        .walkthrough(Walkthroughs.kidApps(hasApps: rows?.contains { $0.item.kind == .app } == true, hasUse: byDay?.isEmpty == false), help: .kidApps)
        .bugButton()
        .task {
            load()
            // Apps and websites new since launch; the rows redraw as their names and icons arrive.
            await AppCatalog.shared.lookUp(AppGroup.loadItems())
        }
        .refreshable { load() }
    }

    private func load() {
        let items = AppGroup.loadNamedItems()
        let today = DayKey(Date())
        let since = today.adding(days: -(AppDetails.usageDays - 1))
        var todaySeconds: [UUID: Double] = [:]
        var monthSeconds: [UUID: Double] = [:]
        let samples = ItemAliases.apply(ItemAliases.build(items), to: AppGroup.samples.samples())
        let byDay = Dictionary(grouping: samples, by: \.day)
        let websites = Set(items.filter { $0.kind == .domain }.map(\.id))
        let browsers = Set(items.filter { $0.kind == .app && BuiltInApps.showsWebsites($0.identifier) }.map(\.id))
        let overlays = Set(items.filter(\.isOverlay).map(\.id))
        countsInHeatmap = { !websites.contains($0.itemID) && !overlays.contains($0.itemID) }
        self.byDay = byDay
        loads += 1
        // A browser's time on a website is the site's; iOS's sheets over an app are in its time already.
        for sample in BrowserSites.attributed(samples, websites: websites, browsers: browsers)
        where sample.day >= since && !overlays.contains(sample.itemID) {
            monthSeconds[sample.itemID, default: 0] += sample.seconds
            if sample.day == today { todaySeconds[sample.itemID, default: 0] += sample.seconds }
        }
        let scanned = Dictionary(items.filter { $0.isScanned && $0.tokenData != nil }.compactMap { item in item.match.map { ($0, item) } },
                                 uniquingKeysWith: { a, b in a.id.uuidString < b.id.uuidString ? a : b })
        // Apps parents hid (the Hidden category, `FamilyCategoryMoves.isHidden`) aren't listed.
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let hidden = AppGroup.categoryMoves(items: byID)
        rows = items.filter { !$0.isScanned && $0.kind != .category && (monthSeconds[$0.id] ?? 0) >= 30
            && !hidden.isHidden($0, in: byID) }
            .map { Row(item: $0, shown: scanned[$0.id] ?? $0, today: todaySeconds[$0.id] ?? 0, month: monthSeconds[$0.id] ?? 0) }
            .sorted { ($0.today, $0.month) > ($1.today, $1.month) }
    }
}
