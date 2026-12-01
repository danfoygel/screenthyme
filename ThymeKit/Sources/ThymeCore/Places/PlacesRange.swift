import Foundation

/// How far back the Places screen looks: its map, visit counts and spots not named yet.
public enum PlacesRange: String, CaseIterable, Sendable {
    case day, week, month, year, allTime

    public var title: String {
        switch self {
        case .day: "Day"
        case .week: "Week"
        case .month: "Month"
        case .year: "Year"
        case .allTime: "All time"
        }
    }

    /// "in the last week", for "No visits reported …".
    public var period: String {
        switch self {
        case .day: "in the last 24 hours"
        case .week: "in the last week"
        case .month: "in the last month"
        case .year: "in the last year"
        case .allTime: "yet"
        }
    }

    /// All time's limit, so a long history can't make walking the days slow.
    public static let maxDays = 3 * 365

    /// How long before now a fixed range starts (a rolling window, not calendar days); nil for All time.
    public var window: TimeInterval? {
        switch self {
        case .day: 24 * 3600
        case .week: 7 * 24 * 3600
        case .month: 30 * 24 * 3600
        case .year: 365 * 24 * 3600
        case .allTime: nil
        }
    }

    /// When the range starts: `window` before `now`; nil for All time.
    public func since(now: Date) -> Date? {
        window.map { now.addingTimeInterval(-$0) }
    }

    /// Whether a visit overlaps the range: still there, or left at or after its start.
    public func includes(_ visit: PlaceEvent, now: Date) -> Bool {
        guard let since = since(now: now) else { return true }
        return (visit.departure ?? now) >= since
    }

    /// One event per visit, of those that overlap the range. `events` must reach back `LocationDay.lookbackDays`
    /// before the window's first day: a visit is filed under the day it began, and can still be open.
    public func visits(_ events: [PlaceEvent], now: Date) -> [PlaceEvent] {
        PlaceStays.visits(events).filter { includes($0, now: now) }
    }

    /// The first day it covers, today the last. Day is today alone; All time starts at `earliest`, the kid's first
    /// stored day (nil: none stored, so just today), at most `maxDays` back.
    public func first(today: DayKey, earliest: DayKey?) -> DayKey {
        switch self {
        case .day: return today
        case .week: return today.adding(days: -6)
        case .month: return today.adding(days: -29)
        case .year: return today.adding(days: -364)
        case .allTime:
            let limit = today.adding(days: -(Self.maxDays - 1))
            guard let earliest, earliest < today else { return today }
            return Swift.max(earliest, limit)
        }
    }
}
