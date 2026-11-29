import AppKit
import SwiftUI
import ThymeCore

/// The Mac spike (PLAN.md §20): a menu bar app that tracks this Mac's front app and uploads it as a test kid.
@main
struct ThymeMacApp: App {
    @NSApplicationDelegateAdaptor private var delegate: Delegate

    var body: some Scene {
        MenuBarExtra("ScreenThyme", systemImage: "hourglass") {
            StatusMenu(tracker: delegate.tracker)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class Delegate: NSObject, NSApplicationDelegate {
    let tracker = MacTracker()

    func applicationDidFinishLaunching(_ notification: Notification) {
        tracker.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        tracker.close(reason: "quit")
    }
}

struct StatusMenu: View {
    let tracker: MacTracker

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { _ in
            let today = tracker.today.filter { $0.kind == .app }
            let byApp = Dictionary(grouping: today, by: \.identifier)
                .map { (name: $0.value.last?.name ?? $0.key, seconds: $0.value.reduce(0) { $0 + $1.seconds }) }
                .sorted { $0.seconds > $1.seconds }
            VStack(alignment: .leading, spacing: 6) {
                Text("Today: \(minutes(byApp.reduce(0) { $0 + $1.seconds }))").font(.headline)
                ForEach(byApp.prefix(8), id: \.name) { app in
                    HStack {
                        Text(app.name)
                        Spacer()
                        Text(minutes(app.seconds)).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                Divider()
                Text("Front: \(tracker.front?.app?.name ?? "—")\(tracker.front?.site.map { " · \($0.identifier)" } ?? "")")
                Text("\(tracker.front?.present == true ? "In use" : "Away"): \(tracker.reason)")
                    .foregroundStyle(.secondary)
                if let upload = tracker.lastUpload {
                    Text("Upload \(upload.at.formatted(date: .omitted, time: .shortened)): \(upload.result)")
                        .foregroundStyle(.secondary)
                }
                Divider()
                HStack {
                    Button("Upload now") { tracker.upload() }
                    Button("Show files") { NSWorkspace.shared.open(MacStore.root) }
                    Spacer()
                    Button("Quit") { NSApplication.shared.terminate(nil) }
                }
            }
            .font(.callout)
            .padding(12)
            .frame(width: 320)
        }
    }

    private func minutes(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        return minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes) min"
    }
}
