import BugFilerUI
import Charts
import PhotosUI
import SwiftUI
import ThymeCore

/// One app or website, on parents' phones and the kid's (`AppDetails`): whether it's blocked now, its use over the
/// last month, the groups and lists it's in, the Downtime and limits that cover it, and the kid's requests for it.
struct AppDetailsView: View {
    @Environment(AppModel.self) private var model
    let item: TrackedItem
    /// The kid's phone reads its App Group once per visit (its samples file holds every day).
    @State private var kidData: AppDetailsData?
    /// Counts the kid's phone's loads, so the heat map is built again after each.
    @State private var kidLoads = 0
    /// Parents' phones: the sheet for the app's name and icon, from the pencil beside its name.
    @State private var editingName = false

    var body: some View {
        let data = model.isParent ? AppDetailsData.parent(model.data, kid: item.kidID) : kidData ?? .empty
        let details = AppDetails(item: item, items: data.items, policy: data.policy, exempt: Enforcer.exemptItems(data.items))
        let today = DayKey(Date())
        let usage = details.usage(today: today, samples: data.samples)
        let shown = details.tokenItem ?? item
        List {
            Section { WalkthroughRows("app.summary") {
                HStack {
                    // A kid's token label can draw nothing on a parent's phone: there, the name as text.
                    ItemName(item: shown, name: model.isParent ? AppCatalog.shared.name(of: shown, in: data.items) ?? item.displayName : nil)
                        .font(.title3.weight(.semibold))
                    if model.isParent {
                        Spacer()
                        Button { editingName = true } label: {
                            Image(systemName: "pencil").accessibilityLabel("Edit name and icon")
                        }
                        .buttonStyle(.borderless)
                    }
                }
                StatusRow(status: data.hasPolicy ? data.plan.map { details.status(in: $0, policy: data.policy) } : nil,
                          hasPolicy: data.hasPolicy).walkthroughScrollAnchor("app.summary")
                AppCategoryRow(item: item, details: details, data: data)
            } } footer: {
                if details.usageItem == nil {
                    Text("Not matched to Apple's data yet, so its use isn't known.")
                } else if details.tokenItem == nil {
                    Text("Not matched to the app scan yet, so ScreenThyme can block it only through its category or Downtime for the whole phone.")
                }
            }
            usageSection(usage, details: details, data: data, name: AppCatalog.shared.name(of: shown, in: data.items))
            if model.isParent {
                AppLocationsSection(kid: item.kidID, ids: details.ids)
            }
            if usage.last30Days > 0 {
                Section {
                    UsageHeatmapView(refresh: model.isParent ? model.data.revision : kidLoads) { range in
                        UsageHeatmap.build(today: today, now: Date(), days: range.days(today: today, first: data.firstSampleDay()),
                                           samples: data.samples, counts: { details.ids.contains($0.itemID) })
                    }
                    .walkthroughTarget("app.when")
                } header: {
                    Text("When")
                } footer: {
                    Text(UsageHeatmapView.footer)
                }
            }
            groupsSection(details, data: data)
            downtimeSection(details, data: data)
            limitsSection(details, data: data)
            requestsSection(details, data: data)
            alertsSection(details, data: data)
            aboutSection(details, data: data)
            if model.isParent, shown.kind != .category {
                let hidden = model.data.categoryMoves.isHidden(shown, in: data.items)
                Section {
                    Button {
                        Task { await model.setHidden(!hidden, shown) }
                    } label: {
                        Label(hidden ? "Show in lists" : "Hide from lists", systemImage: hidden ? "eye" : "eye.slash")
                    }
                    .walkthroughTarget("app.hide")
                } footer: {
                    Text(hidden ? "In the Hidden category for every kid: left out of lists on every phone, and its time counts nowhere, not in day totals, categories or limits. Rules on its Apple category no longer cover it. Shown again, it goes back to Apple's category."
                         : "For ads, trackers and sign-in pages: hiding moves it to the Hidden category for every kid. It leaves the lists on every phone, its time stops counting anywhere, and like any move, Downtime, limits and lists that name its Apple category no longer cover it.")
                }
            }
            if model.isParent, let kid = model.data.kids[item.kidID] {
                Section {
                    NavigationLink { PolicyView(kid: kid) } label: { Label("Edit Screen Time", systemImage: "hourglass") }
                        .walkthroughTarget("app.edit")
                }
            }
        }
        .navigationTitle(AppCatalog.shared.name(of: shown, in: data.items) ?? item.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .walkthrough(Walkthroughs.appDetails(
            forParent: model.isParent, isUsed: usage.last30Days > 0, hasPlaces: model.isParent && (model.tracksLocation(item.kidID) || model.locationDay(kid: item.kidID, day: DayKey(Date())) != nil),
            canHide: model.isParent && shown.kind != .category), help: .appDetails(forParent: model.isParent))
        .bugButton()
        .sheet(isPresented: $editingName) {
            AppLookSheet(item: shown, items: data.items)
        }
        .task { if model.isKid { loadKid() } }
        .task(id: shown.id) { if model.isParent { await model.summarize(details.usageItem ?? shown) } }
        .refreshable {
            if model.isKid { loadKid() } else { await model.refresh() }
        }
    }

    private func loadKid() {
        kidData = .kid()
        kidLoads += 1
    }

    // MARK: - Use

    @ViewBuilder
    private func usageSection(_ usage: AppDetails.Usage, details: AppDetails, data: AppDetailsData, name: String?) -> some View {
        Section { WalkthroughRows("app.use") {
            LabeledContent("Today", value: Self.time(usage.today))
            LabeledContent("Yesterday", value: Self.time(usage.yesterday))
            LabeledContent("Last 7 days", value: Self.time(usage.last7Days))
            LabeledContent("Last 30 days", value: Self.time(usage.last30Days))
            LabeledContent("Daily average", value: usage.dailyAverage.map(Self.time) ?? "—")
            if let last = usage.lastUsed {
                LabeledContent("Last used", value: Calendar.current.isDateInToday(last) ? Format.time(last)
                               : last.formatted(date: .abbreviated, time: .shortened))
            }
            if usage.last30Days > 0 {
                Chart(usage.days, id: \.day) { day in
                    BarMark(x: .value("Day", day.day.start(), unit: .day), y: .value("Minutes", day.seconds / 60))
                        .foregroundStyle(day.day == usage.days.last?.day ? Color.accentColor : Color.accentColor.opacity(0.55))
                    if let average = usage.dailyAverage {
                        RuleMark(y: .value("Average", average / 60))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            .foregroundStyle(.secondary)
                    }
                }
                .chartYAxisLabel("min")
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.month(.abbreviated).day())
                    }
                }
                .frame(height: 140)
                .padding(.vertical, 4)
            }
            NavigationLink {
                // Opens on the last day it was used: today's raw list is empty when it wasn't used today.
                RawUsageView(items: data.items, samples: { data.samples($0).filter { details.ids.contains($0.itemID) } },
                             day: usage.lastUsed.map { DayKey($0) } ?? DayKey(Date()), only: name ?? item.displayName)
            } label: {
                Label("Raw usage", systemImage: "list.bullet.rectangle")
            }
        } } header: {
            Text("Use").walkthroughScrollAnchor("app.use")
        } footer: {
            Text(usage.reportedDays == 0 ? "Apple's count. No earlier days reported yet."
                 : "Apple's count. The average is over the \(usage.reportedDays) days before today the phone reported use, out of the last 30.")
        }
    }

    // MARK: - Policy

    @ViewBuilder
    private func groupsSection(_ details: AppDetails, data: AppDetailsData) -> some View {
        Section { WalkthroughRows("app.lists") {
            ForEach(details.groups) { group in
                LabeledContent {
                    Text(Self.describe(details.via(group), details: details, data: data) ?? "")
                } label: {
                    GroupName(group: group)
                }
            }
            if !details.alwaysAllowed.isEmpty {
                listRow("Always Allowed", systemImage: "checkmark.circle", via: details.alwaysAllowed, details, data)
            } else if details.isExempt {
                Label("Always allowed: ScreenThyme and Phone never block it", systemImage: "checkmark.circle")
            }
            if !details.uncounted.isEmpty {
                listRow("Uncounted", systemImage: "minus.circle", via: details.uncounted, details, data)
            }
            if !details.blocked.isEmpty {
                listRow("Blocked", systemImage: "nosign", via: details.blocked, details, data)
            }
            if details.groups.isEmpty && details.alwaysAllowed.isEmpty && details.blocked.isEmpty && !details.isExempt {
                Text("Not in any list.").foregroundStyle(.secondary)
            }
        } } header: {
            Text("Lists").walkthroughScrollAnchor("app.lists")
        } footer: {
            let notes = (details.uncounted.isEmpty ? [] : ["Uncounted: its time shows here but is left out of the day's total."])
                + (details.blocked.isEmpty ? [] : ["Blocked apps never open."])
            if !notes.isEmpty { Text(notes.joined(separator: " ")) }
        }
    }

    private func listRow(_ title: String, systemImage: String, via: [AppDetails.Via], _ details: AppDetails,
                         _ data: AppDetailsData) -> some View {
        LabeledContent {
            Text(Self.describe(via, details: details, data: data) ?? "")
        } label: {
            Label(title, systemImage: systemImage)
        }
    }

    @ViewBuilder
    private func downtimeSection(_ details: AppDetails, data: AppDetailsData) -> some View {
        Section { WalkthroughRows("app.downtime") {
            ForEach(details.downtime, id: \.window.id) { entry in
                LabeledContent {
                    Text(entry.window.schedule())
                } label: {
                    Text(entry.window.name)
                    Text(entry.via == [.everything] ? "Whole phone" : Self.describe(entry.via, details: details, data: data) ?? "This app")
                }
            }
            if details.downtime.isEmpty {
                Text(details.isAlwaysAllowed ? "Always allowed, so Downtime doesn't block it." : "No Downtime covers it.")
                    .foregroundStyle(.secondary)
            }
        } } header: {
            Text("Downtime").walkthroughScrollAnchor("app.downtime")
        } footer: {
            if details.isAlwaysAllowed && !details.downtime.isEmpty {
                Text("Always allowed, so these don't block it.")
            }
        }
    }

    /// "+ 1 h 0 min for this app": what parents gave today on `limit` for this app (or its category) alone.
    static func givenToApp(_ limit: AppLimit, details: AppDetails, grants: [TimeGrant]) -> String? {
        let given = grants.filter { grant in
            grant.approved && grant.reason == .limit(limit.id) && Calendar.current.isDateInToday(grant.at)
                && grant.itemID.map { details.ids.contains($0) || details.categoryIDs.contains($0) } == true
        }
        guard !given.isEmpty else { return nil }
        if given.contains(where: { $0.minutes == nil }) { return "No limit for this app today" }
        return "+ \(Format.minutes(given.reduce(0) { $0 + ($1.minutes ?? 0) })) for this app"
    }

    @ViewBuilder
    private func limitsSection(_ details: AppDetails, data: AppDetailsData) -> some View {
        let weekday = Calendar.current.component(.weekday, from: Date())
        Section { WalkthroughRows("app.limits") {
            ForEach(details.limits, id: \.limit.id) { entry in
                let limit = entry.limit
                // What the limit gives today, before extra time: lowered by its goal, if it has one.
                let today = limit.adapted(limit.minutes(on: weekday),
                                          reduction: data.goalDays.reduction(for: limit, on: DayKey(Date())))
                LimitGoalLink(limit: limit, days: data.goalDays) {
                    LabeledContent {
                        if !limit.enabled {
                            Text("Off")
                        } else if let used = data.plan?.used[limit.id] {
                            let budget = data.plan?.budgets[limit.id]
                            let extra = budget.map { $0 - today }
                            VStack(alignment: .trailing) {
                                Text(budget.map { "\(Format.minutes(used)) of \(Format.minutes($0))" } ?? "\(Format.minutes(used)), no limit today")
                                    .foregroundStyle(budget.map { used >= $0 } == true ? Color.orange : Color.secondary)
                                if budget == nil || extra.map({ $0 > 0 }) == true {
                                    // Time given once the limit had run out counts from the use then, past the limit.
                                    let given = EnforcementPlanner.extraMinutes(
                                        for: limit.id, grants: data.grants.filter { Calendar.current.isDateInToday($0.at) })
                                    Text(extra.map { extra in
                                        given.map { $0 > 0 && $0 < extra } == true
                                            ? "\(Format.minutes(given ?? 0)) extra, from when it was given"
                                            : "\(Format.minutes(today)) + \(Format.minutes(extra)) extra"
                                    } ?? "A parent gave the rest of today")
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                                if let given = Self.givenToApp(limit, details: details, grants: data.grants) {
                                    Text(given).font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        } else {
                            Text("\(Format.minutes(today)) a day")
                        }
                    } label: {
                        Text(limit.name)
                        Text(entry.via == [.everything] ? "All apps and websites" : Self.describe(entry.via, details: details, data: data) ?? "This app")
                        LimitGoalSummary(limit: limit, days: data.goalDays)
                    }
                }
            }
            if details.limits.isEmpty {
                Text(details.isAlwaysAllowed ? "Always allowed, so limits don't count it." : "No limit counts it.")
                    .foregroundStyle(.secondary)
            }
        } } header: {
            Text("Limits").walkthroughScrollAnchor("app.limits")
        } footer: {
            if !details.limits.isEmpty {
                Text(details.isAlwaysAllowed ? "Always allowed, so these don't count it or block it."
                     : "Used today across everything each limit counts, out of the limit plus any extra time a parent gave today. Time a parent gave for one app lets only that app through. Always Allowed apps, ScreenThyme and Phone don't count.")
            }
        }
    }

    // MARK: - Requests and alerts

    @ViewBuilder
    private func requestsSection(_ details: AppDetails, data: AppDetailsData) -> some View {
        let since = Calendar.current.date(byAdding: .day, value: -AppDetails.usageDays, to: Date())!
        let requests = details.requests(data.requests, grants: data.grants, extraMinutes: data.extraMinutes, since: since)
        Section { WalkthroughRows("app.requests") {
            ForEach(requests.prefix(20)) { RequestHistoryRow(request: $0, details: details, data: data) }
            if requests.isEmpty {
                Text("No requests in the last 30 days.").foregroundStyle(.secondary)
            }
        } } header: {
            Text("More time").walkthroughScrollAnchor("app.requests")
        } footer: {
            Text("Asking a parent (or self-approving, when no parent answers), and One more minute on the block page, for this app or its category, for more time on a limit that counts it, or for the whole phone.")
        }
    }

    @ViewBuilder
    private func alertsSection(_ details: AppDetails, data: AppDetailsData) -> some View {
        let rules = details.alertRules(data.rules)
        let since = Calendar.current.date(byAdding: .day, value: -AppDetails.usageDays, to: Date())!
        let alerts = data.alerts.filter { $0.ruleID != nil && $0.at >= since && $0.itemID.map(details.ids.contains) == true }
            .sorted { $0.at > $1.at }
        if !rules.isEmpty || !alerts.isEmpty {
            Section("Alerts") {
                ForEach(rules) { rule in
                    if case let .dailyThreshold(_, minutes) = rule.condition {
                        LabeledContent("Alert over \(Format.minutes(minutes)) a day", value: rule.enabled ? "On" : "Off")
                    }
                }
                ForEach(alerts.prefix(5)) { alert in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(alert.title)
                        Text(alert.at.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: - About

    @ViewBuilder
    private func aboutSection(_ details: AppDetails, data: AppDetailsData) -> some View {
        let summary = AppSummary.id(for: details.usageItem ?? details.tokenItem ?? item, items: data.items)
            .flatMap { model.data.appSummaries[$0] }
        // Apps the App Store lists; not websites, Apple's apps it lacks, or the family's own.
        let listing = details.usageItem.flatMap { $0.kind == .app ? AppCatalog.shared.listing(forBundle: $0.identifier) : nil }
        Section { WalkthroughRows("app.about") {
            if let text = summary?.text {
                Text(text)
            }
            LabeledContent("Kind", value: item.kind.title)
            if let usageItem = details.usageItem {
                LabeledContent(usageItem.kind == .domain ? "Website" : "Bundle ID") {
                    Text(usageItem.identifier).textSelection(.enabled)
                }
            }
            if let listing {
                ForEach(listing.rows, id: \.label) { row in
                    if row.details.isEmpty {
                        LabeledContent(row.label, value: row.value)
                    } else {
                        VStack(alignment: .leading, spacing: 4) {
                            LabeledContent(row.label, value: row.value)
                            ForEach(row.details, id: \.self) { line in
                                Text(line).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            let firstSeen = details.ids.compactMap { data.items[$0]?.firstSeen }.min() ?? item.firstSeen
            LabeledContent("First seen", value: firstSeen.formatted(date: .abbreviated, time: .omitted))
            LabeledContent("Matched to app scan", value: details.tokenItem != nil && details.usageItem != nil ? "Yes" : "No")
            if let url = listing?.url {
                Link(destination: url) {
                    Label("Open in App Store", systemImage: "arrow.up.forward.app")
                }
            } else if let url = (details.usageItem ?? item).webURL {
                Link(destination: url) {
                    Label("Open in Safari", systemImage: "safari")
                }
            }
        } } header: {
            Text("About").walkthroughScrollAnchor("app.about")
        } footer: {
            let summarized = summary?.text != nil
            if summarized || listing != nil {
                VStack(alignment: .leading, spacing: 4) {
                    if let summary, summarized {
                        Text(summary.origin == .appStore ? "Summary written by Apple Intelligence from the App Store's description."
                             : "Summary written by Apple Intelligence from the website's home page.")
                    }
                    if listing != nil {
                        Text("Age rating, its content, price and developer are the App Store's. It doesn't say whether an app shows ads or sells in-app purchases: its page in the App Store does.")
                    }
                }
            }
        }
    }

    // MARK: - Text

    static func time(_ seconds: Double) -> String {
        Format.minutes(Int((seconds / 60).rounded()))
    }

    /// "Through Games", "Through Fun and Games", each name once; nil when it names the app itself only.
    static func describe(_ via: [AppDetails.Via], details: AppDetails, data: AppDetailsData) -> String? {
        let names = via.compactMap { via -> String? in
            switch via {
            case .item: nil
            case let .group(id): data.policy.groups.first { $0.id == id }?.name
            case let .category(id): data.items[id].map { categoryName($0, in: data.items, policy: data.policy) }
            case .everything: "everything"
            }
        }
        return AppDetails.through(names, itself: via.contains(.item))
    }
}

/// The app or website's category, "None" without one. On parents' phones a menu that moves the app or website (Apple's
/// item, not a scanned copy) to another category for every kid, as Settings › Categories does (`AppModel.move`). A row
/// of the details screen and of the name sheet (`AppLookSheet`).
struct AppCategoryRow: View {
    @Environment(AppModel.self) private var model
    let item: TrackedItem
    let details: AppDetails
    let data: AppDetailsData

    /// Whether the row is a menu that moves it: a parent's phone, an Apple item (not a scanned copy) that can move.
    static func isMovable(_ details: AppDetails, isParent: Bool) -> Bool {
        isParent && details.usageItem.map(FamilyCategoryMoves.moves) == true
    }

    @ViewBuilder
    var body: some View {
        let custom = CustomCategories(policy: data.policy, items: data.items)
        let current = details.categoryName
        let apple = (details.usageItem ?? item).category
        let label = LabeledContent {
            HStack(spacing: 4) {
                Text(current.map(custom.name) ?? "None")
                if model.isParent, details.usageItem.map(FamilyCategoryMoves.moves) == true {
                    Image(systemName: "chevron.up.chevron.down").font(.caption)
                }
            }
            .foregroundStyle(.secondary)
        } label: {
            Text("Category")
            if current != apple {
                Text("Moved from \(apple.map(custom.name) ?? "no category")")
            }
        }
        if model.isParent, let movable = details.usageItem, FamilyCategoryMoves.moves(movable) {
            let choices = FamilyCategoryList.moveChoices(policies: model.data.categoryUses().map(\.policy),
                                                         family: model.data.categoryFamily, current: current,
                                                         apple: movable.category)
            Menu {
                Section("Move to, for every kid") {
                    ForEach(choices) { choice in
                        Button(choice.title) { Task { await model.move(movable, to: choice.key) } }
                    }
                }
            } label: {
                label
            }
            .tint(.primary)
            .disabled(model.editsBlocked || choices.isEmpty)
        } else {
            label
        }
    }
}

/// A parent's name, icon and category for the app or website, from the pencil beside its name on the details screen, an app's
/// menu in Settings › Categories, and Settings › App names and icons.
struct AppLookSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: TrackedItem
    let items: [UUID: TrackedItem]

    /// Why the fields are off while the iCloud sync runs (saving is refused then).
    static let syncingNote = "Still syncing with iCloud. You can change the name, icon and category once it finishes."

    var body: some View {
        let data = AppDetailsData.parent(model.data, kid: item.kidID)
        let details = AppDetails(item: item, items: data.items, policy: data.policy, exempt: Enforcer.exemptItems(data.items))
        NavigationStack {
            Form {
                AppNameSection(item: item, items: items)
                AppIconSection(item: item, items: items)
                Section {
                    AppCategoryRow(item: item, details: details, data: data)
                } footer: {
                    if model.editsBlocked {
                        Text(Self.syncingNote)
                    } else if AppCategoryRow.isMovable(details, isParent: model.isParent) {
                        Text("Moves it to another category for every kid. Tap the row to choose.")
                    }
                }
            }
            .navigationTitle("Name, icon and category")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// The icon parents chose for the app or website, for every kid and on every phone (`AppIcon`); parents' phones only.
private struct AppIconSection: View {
    @Environment(AppModel.self) private var model
    let item: TrackedItem
    let items: [UUID: TrackedItem]
    @State private var picked: PhotosPickerItem?
    @State private var failed = false

    var body: some View {
        if AppIcons.target(for: item, items: items) != nil {
            Section {
                PhotosPicker(selection: $picked, matching: .images) {
                    Label("Choose from Photos", systemImage: "photo")
                }
                .disabled(model.editsBlocked)
                if AppCatalog.shared.customIcon(for: item) != nil {
                    Button("Use Apple's icon") { Task { await model.save(iconImage: nil, for: item) } }
                        .disabled(model.editsBlocked)
                }
            } header: {
                Text("Icon")
            } footer: {
                Text(model.editsBlocked ? AppLookSheet.syncingNote
                     : failed ? "That picture couldn't be read. Try another."
                     : "A picture to show instead of Apple's icon, on every phone and for every kid. It's cropped to a square.")
            }
            .onChange(of: picked) { _, chosen in
                guard let chosen else { return }
                Task { await use(chosen) }
            }
        }
    }

    private func use(_ chosen: PhotosPickerItem) async {
        defer { picked = nil }
        guard let data = try? await chosen.loadTransferable(type: Data.self), let image = UIImage(data: data),
              let jpeg = Self.iconJPEG(image) else {
            failed = true
            return
        }
        failed = false
        await model.save(iconImage: jpeg, for: item)
    }

    /// The image's centered square, `AppIcon.side` pixels, as JPEG: a few KB, where a photo as PNG is ten times that.
    /// Drawing a `UIImage` turns it upright.
    static func iconJPEG(_ image: UIImage) -> Data? {
        guard image.size.width > 0, image.size.height > 0 else { return nil }
        let crop = AppIcons.squareCrop(width: image.size.width, height: image.size.height)
        let side = CGFloat(AppIcon.side), scale = side / crop.side
        let format = UIGraphicsImageRendererFormat(for: UITraitCollection(displayScale: 1))
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).jpegData(withCompressionQuality: 0.8) { _ in
            image.draw(in: CGRect(x: -crop.x * scale, y: -crop.y * scale,
                                  width: image.size.width * scale, height: image.size.height * scale))
        }
    }
}

/// The name parents gave the app or website, for every kid and on every phone (`AppNames`); parents' phones only.
private struct AppNameSection: View {
    @Environment(AppModel.self) private var model
    let item: TrackedItem
    let items: [UUID: TrackedItem]
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        let saved = model.data.appNames.name(for: item, in: items)
        Section {
            TextField("Name", text: $text, prompt: Text(appleName))
                .focused($focused)
                .submitLabel(.done)
                .onSubmit { save() }
                .disabled(model.editsBlocked)
            if saved != nil {
                Button("Use Apple's name") {
                    text = appleName
                    save()
                }
                .disabled(model.editsBlocked)
            }
        } header: {
            Text("Name")
        } footer: {
            Text(model.editsBlocked ? AppLookSheet.syncingNote
                 : "A shorter name to show instead of Apple's, on every phone and for every kid.")
        }
        .onAppear { text = AppNames.fieldText(saved: saved, apple: appleName) }
        .onChange(of: focused) { _, isFocused in if !isFocused { save() } }
        // Done, or a swipe down, closes the sheet with the field still focused.
        .onDisappear { save() }
    }

    /// The App Store's name or the item's own, without a parent's (a scanned app's is its match's).
    private var appleName: String {
        AppCatalog.shared.appleName(of: item, in: items)
    }

    private func save() {
        let name = AppNames.nameToSave(text, apple: appleName)
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { text = appleName }
        guard name != model.data.appNames.name(for: item, in: items) else { return }
        // Without Face ID the saved name comes back, so leaving the field doesn't ask again.
        Task {
            if await !model.save(name: name, for: item) {
                text = AppNames.fieldText(saved: model.data.appNames.name(for: item, in: items), apple: appleName)
            }
        }
    }
}

/// A row that opens an app's or website's details; categories have none.
struct ItemDetailsLink<Content: View>: View {
    let item: TrackedItem?
    @ViewBuilder var label: Content

    var body: some View {
        if let item, item.kind != .category {
            NavigationLink { AppDetailsView(item: item) } label: { label }
        } else {
            label
        }
    }
}

/// A category's name: the one parents gave its custom category, else a scanned one goes by its match's, from Apple's data.
private func categoryName(_ category: TrackedItem, in items: [UUID: TrackedItem], policy: Policy) -> String {
    let key = category.match.flatMap { items[$0] }?.identifier ?? category.identifier
    if let renamed = policy.groups.first(where: { $0.category == key && $0.name != key })?.name { return renamed }
    if category.nickname == nil, let match = category.match.flatMap({ items[$0] }) { return match.displayName }
    return category.displayName
}

private struct StatusRow: View {
    let status: AppDetails.Status?
    let hasPolicy: Bool

    var body: some View {
        switch status {
        case nil, .notEnforced?:
            Label(hasPolicy ? "Screen Time is off" : "No Screen Time limits", systemImage: "circle.dashed")
                .foregroundStyle(.secondary)
        case .open?:
            Label("Open now", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case let .downtime(name, until)?:
            Label("\(name) until \(Format.time(until))", systemImage: "moon.fill").foregroundStyle(.indigo)
        case let .limit(name)?:
            Label("Over the \(name) limit today", systemImage: "hourglass.bottomhalf.filled").foregroundStyle(.orange)
        case .blocked?:
            Label("Blocked", systemImage: "nosign").foregroundStyle(.red)
        case let .prohibited(mode, until)?:
            Label(mode == Schedule.defaultModeName ? "Not allowed now" : "Not allowed during \(mode)"
                    + (until.map { " until \(Format.time($0))" } ?? ""),
                  systemImage: "nosign").foregroundStyle(.red)
        case let .breakTime(until)?:
            Label("On a break until \(Format.time(until))", systemImage: "figure.walk").foregroundStyle(.teal)
        }
    }
}

/// An hourglass in a list of apps for one Downtime or a limit shields (now, or for a limit, on an earlier day);
/// nothing otherwise.
struct TimeShieldIcon: View {
    let status: AppDetails.Status?

    var body: some View {
        switch status {
        case let .downtime(name, until)?:
            Image(systemName: "hourglass").foregroundStyle(.indigo)
                .accessibilityLabel("\(name) until \(Format.time(until))")
        case let .limit(name)?:
            Image(systemName: "hourglass").foregroundStyle(.orange)
                .accessibilityLabel("Over the \(name) limit")
        default:
            EmptyView()
        }
    }
}

/// A request for more time, with its answer, or a one more minute.
private struct RequestHistoryRow: View {
    let request: AppDetails.Request
    let details: AppDetails
    let data: AppDetailsData

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            switch request {
            case let .asked(asked, grant):
                Label {
                    Text(asked.reason == .alwaysAllow ? "Asked to always allow it"
                        : "Asked for \(ShieldContext.describe(minutes: asked.minutes)) \(reason(asked.reason, asked.itemID))")
                } icon: {
                    if grant?.isSelfApproved == true {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    } else if asked.state(answer: grant, now: Date()) == .expired {
                        Image(systemName: "clock.badge.xmark").foregroundStyle(.secondary)
                    } else {
                        Image(systemName: grant == nil ? "hourglass" : grant!.approved ? "checkmark.circle" : "xmark.circle")
                            .foregroundStyle(grant == nil ? Color.secondary : grant!.approved ? Color.green : Color.red)
                    }
                }
                otherItem(asked.itemID)
                if let note = asked.note, note != grant?.selfApproval {
                    Text("\u{201C}\(note)\u{201D}").italic().font(.subheadline)
                }
                Text(answer(grant, to: asked)).font(.subheadline)
                    .foregroundStyle(grant?.isSelfApproved == true ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                if let reason = grant?.selfApproval {
                    Text("Why: \u{201C}\(reason)\u{201D}").italic().font(.subheadline)
                }
                if let grant, let changed = grant.changed, let title = MoreTime.changeTitle(of: grant) {
                    Text("\(title) at \(changed.at.formatted(date: .omitted, time: .shortened))")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if let grant, let ended = grant.endedAt {
                    Text("\(grant.endedBy ?? "A parent") ended it early at \(ended.formatted(date: .omitted, time: .shortened))")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else if let grant, data.canEnd, grant.mayStillChange(at: Date()) {
                    RunningGrantButtons(grant: grant)
                }
            case let .extraMinute(use):
                Label {
                    Text("\(ShieldContext.MoreTime.oneMoreMinute.title(minutes: use.minutes)) \(reason(use.reason, use.itemID))")
                } icon: {
                    Image(systemName: "timer").foregroundStyle(.tint)
                }
                otherItem(use.itemID)
            }
            Text(request.at.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
        }
        .listRowBackground(isSelfApproved ? SelfApproval.background : nil)
    }

    private var isSelfApproved: Bool {
        guard case let .asked(_, grant) = request else { return false }
        return grant?.isSelfApproved == true
    }

    /// The app the kid asked from, when it's another one that shares a limit.
    @ViewBuilder
    private func otherItem(_ itemID: UUID?) -> some View {
        if let itemID, !details.ids.contains(itemID), !details.categoryIDs.contains(itemID), let item = data.items[itemID] {
            HStack(spacing: 4) {
                Text("From")
                ItemName(item: item)
            }
            .font(.subheadline).foregroundStyle(.secondary)
        }
    }

    /// "over the Games limit", with "for Games" when the request named the category.
    private func reason(_ reason: BlockReason, _ itemID: UUID?) -> String {
        let text = RequestRow.describe(reason, itemID: itemID, policy: data.policy)
        guard let itemID, details.categoryIDs.contains(itemID), let category = data.items[itemID] else { return text }
        return "for \(categoryName(category, in: data.items, policy: data.policy)) \(text)"
    }

    private func answer(_ grant: TimeGrant?, to request: TimeRequest) -> String {
        guard let grant else {
            return request.state(answer: nil, now: Date()) == .expired ? "Expired, not answered" : "Waiting for an answer"
        }
        let when = grant.at.formatted(date: .omitted, time: .shortened)
        if grant.reason == .alwaysAllow {
            return grant.approved ? "\(grant.by) allowed it always at \(when)" : "\(grant.by) said no at \(when)"
        }
        if grant.isSelfApproved {
            return "Self-approved by \(grant.by) at \(when), with no parent's answer"
        }
        return grant.approved ? "\(grant.by) gave \(ShieldContext.describe(minutes: grant.givenMinutes)) at \(when)"
            : "\(grant.by) said no at \(when)"
    }
}

/// What the details are made from: a parent's mirror of the family zone, or the kid's own App Group.
struct AppDetailsData {
    /// A parent's phone: running approvals can be changed or ended from the details.
    var canEnd = false
    var items: [UUID: TrackedItem] = [:]
    var policy: Policy
    var hasPolicy = false
    /// What's blocked now: the kid phone's applied plan, or on a parent's phone, worked out from what has synced.
    var plan: EnforcementPlan?
    var samples: (DayKey) -> [UsageSample] = { _ in [] }
    /// The first day with samples, for a heat map of all time.
    var firstSampleDay: () -> DayKey? = { nil }
    var requests: [TimeRequest] = []
    var grants: [TimeGrant] = []
    var extraMinutes: [ExtraMinuteUse] = []
    /// The days judged of the limits' goals. `policy` has the limits parents set; `plan`, the adapted ones.
    var goalDays: [LimitGoalDay] = []
    var rules: [Rule] = []
    var alerts: [AlertRecord] = []

    static var empty: AppDetailsData { AppDetailsData(policy: Policy(kidID: UUID(), enabled: false)) }

    @MainActor
    static func parent(_ family: FamilyData, kid: UUID, now: Date = Date()) -> AppDetailsData {
        let items = family.items(for: kid)
        let policy = family.policy(for: kid)
        let uses = family.extraMinutes.values.filter { $0.kidID == kid }
        let plan = parentPlan(family, kid: kid, items: items, policy: policy, now: now)
        let aliases = ItemAliases.build(items.values)
        return AppDetailsData(canEnd: true, items: items, policy: policy, hasPolicy: family.storedPolicy(for: kid) != nil, plan: plan,
                              samples: { ItemAliases.apply(aliases, to: family.samples(kid: kid, day: $0)) },
                              firstSampleDay: { family.firstSampleDay(kid: kid) },
                              requests: family.requests.values.filter { $0.kidID == kid },
                              grants: family.grants.values.filter { $0.kidID == kid }, extraMinutes: Array(uses),
                              goalDays: family.limitGoalDays(for: kid),
                              rules: family.rules(for: kid), alerts: family.alerts.values.filter { $0.kidID == kid })
    }

    /// What's blocked now on a kid's phone, worked out on a parent's phone from what has synced.
    @MainActor
    static func parentPlan(_ family: FamilyData, kid: UUID, items: [UUID: TrackedItem], policy: Policy,
                           now: Date = Date()) -> EnforcementPlan {
        let today = DayKey(now)
        let goalDays = family.limitGoalDays(for: kid)
        let policy = policy.adapted { goalDays.reduction(for: $0, on: today) }
        // Today's answers and one more minutes, as the kid's phone applied them (about when they were given).
        var state = EnforcementDayState(day: today)
        let samples = family.samples(kid: kid, day: today)
        let exempt = Enforcer.exemptItems(items).union(family.webMirrored(kid: kid, items: items, today: today))
        state.grants = family.grants.values.filter { $0.kidID == kid && DayKey($0.at) == today }
            .sorted { $0.at < $1.at }.map { grant in
                // The use before the answer (the app's, or with none the limit's), which the grant's minutes come after.
                let before = AppDetails.usage(samples.filter { $0.end <= grant.at }, items: items)
                var modeUntil: Date?
                if case .prohibited = grant.reason {
                    modeUntil = family.policyInEffect(kid: kid, policy: policy, now: grant.at)?.until
                }
                return AppliedGrant(grant: grant, appliedAt: grant.at,
                                    baselineSeconds: EnforcementPlanner.baseline(for: grant, policy: policy, items: items,
                                                                                 usage: before, exempt: exempt),
                                    sitesBaselineSeconds: EnforcementPlanner.sitesBaseline(for: grant, items: items,
                                                                                           usage: before),
                                    modeUntil: modeUntil)
            }
        state.extraMinutes = family.extraMinutes.values.filter { $0.kidID == kid && DayKey($0.at) == today }
            .map { ExtraMinute(itemID: $0.itemID, reason: $0.reason, at: $0.at, minutes: $0.minutes) }
        let usage = AppDetails.usage(samples, items: items)
        return EnforcementPlanner.plan(policy: policy, items: items, usage: usage, state: state, now: now, exempt: exempt,
                                       inEffect: family.policyInEffect(kid: kid, policy: policy, now: now))
    }

    static func kid() -> AppDetailsData {
        let items = Dictionary(AppGroup.loadNamedItems().map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let stored = AppGroup.loadPolicy()?.followingNewTokens(items: items)
        let samples = Dictionary(grouping: ItemAliases.apply(ItemAliases.build(items.values), to: AppGroup.samples.samples()),
                                 by: \.day)
        // The latest copy of each: a parent's change or end follows the answer.
        var grants = Dictionary(AppGroup.grantHistory.readAll().map { ($0.requestID, $0) }, uniquingKeysWith: { _, b in b })
        // Answers applied before the history file existed are still in today's state.
        for applied in Enforcer.loadState().grants { grants[applied.grant.requestID] = applied.grant }
        let config = SharedConfig.load()
        return AppDetailsData(items: items, policy: stored ?? Policy(kidID: config.kid?.id ?? UUID(), enabled: false),
                              hasPolicy: stored != nil, plan: Enforcer.loadApplied()?.plan,
                              samples: { samples[$0] ?? [] }, firstSampleDay: { samples.keys.min() },
                              requests: AppGroup.requests.readAll(),
                              grants: Array(grants.values), extraMinutes: AppGroup.extraMinuteUses.readAll(),
                              goalDays: AppGroup.limitGoalDays.readAll(),
                              rules: config.currentRules, alerts: AppGroup.outbox.readAll())
    }
}
