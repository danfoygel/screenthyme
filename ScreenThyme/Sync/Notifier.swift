import Foundation
import ThymeCore
import UserNotifications

/// Local notifications on parent devices: alerts fetched by a participant (the owner gets CloudKit's visible push
/// instead), health issues found on refresh, and a change or approval that hasn't reached a kid's phone.
enum Notifier {
    static func requestPermission() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
    }

    static func post(_ alert: AlertRecord) {
        post(id: alert.id.uuidString, title: alert.title, body: alert.body)
    }

    /// Now, or `after` seconds from now.
    static func post(id: String, title: String, body: String, after: TimeInterval? = nil) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let trigger = after.map { UNTimeIntervalNotificationTrigger(timeInterval: $0, repeats: false) }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    /// Calls off notifications still to come.
    static func cancel(ids: [String]) {
        guard !ids.isEmpty else { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ids)
    }
}
