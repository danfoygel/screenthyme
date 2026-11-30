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
        case .day: "today"
        case .week: "in the last week"
        case .month: "in the last month"
        case .year: "in the last year"
        case .allTime: "yet"
        }
    }

    /// All time's limit, so a long history can't make walking the days slow.
    public static let maxDays = 3 * 365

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
