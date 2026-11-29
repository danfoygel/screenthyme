import Foundation

/// When in the week the phone is picked up and gets notifications: two `UsageHeatmap` grids of the average count in
/// each hour of each weekday, from Apple's daily `PickupReport`s. A day with a report is reported; its hours count as
/// covered up to the report's `updatedAt` (and now), since a report says nothing about the hours after it. A day
/// without one is unknown, not quiet.
public struct PickupHeatmap: Sendable, Hashable {
    public var pickups: UsageHeatmap
    public var notifications: UsageHeatmap

    /// Pickups in an hour where each level from 2 to 4 starts.
    public static let pickupLevels = [2.0, 4, 8]
    /// Notifications in an hour where each level from 2 to 4 starts.
    public static let notificationLevels = [3.0, 10, 25]

    /// From each day's report over the last `days` days, today too.
    public static func build(today: DayKey, now: Date, days: Int = UsageHeatmap.days, calendar: Calendar = .current,
                             reports: (DayKey) -> PickupReport?) -> PickupHeatmap {
        var pickups = Array(repeating: Array(repeating: 0.0, count: 24), count: 7)
        var notifications = pickups
        var covered = Array(repeating: Array(repeating: 0, count: 24), count: 7)
        var reportedDays = 0
        for back in 0..<Swift.max(days, 1) {
            let day = today.adding(days: -back, calendar: calendar)
            guard let report = reports(day) else { continue }
            reportedDays += 1
            UsageHeatmap.cover(&covered, day: day, until: Swift.min(now, report.updatedAt), calendar: calendar)
            for hour in report.hours {
                let parts = calendar.dateComponents([.weekday, .hour], from: hour.start)
                pickups[parts.weekday! - 1][parts.hour!] += Double(hour.pickups)
                notifications[parts.weekday! - 1][parts.hour!] += Double(hour.notifications)
            }
        }
        func map(_ counts: [[Double]], thresholds: [Double]) -> UsageHeatmap {
            let cells = (0..<7).map { weekday in
                (0..<24).map { hour in
                    let days = covered[weekday][hour]
                    return UsageHeatmap.Cell(weekday: weekday + 1, hour: hour,
                                             value: days == 0 ? nil : counts[weekday][hour] / Double(days), days: days)
                }
            }
            return UsageHeatmap(cells: cells, reportedDays: reportedDays, spanDays: Swift.max(days, 1), thresholds: thresholds)
        }
        return PickupHeatmap(pickups: map(pickups, thresholds: pickupLevels),
                             notifications: map(notifications, thresholds: notificationLevels))
    }
}
