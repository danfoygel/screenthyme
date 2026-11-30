import Foundation

/// When in the week the phone, or one app, is used: the average use in each hour of each weekday over a chosen span
/// (`Range`: the last week, 4 weeks, year, or since the first reported day). Apple's samples fall within one hour each (`Sampler`), so a sample counts in its start's hour, and one day's
/// hour counts at most an hour: samples counted twice can't raise it past that. An hour is averaged over the days the
/// phone reported any use, up to now: a day without reports is unknown, not unused, and today's later hours haven't
/// happened yet. Given where the phone was (`PlaceStay`s), each hour also names the place with the most use in it, when
/// where the phone was is known for at least half of that use.
/// The grid also counts other things by the hour, with their own level bands (`PickupHeatmap`).
public struct UsageHeatmap: Sendable, Hashable {
    public struct Cell: Sendable, Hashable {
        /// `Calendar`'s weekday: 1 is Sunday.
        public var weekday: Int
        public var hour: Int
        /// The hour's average: seconds of use, or the count a `PickupHeatmap` counts. Nil when no reported day covers it.
        public var value: Double?
        public var seconds: Double? {
            get { value }
            set { value = newValue }
        }
        /// The reported days the average is over.
        public var days: Int
        /// Whether where the phone was is known for at least half of the hour's use, over the span. False with no
        /// use, or in a heat map without places.
        public var isPlaced: Bool
        /// Where most of the hour's use was, when it `isPlaced` and that's one of the heat map's `places`; nil for
        /// another place, a location not known, no use, or a heat map without places.
        public var whereabouts: Whereabouts?

        public init(weekday: Int, hour: Int, seconds: Double?, days: Int, isPlaced: Bool = false,
                    whereabouts: Whereabouts? = nil) {
            self.weekday = weekday
            self.hour = hour
            self.value = seconds
            self.days = days
            self.isPlaced = isPlaced || whereabouts != nil
            self.whereabouts = whereabouts
        }

        public init(weekday: Int, hour: Int, value: Double?, days: Int) {
            self.init(weekday: weekday, hour: hour, seconds: value, days: days)
        }
    }

    /// The span a heat map covers. Whole weeks, so every weekday gets the same number of days.
    public enum Range: String, CaseIterable, Sendable {
        case week, month, year, allTime

        public var title: String {
            switch self {
            case .week: "Week"
            case .month: "Month"
            case .year: "Year"
            case .allTime: "All time"
            }
        }

        /// "in the last 4 weeks", for "No use …".
        public var period: String {
            switch self {
            case .week: "in the last week"
            case .month: "in the last 4 weeks"
            case .year: "in the last year"
            case .allTime: "yet"
            }
        }

        /// The days it covers, today too. All time reaches back to `first`, the first day with samples (nil: none,
        /// so just today), at most `maxDays`.
        public func days(today: DayKey, first: DayKey?, calendar: Calendar = .current) -> Int {
            switch self {
            case .week: return 7
            case .month: return UsageHeatmap.days
            case .year: return 364
            case .allTime:
                guard let first, first < today else { return 1 }
                let back = calendar.dateComponents([.day], from: first.start(in: calendar), to: today.start(in: calendar)).day ?? 0
                return Swift.min(back + 1, UsageHeatmap.maxDays)
            }
        }
    }

    public static let days = 28
    /// All time's limit, three years, so a long history can't make building it slow.
    public static let maxDays = 3 * 364

    /// By weekday (index 0 is Sunday), then hour.
    public var cells: [[Cell]]
    /// The days it covers, today too.
    public var spanDays: Int
    /// The days out of `spanDays` the phone reported on.
    public var reportedDays: Int
    /// The busiest hour's average.
    public var max: Double
    /// The places with the most use over the whole span, most first, at most `topPlaces`: they get colours. Empty
    /// without stays.
    public var places: [Whereabouts]

    /// Where each level from 2 to 4 starts, in the cells' units.
    public var thresholds: [Double]

    public static let topPlaces = 5

    public init(cells: [[Cell]], reportedDays: Int, spanDays: Int = Self.days, places: [Whereabouts] = [],
                thresholds: [Double] = Self.levelMinutes.map { $0 * 60 }) {
        self.cells = cells
        self.reportedDays = reportedDays
        self.spanDays = spanDays
        self.places = places
        self.thresholds = thresholds
        max = cells.joined().compactMap(\.value).max() ?? 0
    }

    public var isEmpty: Bool { max == 0 }

    public func cell(weekday: Int, hour: Int) -> Cell { cells[weekday - 1][hour] }

    /// The busiest hour of the week; nil when nothing was used.
    public var busiest: Cell? {
        cells.joined().filter { ($0.value ?? 0) > 0 }.max { ($0.value ?? 0) < ($1.value ?? 0) }
    }

    /// Counts a reported day's hours before `until` as covered (`covered` by weekday, index 0 is Sunday, then hour):
    /// later hours haven't happened yet, or weren't reported.
    static func cover(_ covered: inout [[Int]], day: DayKey, until: Date, calendar: Calendar) {
        let start = day.start(in: calendar)
        let weekday = calendar.component(.weekday, from: start) - 1
        for hour in 0..<24 {
            guard let hourStart = calendar.date(byAdding: .hour, value: hour, to: start), hourStart < until else { break }
            covered[weekday][hour] += 1
        }
    }

    /// From each day's samples (all the kid's, any app) over the last `days` days, today too, counting the ones
    /// `counts` picks. With `stays` (where the phone was over those days), each sample's seconds are shared out by how
    /// much of it each stay covers, from the first stay on and only on days with one: before then, or on a day the
    /// phone said nothing (location off), where it was isn't known, which isn't while moving. An hour names a place
    /// only when that share-out covers at least half of its use, so a few placed minutes can't colour a square that's
    /// mostly use from before location sharing.
    public static func build(today: DayKey, now: Date, days: Int = Self.days, calendar: Calendar = .current,
                             stays: [PlaceStay]? = nil,
                             samples: (DayKey) -> [UsageSample], counts: (UsageSample) -> Bool) -> UsageHeatmap {
        var seconds = Array(repeating: Array(repeating: 0.0, count: 24), count: 7)
        var byPlace = Array(repeating: Array(repeating: [Whereabouts: Double](), count: 24), count: 7)
        // Each hour's use before the one-hour cap, to compare its placed share with.
        var used = Array(repeating: Array(repeating: 0.0, count: 24), count: 7)
        var placeTotals: [Whereabouts: Double] = [:]
        var covered = Array(repeating: Array(repeating: 0, count: 24), count: 7)
        var reportedDays = 0
        let placesFrom = stays?.map(\.start).min()
        for back in 0..<Swift.max(days, 1) {
            let day = today.adding(days: -back, calendar: calendar)
            let all = samples(day)
            guard !all.isEmpty else { continue }
            reportedDays += 1
            let start = day.start(in: calendar)
            cover(&covered, day: day, until: now, calendar: calendar)
            let dayStays = stays.map { PlaceStays.clip($0, to: DateInterval(start: start, end: day.end(in: calendar))) }
                .flatMap { $0.isEmpty ? nil : $0 }
            var byHour = [Int: [Int: Double]]()
            for sample in all where counts(sample) && sample.seconds > 0 {
                let parts = calendar.dateComponents([.weekday, .hour], from: sample.start)
                byHour[parts.weekday! - 1, default: [:]][parts.hour!, default: 0] += sample.seconds
                used[parts.weekday! - 1][parts.hour!] += sample.seconds
                if let dayStays, let placesFrom, sample.start >= placesFrom {
                    for (whereabouts, share) in PlaceStays.shares(start: sample.start, end: sample.end, stays: dayStays) {
                        byPlace[parts.weekday! - 1][parts.hour!][whereabouts, default: 0] += sample.seconds * share
                        placeTotals[whereabouts, default: 0] += sample.seconds * share
                    }
                }
            }
            for (weekday, hours) in byHour {
                for (hour, used) in hours { seconds[weekday][hour] += Swift.min(used, 3600) }
            }
        }
        // Most use first; ties by kind (the family's places, other locations, while moving), then id, so it's stable.
        let ranked = placeTotals.filter { $0.value > 0 }.sorted { a, b in
            a.value != b.value ? a.value > b.value : a.key.order < b.key.order
        }.map(\.key)
        let order = Dictionary(uniqueKeysWithValues: ranked.enumerated().map { ($1, $0) })
        let places = Array(ranked.prefix(topPlaces))
        let cells = (0..<7).map { weekday in
            (0..<24).map { hour in
                let days = covered[weekday][hour]
                let placed = byPlace[weekday][hour].values.reduce(0, +)
                let isPlaced = placed > 0 && placed * 2 >= used[weekday][hour]
                let top = !isPlaced ? nil : byPlace[weekday][hour].filter { $0.value > 0 }
                    .max { a, b in a.value != b.value ? a.value < b.value : order[a.key]! > order[b.key]! }?.key
                return Cell(weekday: weekday + 1, hour: hour, seconds: days == 0 ? nil : seconds[weekday][hour] / Double(days),
                            days: days, isPlaced: isPlaced, whereabouts: top.flatMap { places.contains($0) ? $0 : nil })
            }
        }
        return UsageHeatmap(cells: cells, reportedDays: reportedDays, spanDays: Swift.max(days, 1), places: places)
    }

    /// The minutes in an hour where each level from 2 to 4 starts.
    public static let levelMinutes = [5.0, 15, 30]

    /// How dark a cell is drawn, GitHub's way: 0 for no use, then 1 to 4 by fixed bands (`thresholds`; for use,
    /// minutes in the hour: under 5, 5 to 15, 15 to 30, 30 or more), so one busy hour doesn't make every other one look
    /// the same.
    public func level(_ cell: Cell) -> Int {
        guard let value = cell.value, value > 0 else { return 0 }
        return 1 + thresholds.filter { value >= $0 }.count
    }

    /// One level's range of an hour's average, in the cells' units, for the legend: level 0 is none, level 1 is above
    /// 0 and under the first threshold, and the last has no upper end.
    public struct Band: Sendable, Equatable {
        public var level: Int
        /// Where it starts (0 for levels 0 and 1).
        public var from: Double
        /// Where the next level starts; nil for level 0 and the last level.
        public var to: Double?
    }

    /// Every level `level(_:)` can give, lowest first.
    public var bands: [Band] {
        let starts = [0.0] + thresholds
        return [Band(level: 0, from: 0, to: nil)] + starts.indices.map { index in
            Band(level: index + 1, from: starts[index], to: index + 1 < starts.count ? starts[index + 1] : nil)
        }
    }
}

extension Whereabouts {
    /// For ordering ties: the family's places by id, then other locations, then while moving.
    var order: String {
        switch self {
        case let .place(id): "0\(id.uuidString)"
        case .elsewhere: "1"
        case .unknown: "2"
        }
    }
}
