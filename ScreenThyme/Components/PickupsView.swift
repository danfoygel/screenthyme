import BugFilerUI
import SwiftUI
import ThymeCore

/// A kid's pickups and notifications in one day, by app, and when in the week they happen (`PickupHeatmap`): Apple's
/// counts from the kid's phone (`PickupReport`, PLAN.md §13).
struct PickupsView: View {
    @Environment(AppModel.self) private var model
    let kid: Kid
    @State var day: DayKey

    var body: some View {
        let items = model.data.items(for: kid.id)
        let report = model.data.pickups(kid: kid.id, day: day)
        List {
            Section { WalkthroughRows("pickups.day") {
                HStack {
                    Button { day = day.adding(days: -1) } label: { Image(systemName: "chevron.left") }
                    Spacer()
                    Text(day.start().formatted(date: .complete, time: .omitted))
                    Spacer()
                    Button { day = day.adding(days: 1) } label: { Image(systemName: "chevron.right") }
                        .disabled(day >= DayKey(Date()))
                }
                .buttonStyle(.borderless).walkthroughScrollAnchor("pickups.day")
                if let report {
                    PickupRows(report: report)
                }
            } } footer: {
                if let report {
                    Text("Apple's counts as of \(report.updatedAt.formatted(date: .omitted, time: .shortened)). Apple counts a pickup under the first app opened after it.")
                }
            }
            if let report {
                Section { WalkthroughRows("pickups.apps") {
                    ForEach(report.apps, id: \.itemID) { app in
                        ItemDetailsLink(item: items[app.itemID]) {
                            LabeledContent {
                                Text("\(app.pickups) · \(app.notifications)").monospacedDigit()
                            } label: {
                                // An app with notifications but no use yet has no item: named by its bundle ID.
                                ItemName(item: items[app.itemID]
                                    ?? TrackedItem(kidID: kid.id, kind: .app, identifier: app.bundleID, firstSeen: report.updatedAt))
                            }
                        }
                    }
                } } header: {
                    HStack {
                        Text("Apps")
                        Spacer()
                        Text("Pickups · Notifications")
                    }
                    .walkthroughScrollAnchor("pickups.apps")
                }
            } else {
                Section { Text("No pickups or notifications recorded.").foregroundStyle(.secondary) }
            }
            Section {
                heatmap(\.pickups, amount: UsageHeatmapView.countAmount("pickup", "pickups"), none: "No pickups")
                    .walkthroughTarget("pickups.pickupHours")
            } header: {
                Text("Pickups by hour")
            } footer: {
                Text(Self.footer("pickups"))
            }
            Section {
                heatmap(\.notifications, amount: UsageHeatmapView.countAmount("notification", "notifications"),
                        none: "No notifications")
                    .walkthroughTarget("pickups.notificationHours")
            } header: {
                Text("Notifications by hour")
            } footer: {
                Text(Self.footer("notifications"))
            }
        }
        .navigationTitle("Pickups")
        .walkthrough(Walkthroughs.pickups(hasReport: report != nil), help: .pickups)
        .bugButton()
    }

    /// One of the kid's `PickupHeatmap` grids, over the span its picker chooses.
    private func heatmap(_ grid: KeyPath<PickupHeatmap, UsageHeatmap>, amount: @escaping (Double) -> String,
                         none: String) -> some View {
        UsageHeatmapView(tint: kid.color, amount: amount, none: none, refresh: model.data.revision) { range in
            let today = DayKey(Date())
            return PickupHeatmap.build(today: today, now: Date(),
                                       days: range.days(today: today, first: model.data.firstPickupDay(kid: kid.id)),
                                       reports: { model.data.pickups(kid: kid.id, day: $0) })[keyPath: grid]
        }
    }

    private static func footer(_ what: String) -> String {
        "Average \(what) in each hour of the week over the chosen period, on the days the phone reported. "
            + "Tap a square for its numbers, or the legend for what each shade means."
    }
}

/// A day's pickups, notifications and first pickup.
struct PickupRows: View {
    let report: PickupReport

    var body: some View {
        LabeledContent("Pickups", value: "\(report.pickups)")
        if report.pickupsWithoutApp > 0 {
            LabeledContent("Without opening an app", value: "\(report.pickupsWithoutApp)")
        }
        LabeledContent("Notifications", value: "\(report.notifications)")
        if let first = report.firstPickup {
            LabeledContent("First pickup", value: first.formatted(date: .omitted, time: .shortened))
        }
    }
}
