import Foundation

/// The family Categories screen's range (ScreenThyme › Settings › Categories): the last 7, 30 or 365 days of use,
/// rolling days counted back from today, today included.
public enum CategoryRange: Int, CaseIterable, Sendable, Identifiable {
    case week = 7
    case month = 30
    case year = 365

    public var id: Int { rawValue }

    /// The days it covers, today included.
    public var dayCount: Int { rawValue }

    /// The picker's name for it.
    public var title: String {
        switch self {
        case .week: "Week"
        case .month: "Month"
        case .year: "Year"
        }
    }

    /// Its days, newest first.
    public func days(today: DayKey) -> [DayKey] {
        (0..<dayCount).map { today.adding(days: -$0) }
    }

    /// Its first (oldest) day.
    public func first(today: DayKey) -> DayKey {
        today.adding(days: 1 - dayCount)
    }

    /// The day the screen's numbers start on when this phone holds less than the range: the first day any of the kids
    /// shown has samples for (`firstSampleDays`, nil for a kid with none), when that's after the range's first day; nil
    /// when the range is covered, or there are no samples at all.
    public func keptSince(today: DayKey, firstSampleDays: [DayKey?]) -> DayKey? {
        guard let earliest = firstSampleDays.compactMap({ $0 }).min(), earliest > first(today: today) else { return nil }
        return min(earliest, today)
    }
}

extension FamilyCategoryList {
    /// A kid's use over a range, for `KidUse`: worked out off the main thread from the kid's samples, since a year is
    /// 365 days of them.
    public struct KidTally: Sendable, Equatable {
        /// Each item's seconds (`CategoryUsage.seconds(days:items:)`).
        public var seconds: [UUID: Double]
        /// The kid's apps whose use was their website's (`WebMirror`), left out.
        public var mirrored: Set<UUID>

        public init(seconds: [UUID: Double] = [:], mirrored: Set<UUID> = []) {
            self.seconds = seconds
            self.mirrored = mirrored
        }
    }

    /// A kid's tally over `range` to `today`, from `days` (each one day's samples, any order). An app's use counts as
    /// its website's when it fell inside Safari's or another app's over the range (`WebMirror`'s overlap test), or when
    /// it was used in the last week and the last import of Apple's apps list (`lastImport`) shows it isn't installed.
    /// That second test only looks at the week, as it does on the kid's phone: an app deleted months ago was
    /// installed when it was used.
    public static func tally(days: [[UsageSample]], items: [UUID: TrackedItem], range: CategoryRange, today: DayKey,
                             lastImport: Date?) -> KidTally {
        var mirror = WebMirror()
        for samples in days { mirror.add(samples, items: items) }
        let overlapping = mirror.mirrored(items: items, today: today, days: range.dayCount)
        let notInstalled = mirror.mirrored(items: items, today: today, lastImport: lastImport)
        return KidTally(seconds: CategoryUsage.seconds(days: days, items: items),
                        mirrored: overlapping.union(notInstalled))
    }
}
