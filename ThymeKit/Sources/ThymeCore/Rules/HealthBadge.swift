import Foundation

/// A family phone's health in one line, for its row on a parent's Settings (PLAN.md §4.8): a green check or an orange
/// warning, and a caption like "All good · seen 2 min ago · battery 64%" or "2 problems: Screen Time access is denied, …".
/// Kids' rows and parents' rows read the same way.
public struct HealthBadge: Sendable, Hashable {
    public var isWarning: Bool
    public var caption: String

    public init(isWarning: Bool, caption: String) {
        self.isWarning = isWarning
        self.caption = caption
    }

    /// A parent's phone not heard from in this long is a problem.
    public static let parentStale: TimeInterval = 24 * 3600
    /// This phone is behind when its last fetch that worked is this old.
    public static let parentSyncBehind: TimeInterval = 3600
    /// Another parent's phone saves its status only when it refreshes: with its app open, or in the background when iOS
    /// allows (often hours apart). It's behind when its status is this old.
    public static let otherParentSyncBehind: TimeInterval = 12 * 3600

    /// A kid's phone, from its health issues (`HealthEvaluator`), when it was last heard from (its heartbeat or last
    /// usage) and its battery. A phone never heard from is a problem, and so is a low battery heard lately.
    public static func kid(issues: [HealthIssue], lastSeen: Date?, battery: BatteryReading?, now: Date,
                           relative: (Date) -> String) -> HealthBadge {
        guard let lastSeen else { return HealthBadge(isWarning: true, caption: "Never seen") }
        var problems = issues.map(\.summary)
        let battery = battery.flatMap { $0.isRecent(now: now) ? $0 : nil }
        if let battery, battery.isLow { problems.append("Battery low") }
        return badge(problems: problems, details: ["seen \(relative(lastSeen))", battery.map(batteryText)])
    }

    /// A parent's phone, from the status it last saved. `isThisPhone`: the status was made just now, on this phone, so
    /// when it was seen says nothing. Another phone saves its status only after a fetch that worked, so when it saved
    /// is when it last synced.
    public static func parent(_ phone: ParentPhone, isThisPhone: Bool = false, now: Date,
                              relative: (Date) -> String) -> HealthBadge {
        var problems: [String] = []
        let stale = !isThisPhone && now.timeIntervalSince(phone.at) > parentStale
        if stale { problems.append("Last seen \(relative(phone.at))") }
        let synced = isThisPhone ? phone.lastSyncAt : phone.at
        let limit = isThisPhone ? parentSyncBehind : otherParentSyncBehind
        let behind = synced.map { now.timeIntervalSince($0) > limit } ?? true
        if let synced, behind, !stale { problems.append("Last synced \(relative(synced))") }
        if synced == nil { problems.append("Never synced") }
        if phone.notifications == .denied { problems.append("Notifications are off") }
        let battery = stale ? nil : phone.battery
        if let battery, battery.isLow { problems.append("Battery low") }
        let waiting = phone.pendingSaves > 0
            ? "\(phone.pendingSaves) \(phone.pendingSaves == 1 ? "change" : "changes") waiting" : nil
        // Another phone's save is its sync, so "seen" says both; this phone shows when it synced.
        let seen = stale ? nil : isThisPhone ? synced.flatMap { behind ? nil : "synced \(relative($0))" }
            : behind ? nil : "seen \(relative(phone.at))"
        return badge(problems: problems, details: [seen, waiting, battery.map(batteryText)])
    }

    private static func badge(problems: [String], details: [String?]) -> HealthBadge {
        let details = details.compactMap { $0 }
        let head = switch problems.count {
        case 0: "All good"
        case 1: problems[0]
        default: "\(problems.count) problems: \(problems[0]), …"
        }
        return HealthBadge(isWarning: !problems.isEmpty, caption: ([head] + details).joined(separator: " · "))
    }

    private static func batteryText(_ battery: BatteryReading) -> String {
        "battery \(Int((battery.level * 100).rounded()))%"
    }
}
