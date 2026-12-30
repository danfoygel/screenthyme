import BugFilerUI
import CloudKit
import SwiftUI
import ThymeCore
import UIKit

/// Each kid's rules and phone health, then each parent's phone, then the family (PLAN.md §4.8). This phone's own
/// settings are under its row (`MyPhoneSettingsView`).
struct ParentSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var share: CKShare?
    @State private var preparingShare = false
    @State private var notifications: PermissionState?

    var body: some View {
        NavigationStack {
            Form {
                RebuildingNotice()
                Section { WalkthroughRows("settings.kids") {
                    ForEach(model.data.sortedKids) { kid in
                        NavigationLink { KidSettingsView(kid: kid) } label: { KidSummaryRow(kid: kid) }
                    }
                    if model.data.kids.isEmpty {
                        Text("Kids appear once their phone joins the family.").foregroundStyle(.secondary)
                    }
                } } header: {
                    Text("Kids").walkthroughScrollAnchor("settings.kids")
                }
                Section {
                    NavigationLink { FamilyPoliciesView() } label: {
                        LabeledContent("Policies", value: "\(model.data.familyPolicies.listed.count)")
                    }
                    .walkthroughTarget("settings.policies")
                } footer: {
                    Text("Named settings for each category, like Games prohibited, for the whole family. Not applied to any kid yet.")
                }
                Section { WalkthroughRows("settings.categories") {
                    let categories = Set(model.data.kids.keys.flatMap { model.data.policy(for: $0).groups.compactMap(\.category) })
                    NavigationLink { CustomCategoriesView() } label: {
                        // An empty value would leave the row with no accessibility label.
                        if categories.isEmpty {
                            Text("Categories")
                        } else {
                            LabeledContent("Categories", value: "\(categories.count)")
                        }
                    }
                    .walkthroughScrollAnchor("settings.categories")
                    NavigationLink("App names and icons") { AppNamesView() }
                } } footer: {
                    Text("Apple's categories and your own, the same for the whole family. Move an app or website to another category, and every kid's Downtime, limits, Always Allowed and Blocked treat it as that category's. App names and icons gives one a shorter name or a picture of your own, on every phone.")
                }
                Section { WalkthroughRows("settings.parents") {
                    let now = Date()
                    let mine = model.thisParentPhone(notifications: notifications, now: now)
                    NavigationLink { MyPhoneSettingsView() } label: {
                        HealthSummaryRow(title: "You", tag: mine.isTest ? "TEST" : nil,
                                         detail: mine.name.isEmpty ? "Add your name" : mine.name,
                                         badge: HealthBadge.parent(mine, isThisPhone: true, now: now, relative: Format.relative))
                    }
                    ForEach(otherParentPhones) { phone in
                        NavigationLink { ParentPhoneView(phone: phone) } label: {
                            HealthSummaryRow(title: phone.displayName, tag: phone.isTest ? "TEST" : nil,
                                             detail: "Version \(phone.appVersion)",
                                             badge: HealthBadge.parent(phone, now: now, relative: Format.relative))
                        }
                    }
                } } header: {
                    Text("Parents").walkthroughScrollAnchor("settings.parents")
                } footer: {
                    Text("Tap yours for this phone's settings. The other parent's phone shows up once it runs this version and has synced.")
                }
                Section { WalkthroughRows("settings.family") {
                    if let family = model.config.family {
                        LabeledContent("Family", value: family.isOwner ? "You own it" : "Joined")
                        if family.isOwner {
                            Button(preparingShare ? "Preparing…" : "Invite parent or kid") {
                                Task {
                                    // Face ID first: whoever is invited can read and change everything.
                                    guard await model.unlockPolicyEdits(
                                        kidName: nil, reason: "Confirm it's you to invite someone to the family.") else { return }
                                    preparingShare = true
                                    defer { preparingShare = false }
                                    do { share = try await FamilyService.share(for: family) } catch { model.show(error) }
                                }
                            }
                        }
                    } else {
                        Button("Create family") { Task { await model.createFamily() } }
                        Text("Or open the invite link from the parent who created it.").foregroundStyle(.secondary)
                    }
                    NavigationLink("Bug reports") { IssueTrackerView() }
                    NavigationLink("CloudKit records") { CloudRecordsView() }
                } } header: {
                    Text("Family").walkthroughScrollAnchor("settings.family")
                } footer: {
                    Text("Invite the other parent and each kid's Apple Account with read/write permission. Kids open the link on their own phone. The bug at the top right of every screen reports a problem; Bug reports sets where it goes.")
                }
                PhoneBuildsSection()
            }
            .navigationTitle("Settings")
            .walkthrough(Walkthroughs.parentSettings(hasPhones: !model.data.phoneBuilds.isEmpty), help: .parentSettings)
            .bugButton()
            .task { notifications = await DevicePermissions.notifications }
            .sheet(item: Binding(get: { share.map(IdentifiedShare.init) }, set: { share = $0?.share })) { item in
                CloudSharingView(share: item.share)
            }
        }
    }

    private var otherParentPhones: [ParentPhone] {
        ParentPhone.others(model.data.parentPhones.values, thisPhone: AppModel.phoneID, now: Date())
    }
}

/// Each family phone's ScreenThyme build, newest first (`BuildCheck`); the Kids screen says when one is behind.
private struct PhoneBuildsSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let check = model.buildCheck()
        let phones = model.data.phoneBuilds.values.sorted {
            ($0.build.mainDate ?? $0.build.builtAt, $0.name) > ($1.build.mainDate ?? $1.build.builtAt, $1.name)
        }
        Section { WalkthroughRows("settings.phones") {
            ForEach(phones) { phone in
                let behind = check.behind.contains(phone)
                let name = model.phoneName(phone)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(name.prefix(1).uppercased() + name.dropFirst())
                        Spacer()
                        if behind {
                            Text("Older build").font(.caption.bold()).foregroundStyle(.orange)
                        }
                    }
                    Text(phone.build.summary)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    if phone.build.mainCommit != nil {
                        Text("Built \(phone.build.builtAt.formatted(date: .abbreviated, time: .shortened))"
                             + (phone.build.commit.map { " · \($0)" } ?? ""))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Text("Seen \(Format.relative(phone.seenAt))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(check.unknownKids.compactMap { model.data.kids[$0] }) { kid in
                HStack {
                    Text("\(kid.displayName)'s phone")
                    Spacer()
                    Text("Build unknown").font(.caption.bold()).foregroundStyle(.orange)
                }
            }
        } } header: {
            Text("Phones").walkthroughScrollAnchor("settings.phones")
        } footer: {
            Text("Which build of ScreenThyme each family phone runs, by the newest change to main it has. A phone not seen in two weeks is left out of the comparison.")
        }
    }
}

private struct IdentifiedShare: Identifiable {
    let share: CKShare
    var id: String { share.recordID.recordName }
}

/// Apple's sharing sheet: add people by Apple Account and set read/write.
struct CloudSharingView: UIViewControllerRepresentable {
    let share: CKShare

    func makeUIViewController(context: Context) -> UICloudSharingController {
        let controller = UICloudSharingController(share: share, container: FamilyService.container)
        controller.availablePermissions = [.allowReadWrite, .allowPrivate]
        return controller
    }

    func updateUIViewController(_ controller: UICloudSharingController, context: Context) {}
}

/// Rules and device health for one kid (PLAN.md §4.6, §4.7).
struct KidSettingsView: View {
    @Environment(AppModel.self) private var model
    let kid: Kid
    @State private var editing: Rule?

    var body: some View {
        let heartbeat = model.data.heartbeats[kid.id]
        Form {
            RebuildingNotice()
            Section { WalkthroughRows("kidSettings.rules") {
                NavigationLink("Screen Time: Downtime, limits, content") { PolicyView(kid: kid) }
                    .walkthroughScrollAnchor("kidSettings.rules")
                NavigationLink { ScheduleView(kid: kid) } label: {
                    LabeledContent("Schedule", value: model.modeNow(kid: kid.id).map { "Now: \($0.name)" } ?? "No scheduled policies")
                }
            } }
            Section { WalkthroughRows("kidSettings.health") {
                let issues = model.healthIssues(for: kid)
                if issues.isEmpty {
                    Label("All good", systemImage: "checkmark.circle").foregroundStyle(.green)
                }
                ForEach(issues, id: \.self) { issue in
                    Label(issue.summary, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                LabeledContent("Last heartbeat", value: heartbeat.map { Format.relative($0.at) } ?? "never")
                LabeledContent("Last usage event", value: model.data.lastFireAt[kid.id].map(Format.relative) ?? "never")
                // What only the app can read (Screen Time access, most of the switches) is from then.
                if let appAt = heartbeat?.appAt {
                    LabeledContent("ScreenThyme last ran", value: Format.relative(appAt))
                }
                if let battery = model.battery(for: kid) {
                    LabeledContent("Phone battery") {
                        Text("\(Format.battery(battery.level)) · \(Format.relative(battery.at))")
                            .foregroundStyle(battery.isLow ? .red : .secondary)
                    }
                }
                }
                if let heartbeat {
                    LabeledContent("Screen Time access", value: heartbeat.authStatus)
                    LabeledContent("Schedules", value: ScheduleStatus(active: heartbeat.activeActivities,
                                                                     expected: heartbeat.expectedActivities).label)
                    // The count is the phone's at its last heartbeat, not a live one, so say how old it is.
                    LabeledContent("Waiting to upload", value: "\(heartbeat.backlogCount) · \(Format.relative(heartbeat.at))")
                    LabeledContent("App version", value: heartbeat.appVersion)
                    ForEach(DevicePermission.allCases, id: \.self) { permission in
                        if let state = permission.state(in: heartbeat) {
                            LabeledContent(permission.title, value: state.label)
                        }
                    }
                    if let lowPower = heartbeat.lowPowerMode {
                        LabeledContent("Low Power Mode", value: lowPower ? "on" : "off")
                    }
                }
                WalkthroughRows("kidSettings.data") {
                Button("Ping now") { Task { await model.ping(kid) } }
                    .walkthroughScrollAnchor("kidSettings.data")
                NavigationLink("Seen (\(TrackedItem.seenSummary(model.data.items(for: kid.id).values)))") { TrackedItemsView(kid: kid) }
                NavigationLink("Raw usage") {
                    RawUsageView(items: model.data.items(for: kid.id), samples: { model.data.samples(kid: kid.id, day: $0) },
                                 day: DayKey(Date()))
                }
                if model.tracksLocation(kid.id) {
                    NavigationLink("Raw location") { RawLocationView(kid: kid, day: DayKey(Date())) }
                }
                ForEach([ItemKind.app, .domain, .category], id: \.self) { kind in
                    let scanned = TokenMatchesView.scanned(kind, in: model.data.items(for: kid.id))
                    if !scanned.isEmpty {
                        NavigationLink("\(TokenMatchesView.title(kind)) (\(scanned.filter { $0.match != nil }.count) of \(scanned.count))") {
                            TokenMatchesView(kid: kid, kind: kind)
                        }
                    }
                }
                }
            } header: {
                Text("Health").walkthroughScrollAnchor("kidSettings.health")
            }
            Section { WalkthroughRows("kidSettings.controls") {
                if !model.nearby.isConnected(kid: kid.id) {
                    Text("Open ScreenThyme on \(kid.displayName)'s phone, near this one, to unlock them.")
                        .foregroundStyle(.secondary)
                } else if let until = model.kidUnlocks[kid.id], until > Date() {
                    LabeledContent("Unlocked until", value: until.formatted(date: .omitted, time: .shortened))
                    Button("Lock now") { Task { await model.setParentControls(unlocked: false, on: kid.id) } }
                } else {
                    Button("Unlock for \(ParentUnlock.minutes) minutes") {
                        Task { await model.setParentControls(unlocked: true, on: kid.id) }
                    }
                }
                if let unlock = heartbeat?.lastParentUnlock {
                    LabeledContent("Last unlocked", value: "\(unlock.by), \(Format.relative(unlock.at))")
                }
            } } header: {
                Text("Parent controls on \(kid.displayName)'s phone").walkthroughScrollAnchor("kidSettings.controls")
            } footer: {
                Text("Scanning apps, choosing ScreenThyme, starting monitoring and Debug. They lock again when ScreenThyme leaves the screen there.")
            }
            let energy = model.data.energyReports(for: kid.id)
            Section { WalkthroughRows("kidSettings.energy") {
                if let today = energy.first(where: { $0.day == DayKey(Date()) }) {
                    EnergyRows(report: today)
                    LabeledContent("Updated", value: Format.relative(today.updatedAt))
                } else {
                    Text("No numbers from today yet").foregroundStyle(.secondary)
                }
                if !energy.isEmpty {
                    NavigationLink("Earlier days") { EnergyHistoryView(reports: energy) }
                }
            } } header: {
                Text("ScreenThyme's battery use today").walkthroughScrollAnchor("kidSettings.energy")
            } footer: {
                Text("Measured by iOS for ScreenThyme's own code on \(kid.displayName)'s phone. Work iOS does for us in its own processes (Screen Time tracking, iCloud transfers) isn't included.")
            }
            Section {
                ForEach(model.data.rules(for: kid.id)) { rule in
                    Button {
                        editing = rule
                    } label: {
                        HStack {
                            Text(rule.condition.summary)
                            Spacer()
                            if !rule.enabled { Text("Off").foregroundStyle(.secondary) }
                        }
                        .walkthroughArea("kidSettings.alerts")
                    }
                    .swipeActions { Button("Delete", role: .destructive) { Task { await model.delete(rule) } } }
                }
                Menu("Add alert") {
                    Button("Used at bedtime") {
                        editing = Rule(kidID: kid.id, condition: .quietHours(name: "Bedtime", startMinute: 21 * 60 + 30,
                                                                             endMinute: 7 * 60, weekdays: [], repeatEvery: 30))
                    }
                    Button("Used during school") {
                        editing = Rule(kidID: kid.id, condition: .quietHours(name: "School", startMinute: 8 * 60,
                                                                             endMinute: 15 * 60, weekdays: [2, 3, 4, 5, 6],
                                                                             repeatEvery: 30))
                    }
                    Button("Daily phone use") {
                        editing = Rule(kidID: kid.id, condition: .dailyThreshold(itemID: nil, minutes: 180))
                    }
                    Button("Daily app use") {
                        editing = Rule(kidID: kid.id, condition: .dailyThreshold(itemID: model.data.items(for: kid.id).values
                            .first { $0.kind == .app }?.id, minutes: 60))
                    }
                    Button("Long session") { editing = Rule(kidID: kid.id, condition: .longSession(minutes: 60)) }
                    Button("New app used") { editing = Rule(kidID: kid.id, condition: .newApp) }
                    Button("Phone offline") {
                        editing = Rule(kidID: kid.id, condition: .staleness(hours: 3, wakingStartMinute: 7 * 60,
                                                                            wakingEndMinute: 22 * 60))
                    }
                }
                .walkthroughArea("kidSettings.alerts")
            } header: {
                Text("Alerts").walkthroughScrollAnchor("kidSettings.alerts")
            } footer: {
                Text(RuleEditor.alertsOnly)
            }
        }
        .navigationTitle(kid.displayName)
        .walkthrough(Walkthroughs.kidSettings, help: .kidSettings)
        .bugButton()
        .sheet(item: $editing) { rule in
            RuleEditor(rule: rule, items: model.data.items(for: kid.id)) { await model.save($0) }
        }
    }
}

struct RuleEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var rule: Rule
    let items: [UUID: TrackedItem]
    /// Saves; false when nothing was saved (no Face ID match), and the editor stays open.
    let onSave: (Rule) async -> Bool

    /// Rules share names with Screen Time's blocking features, so both screens say which is which.
    static let alertsOnly = "Alerts notify you; they don't block anything. To block, use Screen Time › Downtime and App Limits."

    var body: some View {
        NavigationStack {
            Form {
                Toggle("Enabled", isOn: $rule.enabled).walkthroughTarget("rule.enabled")
                switch rule.condition {
                case let .quietHours(name, start, end, weekdays, repeatEvery):
                    TextField("Name", text: Binding(get: { name }, set: {
                        rule.condition = .quietHours(name: $0, startMinute: start, endMinute: end, weekdays: weekdays, repeatEvery: repeatEvery)
                    }))
                    .walkthroughTarget("rule.when")
                    minutePicker("Starts", start) {
                        rule.condition = .quietHours(name: name, startMinute: $0, endMinute: end, weekdays: weekdays, repeatEvery: repeatEvery)
                    }
                    minutePicker("Ends", end) {
                        rule.condition = .quietHours(name: name, startMinute: start, endMinute: $0, weekdays: weekdays, repeatEvery: repeatEvery)
                    }
                    Stepper("Alert again every \(repeatEvery) min", value: Binding(get: { repeatEvery }, set: {
                        rule.condition = .quietHours(name: name, startMinute: start, endMinute: end, weekdays: weekdays, repeatEvery: $0)
                    }), in: 5...120, step: 5)
                    .walkthroughArea("rule.when")
                    WalkthroughSection("Days (empty = every day)", "rule.days") {
                        ForEach(1...7, id: \.self) { weekday in
                            Toggle(Calendar.current.weekdaySymbols[weekday - 1], isOn: Binding(
                                get: { weekdays.contains(weekday) },
                                set: { on in
                                    var days = weekdays
                                    if on { days.insert(weekday) } else { days.remove(weekday) }
                                    rule.condition = .quietHours(name: name, startMinute: start, endMinute: end, weekdays: days, repeatEvery: repeatEvery)
                                }))
                        }
                    }
                case let .dailyThreshold(itemID, minutes):
                    // A navigation-link picker shows a real list; menus can only draw plain text, not Apple's labels.
                    Picker("What", selection: Binding(get: { itemID }, set: {
                        rule.condition = .dailyThreshold(itemID: $0, minutes: minutes)
                    })) {
                        Text("Whole phone").tag(UUID?.none)
                        ForEach(items.values.filter { $0.kind == .app }.sorted { $0.displayName < $1.displayName }) { item in
                            ItemName(item: item).tag(UUID?.some(item.id))
                        }
                    }
                    .pickerStyle(.navigationLink)
                    .walkthroughTarget("rule.when")
                    MinutesStepper("After \(Format.minutes(minutes))", minutes: Binding(get: { minutes }, set: {
                        rule.condition = .dailyThreshold(itemID: itemID, minutes: $0)
                    }))
                    .walkthroughArea("rule.when")
                case let .longSession(minutes):
                    Stepper("Longer than \(Format.minutes(minutes))", value: Binding(get: { minutes }, set: {
                        rule.condition = .longSession(minutes: $0)
                    }), in: 15...300, step: 15)
                    .walkthroughTarget("rule.when")
                case .newApp:
                    Text("Alerts the first time an app or website is used on this phone.")
                        .walkthroughTarget("rule.when")
                case let .staleness(hours, start, end):
                    Stepper("No report for \(hours) h", value: Binding(get: { hours }, set: {
                        rule.condition = .staleness(hours: $0, wakingStartMinute: start, wakingEndMinute: end)
                    }), in: 1...24)
                    .walkthroughTarget("rule.when")
                    minutePicker("Waking from", start) {
                        rule.condition = .staleness(hours: hours, wakingStartMinute: $0, wakingEndMinute: end)
                    }
                    minutePicker("Waking until", end) {
                        rule.condition = .staleness(hours: hours, wakingStartMinute: start, wakingEndMinute: $0)
                    }
                }
                Section {} footer: { Text(Self.alertsOnly) }
            }
            .navigationTitle(rule.condition.summary)
            .walkthrough(Walkthroughs.ruleEditor(hasDays: { if case .quietHours = rule.condition { true } else { false } }()), help: .ruleEditor)
            .bugButton()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task { if await onSave(rule) { dismiss() } }
                    }
                }
            }
        }
    }

    private func minutePicker(_ title: String, _ minute: Int, set: @escaping (Int) -> Void) -> some View {
        let start = Calendar.current.startOfDay(for: Date())
        return DatePicker(title, selection: Binding(
            get: { start.addingTimeInterval(Double(minute) * 60) },
            set: {
                let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
                set(parts.hour! * 60 + parts.minute!)
            }), displayedComponents: .hourAndMinute)
            .walkthroughArea("rule.when")
    }
}

/// Every app, website and category in Apple's data from the kid's phone, as this device renders it (Apple's label if
/// it can, S2), then the scan's items that still have a token. The per-kind counts match the "Seen" row.
struct TrackedItemsView: View {
    @Environment(AppModel.self) private var model
    let kid: Kid

    var body: some View {
        let items = model.data.items(for: kid.id).values
        let scanned = items.filter { $0.isScanned && $0.tokenData != nil }
            .sorted { ($0.kind.rawValue, $0.firstSeen, $0.identifier) < ($1.kind.rawValue, $1.firstSeen, $1.identifier) }
        List {
            ForEach(ItemKind.allCases, id: \.self) { kind in
                let group = items.filter { $0.kind == kind && !$0.isScanned }
                    .sorted { $0.displayName.lowercased() < $1.displayName.lowercased() }
                if !group.isEmpty {
                    Section("\(kind.pluralTitle) · \(group.count)") {
                        ForEach(group) { item in
                            row(item).walkthroughArea(kind == .app && item.id == group.first?.id ? "appsSeen.first" : nil)
                        }
                    }
                }
            }
            if !scanned.isEmpty {
                Section {
                    ForEach(scanned) { row($0) }
                } header: {
                    Text("From the app scan · \(scanned.count)")
                } footer: {
                    Text("Each has the token Downtime and limits need. Most are the same app, website or category as one above; ones not matched yet are in the matches rows.")
                }
            }
        }
        .navigationTitle("\(kid.displayName)'s apps")
        .walkthrough(Walkthroughs.appsSeen, help: .appsSeen)
        .bugButton()
    }

    private func row(_ item: TrackedItem) -> some View {
        ItemDetailsLink(item: item) {
            VStack(alignment: .leading) {
                ItemName(item: item)
                Text(item.identifier).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private extension PermissionState {
    var label: String {
        switch self {
        case .allowed: "on"
        case .denied: "off"
        case .notAsked: "not asked yet"
        }
    }
}
