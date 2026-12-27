import Foundation

public enum HealthIssue: Sendable, Hashable {
    case neverReported
    case notAuthorized(status: String)
    /// Plain approval without data access: no per-app data, likely because Apple's Screen Time took it back
    /// (PLAN.md §15). Limits still apply, but by category and threshold only.
    case dataAccessLost
    case activitiesMissing([String])
    case stale(since: Date)
    case backlog(Int)
    /// A switch the kid turned off in Settings; the app can't lock these.
    case permissionDenied(DevicePermission)
    /// Pauses Background App Refresh, so pings and heartbeats wait for the app to open.
    case lowPowerMode
    /// A parent's change (`grant` nil) or approval of more time (`grant`, its request) hasn't reached the phone after
    /// `HealthEvaluator.deliveryWarning` (`PolicyDelivery`).
    case changeNotReceived(since: Date, grant: UUID?)
    /// The phone runs an older ScreenThyme build than another family phone (`BuildCheck`). Not notified: the Kids
    /// screen's banner says it.
    case outdatedBuild
    /// The phone has had none of the family's places from Wife360 for longer than `HealthEvaluator.wife360Grace`
    /// while it watches places (PLAN.md §19): its place-based modes may not switch on. `reason`: what its last fetch
    /// said ("not in a Wife360 family", "failed: CKError 9"), or that Wife360 has none.
    case noWife360Places(since: Date, reason: String)

    public var isUrgent: Bool {
        switch self {
        case .notAuthorized, .dataAccessLost, .activitiesMissing, .stale, .permissionDenied, .changeNotReceived,
             .noWife360Places: true
        case .neverReported, .backlog, .lowPowerMode, .outdatedBuild: false
        }
    }

    /// Whether the kid's card shows the orange triangle for it: urgent issues, and an older build, which only a
    /// parent can fix.
    public var flagsCard: Bool {
        isUrgent || self == .outdatedBuild
    }

    public var summary: String { summary(now: Date()) }

    /// Times not today carry their day: a phone offline since three days ago at 10 PM read as tonight.
    public func summary(now: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let moment = { (date: Date) in Self.moment(date, now: now, calendar: calendar, locale: locale) }
        return switch self {
        case .neverReported: "Hasn't reported yet"
        case let .notAuthorized(status): "Screen Time access is \(status)"
        case .dataAccessLost: "No usage data access: was Screen Time set up in Settings?"
        case let .activitiesMissing(names): "\(names.count) monitoring schedule(s) missing"
        case let .stale(since): "Offline since \(moment(since))"
        case let .backlog(count): "\(count) events waiting to upload"
        case let .permissionDenied(permission): permission.offSummary
        case .lowPowerMode: "Low Power Mode is on: updates may be late"
        case let .changeNotReceived(since, grant):
            grant == nil ? "The change saved at \(moment(since)) hasn't arrived"
                : "More time approved at \(moment(since)) hasn't arrived"
        case .outdatedBuild: "ScreenThyme is an older build: install the latest"
        case let .noWife360Places(since, reason): "No places from Wife360 since \(moment(since)): \(reason)"
        }
    }

    /// The time alone today, with the weekday in the last six days ("Thu 10:06 PM"), else with the date
    /// ("Dec 2 at 10:06 PM", in English).
    static func moment(_ date: Date, now: Date, calendar: Calendar, locale: Locale) -> String {
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date),
                                           to: calendar.startOfDay(for: now)).day ?? 0
        return switch days {
        case 0: date.formatted(style.hour().minute())
        case 1...6: date.formatted(style.weekday(.abbreviated).hour().minute())
        default: date.formatted(style.month(.abbreviated).day().hour().minute())
        }
    }
}

/// Parent-side health checks on the latest heartbeat (PLAN.md §4.7).
public enum HealthEvaluator {
    public static let backlogWarning = 50
    /// The healthy `Heartbeat.authStatus`.
    public static let dataAccessStatus = "approved with data access"
    /// How long a change or approval may take to reach the phone before parents are told (`changeNotReceived`).
    public static let deliveryWarning: TimeInterval = 15 * 60
    /// How long a phone watching places may go without Wife360's before parents are told (`noWife360Places`). A day:
    /// a kid's phone fetches only when ScreenThyme runs on it (launch, background refreshes, visit and fence wakes), at
    /// most every half hour, so a phone off or offline overnight, or iCloud failing for a while, would otherwise alert
    /// for nothing; and places change rarely, while the phone keeps using the places it had.
    public static let wife360Grace: TimeInterval = 24 * 3600

    /// When a kid's phone was last heard from, or nil if never: its heartbeat's time, as every upload carries one. A phone
    /// on an older build also sent its use (`lastFireAt`) and energy reports without one, so then the newest of them:
    /// going by its heartbeat alone, a phone uploading all morning was "Offline". The Kids cards, Settings and the
    /// Offline warning all go by this.
    public static func lastHeard(latest: Heartbeat?, lastFireAt: Date?, energy: EnergyReport? = nil) -> Date? {
        if let latest, latest.isWithEveryUpload { return latest.at }
        return [latest?.at, lastFireAt, energy?.updatedAt].compactMap { $0 }.max()
    }

    /// How long ago `date` was, as short as it reads: minutes and seconds under an hour ("5:07"), then "11 h", "3 d".
    /// A time ahead of `now` (the other phone's clock runs fast) is "0:00".
    public static func shortAge(since date: Date, now: Date) -> String {
        let seconds = Int(max(0, now.timeIntervalSince(date)))
        let minutes = seconds / 60
        if minutes < 60 {
            let rest = seconds % 60
            return "\(minutes):\(rest < 10 ? "0" : "")\(rest)"
        }
        if minutes < 24 * 60 { return "\(minutes / 60) h" }
        return "\(minutes / (24 * 60)) d"
    }

    /// What a kid's card shows its orange triangle for: the issues that flag it, and each change or approval in
    /// `waiting` (`PolicyDelivery.Status.waiting(longerThan:now:)`), which the card says sooner than an issue does.
    public static func cardWarnings(_ issues: [HealthIssue], waiting: [PolicyDelivery.Waiting]) -> [HealthIssue] {
        let sent = waiting.map { HealthIssue.changeNotReceived(since: $0.since, grant: $0.grant) }
        return sent + issues.filter { $0.flagsCard && !sent.contains($0) }
    }

    /// `energy`: the phone's newest energy report (`lastHeard`).
    public static func issues(latest: Heartbeat?, lastFireAt: Date?, energy: EnergyReport? = nil, now: Date, staleHours: Int = 3,
                              wakingStartMinute: Int = 7 * 60, wakingEndMinute: Int = 22 * 60,
                              delivery: [PolicyDelivery.Waiting] = [],
                              calendar: Calendar = .current) -> [HealthIssue] {
        let undelivered = delivery.filter { now.timeIntervalSince($0.since) > deliveryWarning }
            .map { HealthIssue.changeNotReceived(since: $0.since, grant: $0.grant) }
        guard let latest else {
            return (lastFireAt == nil ? [.neverReported] : []) + undelivered
        }
        var issues: [HealthIssue] = []
        switch latest.authStatus {
        case dataAccessStatus: break
        case "approved": issues.append(.dataAccessLost)
        default: issues.append(.notAuthorized(status: latest.authStatus))
        }
        // The wake alarm's: the Enforcer re-registers its own at every wake.
        let missing = latest.expectedActivities.filter { !EnforcementActivity.owns($0) && !latest.activeActivities.contains($0) }
        if !missing.isEmpty {
            issues.append(.activitiesMissing(missing))
        }
        let lastHeard = Self.lastHeard(latest: latest, lastFireAt: lastFireAt, energy: energy) ?? latest.at
        let parts = calendar.dateComponents([.hour, .minute], from: now)
        let minuteOfDay = parts.hour! * 60 + parts.minute!
        let waking = minuteOfDay >= wakingStartMinute && minuteOfDay < wakingEndMinute
        if waking, now.timeIntervalSince(lastHeard) > Double(staleHours) * 3600 {
            issues.append(.stale(since: lastHeard))
        }
        if latest.backlogCount >= backlogWarning {
            issues.append(.backlog(latest.backlogCount))
        }
        for permission in DevicePermission.allCases where permission.state(in: latest) == .denied {
            // Low Power Mode reports Background App Refresh as off too; that's reported as itself.
            if permission == .backgroundRefresh, latest.lowPowerMode == true { continue }
            issues.append(.permissionDenied(permission))
        }
        if latest.lowPowerMode == true {
            issues.append(.lowPowerMode)
        }
        // Only from builds that send their fetch (an older one's nil `wife360Places` says nothing), and only while
        // places are watched; a heartbeat with places clears it.
        if latest.location != nil, (latest.wife360Places ?? 0) == 0, let fetch = latest.wife360Fetch,
           let since = fetch.withoutPlacesSince, now.timeIntervalSince(since) > wife360Grace {
            issues.append(.noWife360Places(since: since, reason: fetch.worked ? "Wife360 has none" : fetch.outcome))
        }
        return issues + undelivered
    }
}
