import Foundation

/// What a kid's day changes to next, for their card (PLAN.md "The Kids screen"): the end of the Downtime that's on, or
/// the next Downtime or scheduled policy to start.
public struct UpNext: Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        case downtimeEnds, downtimeStarts, policyStarts
    }

    public var kind: Kind
    /// The Downtime window's name or the scheduled policy's.
    public var name: String
    public var at: Date

    public init(kind: Kind, name: String, at: Date) {
        self.kind = kind
        self.name = name
        self.at = at
    }

    /// Nothing further off than this is next.
    static let horizon: TimeInterval = 24 * 3600

    /// - Parameter now: the mode in effect at `date` (nil without a schedule). A scheduled policy that would start while
    ///   an override or a mode above it is on isn't next: it wouldn't take effect then. Geofences aren't checked.
    public static func next(policy: Policy, now: ModeNow?, at date: Date, calendar: Calendar = .current) -> UpNext? {
        guard policy.enabled else { return nil }
        if let (window, interval) = policy.downtime.lazy.filter(\.isWholePhone)
            .compactMap({ window in window.daily.occurrence(containing: date, calendar: calendar).map { (window, $0) } }).first {
            return UpNext(kind: .downtimeEnds, name: window.name, at: interval.end)
        }
        let today = calendar.startOfDay(for: date)
        let days = [today, calendar.date(byAdding: .day, value: 1, to: today)!]
        func starts(_ time: ModeTime) -> [Date] {
            days.compactMap { time.occurrence(startingOn: $0, calendar: calendar)?.start }
                .filter { $0 > date && $0.timeIntervalSince(date) <= horizon }
        }
        var next = policy.downtime.flatMap { window in
            starts(ModeTime(startMinute: window.startMinute, endMinute: window.endMinute, weekdays: window.weekdays))
                .map { UpNext(kind: .downtimeStarts, name: window.name, at: $0) }
        }
        let modes = policy.schedule.modes
        let current = now?.inEffect.flatMap { slot in modes.firstIndex { $0.id == slot.mode.id }.map { ($0, slot.end) } }
        for (index, mode) in modes.enumerated() {
            for start in mode.times.flatMap(starts) {
                if let override = now?.override, override.end.map({ start < $0 }) ?? true { continue }
                if let current, index >= current.0, start < current.1 { continue }
                next.append(UpNext(kind: .policyStarts, name: mode.name, at: start))
            }
        }
        return next.min { $0.at < $1.at }
    }
}
