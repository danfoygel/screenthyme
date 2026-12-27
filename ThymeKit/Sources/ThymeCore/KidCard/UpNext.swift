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

    /// Downtime here is the whole phone's: a window for only some apps leaves the rest of the phone as it is.
    /// - Parameter now: the mode in effect at `date` (nil without a schedule).
    public static func next(policy: Policy, now: ModeNow?, at date: Date, calendar: Calendar = .current) -> UpNext? {
        guard policy.enabled else { return nil }
        let windows = policy.downtime.filter(\.isWholePhone)
        if let (window, interval) = windows.lazy
            .compactMap({ window in window.daily.occurrence(containing: date, calendar: calendar).map { (window, $0) } }).first {
            return UpNext(kind: .downtimeEnds, name: window.name, at: interval.end)
        }
        let today = calendar.startOfDay(for: date)
        let days = [today, calendar.date(byAdding: .day, value: 1, to: today)!]
        let downtime = windows.flatMap { window in
            let time = ModeTime(startMinute: window.startMinute, endMinute: window.endMinute, weekdays: window.weekdays)
            return days.compactMap { time.occurrence(startingOn: $0, calendar: calendar)?.start }
                .filter { isAhead($0, of: date) }
                .map { UpNext(kind: .downtimeStarts, name: window.name, at: $0) }
        }
        let mode = nextMode(schedule: policy.schedule, now: now, at: date, days: days, calendar: calendar)
        return (downtime + [mode].compactMap { $0 }).min { $0.at < $1.at }
    }

    private static func isAhead(_ moment: Date, of date: Date) -> Bool {
        moment > date && moment.timeIntervalSince(date) <= horizon
    }

    /// The next scheduled policy to take effect: at its start, or when the override or the mode above it that's on then
    /// ends. Geofences of modes yet to start aren't checked; one the phone is outside now (`ModeNow.elsewhere`) is
    /// left out until its time ends.
    private static func nextMode(schedule: Schedule, now: ModeNow?, at date: Date, days: [Date],
                                 calendar: Calendar) -> UpNext? {
        var moments = Set(days.flatMap { schedule.slots(on: $0, calendar: calendar) }.flatMap { [$0.start, $0.end] })
        if let override = now?.override {
            guard let end = override.end else { return nil }
            moments = moments.filter { $0 > end }.union([end])
        }
        var current = now?.inEffect?.mode.id
        for moment in moments.sorted() where isAhead(moment, of: date) {
            let mode = schedule.scheduled(at: moment, calendar: calendar).map(\.mode).first { mode in
                !(now?.elsewhere ?? []).contains { $0.scheduled.mode.id == mode.id && moment < $0.scheduled.end }
            }
            if let mode, mode.id != current { return UpNext(kind: .policyStarts, name: mode.name, at: moment) }
            current = mode?.id
        }
        return nil
    }
}
