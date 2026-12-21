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
        /// Each item's seconds (`CategoryUsage.seconds(days:items:)`), less the weeks its use was its website's.
        public var seconds: [UUID: Double]

        public init(seconds: [UUID: Double] = [:]) {
            self.seconds = seconds
        }
    }

    /// A kid's tally over `range` to `today`, from `days` (the kid's samples, by day), added up a week at a time
    /// (7-day windows back from today; the oldest may be shorter). In each week an app's use counts as its website's,
    /// and is left out, as `WebMirror` decides for the kid's phone, which looks at one week: its time fell inside
    /// Safari's or another app's that week, or, in the latest week only, the last import of Apple's apps list
    /// (`lastImport`) shows it isn't installed. So the week's thresholds keep their meaning in a longer range, and an
    /// app deleted lately keeps the use it had while installed.
    public static func tally(days: [DayKey: [UsageSample]], items: [UUID: TrackedItem], range: CategoryRange,
                             today: DayKey, lastImport: Date?) -> KidTally {
        let first = range.first(today: today)
        var mirror = WebMirror()
        for (day, samples) in days where day >= first && day <= today { mirror.add(samples, items: items) }
        var seconds: [UUID: Double] = [:]
        var end = today
        while end >= first {
            let week = (0..<WebMirror.days).map { end.adding(days: -$0) }.filter { $0 >= first }
            let mirrored = end == today ? mirror.mirrored(items: items, today: today, lastImport: lastImport)
                : mirror.mirrored(items: items, today: end)
            for (id, used) in CategoryUsage.seconds(days: week.map { days[$0] ?? [] }, items: items)
            where !mirrored.contains(id) {
                seconds[id, default: 0] += used
            }
            end = end.adding(days: -WebMirror.days)
        }
        return KidTally(seconds: seconds)
    }
}
