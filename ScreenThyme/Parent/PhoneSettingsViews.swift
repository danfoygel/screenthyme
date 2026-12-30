import BugFilerUI
import SwiftUI
import ThymeCore

/// A family phone's row on Settings: a green check or an orange warning, its name, a line about it, and its health
/// (`HealthBadge`).
struct HealthSummaryRow: View {
    let title: String
    var tag: String?
    var detail: String?
    let badge: HealthBadge

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: badge.isWarning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(badge.isWarning ? .orange : .green)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title)
                    if let tag { Text(tag).font(.caption2.bold()).foregroundStyle(.orange) }
                }
                if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
                Text(badge.caption).font(.caption).foregroundStyle(badge.isWarning ? .orange : .secondary)
            }
        }
    }
}

/// A kid's row on Settings: their rules, and how the phone is doing.
struct KidSummaryRow: View {
    @Environment(AppModel.self) private var model
    let kid: Kid

    var body: some View {
        let now = Date()
        let lastSeen = model.lastHeard(kid: kid.id)
        let rules = model.data.storedPolicy(for: kid.id) == nil
            ? "No Screen Time rules yet" : model.data.policy(for: kid.id, now: now).summary
        HealthSummaryRow(title: kid.displayName, tag: kid.isTest ? "TEST" : nil, detail: rules,
                         badge: HealthBadge.kid(issues: model.healthIssues(for: kid, now: now), lastSeen: lastSeen,
                                                battery: model.battery(for: kid), now: now, relative: Format.relative))
    }
}

/// This phone's own settings: the parent's name, the nearby link, notifications and permissions, and test mode.
struct MyPhoneSettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section {
                TextField("Your name", text: Binding(get: { model.config.parentName ?? "" },
                                                     set: { name in model.update { $0.parentName = name } }))
                    .textContentType(.givenName)
                    .submitLabel(.done)
                    .walkthroughTarget("myPhone.name")
            } header: {
                Text("Your name")
            } footer: {
                Text("What your kids call you, like “Mom” or “Dad”. Their phone shows it when you answer a request for more time, and the other parent's Settings names this phone by it.")
            }
            Section { WalkthroughRows("myPhone.nearby") {
                LabeledContent("Last synced", value: model.lastSyncAt.map(Format.relative) ?? "never")
                LabeledContent("Kids' phones", value: model.nearby.summary)
                if PendingSaves.count > 0 {
                    LabeledContent("Waiting for the internet", value: "\(PendingSaves.count) changes")
                }
            } } header: {
                Text("Nearby").walkthroughScrollAnchor("myPhone.nearby")
            } footer: {
                Text("With ScreenThyme open on both phones and Wi-Fi on, a kid's phone nearby sends its usage and requests for more time straight to this one, and gets your answers back, with no internet needed.")
            }
            Section { WalkthroughRows("myPhone.notifications") {
                Button("Allow notifications") { Task { await Notifier.requestPermission() } }
                    .walkthroughScrollAnchor("myPhone.notifications")
                NavigationLink("Permissions") { PermissionsView() }
                Button("Re-install push subscriptions") { Task { await model.reinstallSubscriptions() } }
            } } footer: {
                Text("Re-install push subscriptions if alerts or updates stop arriving.")
            }
            TestModeSection()
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("Your phone")
        .walkthrough(Walkthroughs.myPhone, help: .myPhone)
        .bugButton()
    }
}

/// Another parent's phone, as it last told the family (`ParentPhone`). Read-only: its settings are on that phone.
struct ParentPhoneView: View {
    @Environment(AppModel.self) private var model
    let phone: ParentPhone

    var body: some View {
        let badge = HealthBadge.parent(phone, now: Date(), relative: Format.relative)
        Form {
            WalkthroughSection("Health", "parentPhone.health") {
                Label(badge.caption, systemImage: badge.isWarning ? "exclamationmark.triangle" : "checkmark.circle")
                    .foregroundStyle(badge.isWarning ? .orange : .green)
                LabeledContent("Last seen", value: Format.relative(phone.at))
                LabeledContent("Last synced", value: phone.lastSyncAt.map(Format.relative) ?? "never")
                LabeledContent("Waiting for the internet", value: "\(phone.pendingSaves) changes")
                if let battery = phone.battery {
                    LabeledContent("Battery") {
                        Text(Format.battery(battery.level)).foregroundStyle(battery.isLow ? .red : .secondary)
                    }
                }
                if let lowPower = phone.lowPowerMode {
                    LabeledContent("Low Power Mode", value: lowPower ? "on" : "off")
                }
                if let notifications = phone.notifications {
                    LabeledContent("Notifications", value: notifications == .allowed ? "on"
                        : notifications == .denied ? "off" : "not asked yet")
                }
                LabeledContent("Kids' phones nearby", value: nearbyKids)
            }
            WalkthroughSection("Phone", "parentPhone.phone") {
                LabeledContent("App version", value: phone.appVersion)
                LabeledContent("Model", value: phone.deviceModel)
                if phone.isTest { LabeledContent("Test mode", value: "on") }
            }
        }
        .navigationTitle(phone.displayName)
        .walkthrough(Walkthroughs.parentPhone, help: .parentPhone)
        .bugButton()
    }

    private var nearbyKids: String {
        let names = phone.nearbyKids.compactMap { model.data.kids[$0]?.displayName }.sorted()
        return names.isEmpty ? "none" : names.joined(separator: ", ")
    }
}
