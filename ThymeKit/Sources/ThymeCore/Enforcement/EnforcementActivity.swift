import Foundation

/// The names of the Enforcer's DeviceActivity activities (PLAN.md §15.2). Everything else is the wake alarm's (or the
/// retired `tm`'s).
public enum EnforcementActivity {
    /// One per Downtime window: `dt.<id8>`, or `dt.<id8>.a` and `.b` for a window across midnight.
    public static let downtimePrefix = "dt."
    /// One per limit with an event: `lim.<id8>`.
    public static let limitPrefix = "lim."
    /// Re-applies the plan when a "one more minute" runs out (PLAN.md §15.5).
    public static let extraMinute = "om.end"
    /// Re-applies the plan when a mandatory break ends (PLAN.md §15.13).
    public static let breakEnd = "brk.end"
    /// Re-applies the plan when the schedule changes the family policy in effect (PLAN.md "Family policies").
    public static let modeChange = "mode.next"

    public static func owns(_ activity: String) -> Bool {
        activity.hasPrefix(downtimePrefix) || activity.hasPrefix(limitPrefix) || activity == extraMinute
            || activity == breakEnd || activity == modeChange
    }
}

/// A kid phone's schedules, from its heartbeat, as one word or what's off: the wake alarm's and the Enforcer's
/// expected activities against the ones iOS has registered.
public enum ScheduleStatus: Sendable, Hashable {
    /// No wake alarm yet (monitoring never started).
    case notStarted
    /// Exactly the expected schedules are running.
    case on
    /// Some differ. `wakeAlarmStopped`: the wake alarm is among the missing; `missing`: the Enforcer's that are;
    /// `extra`: running but not expected (a retired `tm`, say).
    case differs(wakeAlarmStopped: Bool, missing: Int, extra: Int)

    public init(active: [String], expected: [String]) {
        let active = Set(active), expected = Set(expected)
        let wakeAlarm = expected.filter { !EnforcementActivity.owns($0) }
        guard !wakeAlarm.isEmpty else {
            self = .notStarted
            return
        }
        let missing = expected.subtracting(active), extra = active.subtracting(expected)
        if missing.isEmpty, extra.isEmpty {
            self = .on
        } else {
            self = .differs(wakeAlarmStopped: !wakeAlarm.isSubset(of: active),
                            missing: missing.filter(EnforcementActivity.owns).count, extra: extra.count)
        }
    }

    public var label: String {
        switch self {
        case .notStarted: "not started"
        case .on: "on"
        case let .differs(wakeAlarmStopped, missing, extra):
            ([wakeAlarmStopped ? "wake alarm stopped" : nil,
              missing > 0 ? "\(missing) missing" : nil,
              extra > 0 ? "\(extra) extra" : nil] as [String?]).compactMap { $0 }.joined(separator: ", ")
        }
    }
}
