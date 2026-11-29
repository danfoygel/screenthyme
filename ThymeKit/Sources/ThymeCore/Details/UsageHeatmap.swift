import Foundation

/// When in the week the phone, or one app, is used: the average use in each hour of each weekday over the last four
/// weeks. Apple's samples fall within one hour each (`Sampler`), so a sample counts in its start's hour, and one day's
/// hour counts at most an hour: samples counted twice can't raise it past that. An hour is averaged over the days the
/// phone reported any use, up to now: a day without reports is unknown, not unused, and today's later hours haven't
/// happened yet. Given where the phone was (`PlaceStay`s), each hour also names the place with the most use in it.
public struct UsageHeatmap: Sendable, Hashable {
    public struct Cell: Sendable, Hashable {
        /// `Calendar`'s weekday: 1 is Sunday.
        public var weekday: Int
        public var hour: Int
        /// Average seconds of use in that hour; nil when no reported day covers it.
        public var seconds: Double?
        /// The reported days the average is over.
        public var days: Int
        /// Where most of the hour's use was, when it's one of the heat map's `places`; nil for another place, no
        /// use, or a heat map without places.
        public var whereabouts: Whereabouts?

        public init(weekday: Int, hour: Int, seconds: Double?, days: Int, whereabouts: Whereabouts? = nil) {
            self.weekday = weekday
            self.hour = hour
            self.seconds = seconds
            self.days = days
            self.whereabouts = whereabouts
        }
    }

    public static let days = 28

    /// By weekday (index 0 is Sunday), then hour.
    public var cells: [[Cell]]
    /// The days out of the last 28, today too, the phone reported on.
    public var reportedDays: Int
    /// The busiest hour's average.
    public var max: Double
    /// The places with the most use over the whole span, most first, at most `topPlaces`: they get colours. Empty
    /// without stays.
    public var places: [Whereabouts]

    public static let topPlaces = 5

    public init(cells: [[Cell]], reportedDays: Int, places: [Whereabouts] = []) {
        self.cells = cells
        self.reportedDays = reportedDays
        self.places = places
        max = cells.joined().compactMap(\.seconds).max() ?? 0
    }

    public var isEmpty: Bool { max == 0 }

    public func cell(weekday: Int, hour: Int) -> Cell { cells[weekday - 1][hour] }

    /// The busiest hour of the week; nil when nothing was used.
    public var busiest: Cell? {
        cells.joined().filter { ($0.seconds ?? 0) > 0 }.max { ($0.seconds ?? 0) < ($1.seconds ?? 0) }
    }

    /// From each day's samples (all the kid's, any app), counting the ones `counts` picks. With `stays` (where the
    /// phone was over those days), each sample's seconds are shared out by how much of it each stay covers, from the
    /// first stay on and only on days with one: before then, or on a day the phone said nothing (location off), where it
    /// was isn't known, which isn't while moving.
    public static func build(today: DayKey, now: Date, calendar: Calendar = .current, stays: [PlaceStay]? = nil,
                             samples: (DayKey) -> [UsageSample], counts: (UsageSample) -> Bool) -> UsageHeatmap {
        var seconds = Array(repeating: Array(repeating: 0.0, count: 24), count: 7)
        var byPlace = Array(repeating: Array(repeating: [Whereabouts: Double](), count: 24), count: 7)
        var placeTotals: [Whereabouts: Double] = [:]
        var covered = Array(repeating: Array(repeating: 0, count: 24), count: 7)
        var reportedDays = 0
        let placesFrom = stays?.map(\.start).min()
        for back in 0..<Self.days {
            let day = today.adding(days: -back, calendar: calendar)
            let all = samples(day)
            guard !all.isEmpty else { continue }
            reportedDays += 1
            let start = day.start(in: calendar)
            let weekday = calendar.component(.weekday, from: start) - 1
            for hour in 0..<24 {
                guard let hourStart = calendar.date(byAdding: .hour, value: hour, to: start), hourStart < now else { break }
                covered[weekday][hour] += 1
            }
            let dayStays = stays.map { PlaceStays.clip($0, to: DateInterval(start: start, end: day.end(in: calendar))) }
                .flatMap { $0.isEmpty ? nil : $0 }
            var byHour = [Int: [Int: Double]]()
            for sample in all where counts(sample) && sample.seconds > 0 {
                let parts = calendar.dateComponents([.weekday, .hour], from: sample.start)
                byHour[parts.weekday! - 1, default: [:]][parts.hour!, default: 0] += sample.seconds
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
                let top = byPlace[weekday][hour].filter { $0.value > 0 }
                    .max { a, b in a.value != b.value ? a.value < b.value : order[a.key]! > order[b.key]! }?.key
                return Cell(weekday: weekday + 1, hour: hour, seconds: days == 0 ? nil : seconds[weekday][hour] / Double(days),
                            days: days, whereabouts: top.flatMap { places.contains($0) ? $0 : nil })
            }
        }
        return UsageHeatmap(cells: cells, reportedDays: reportedDays, places: places)
    }

    /// The minutes in an hour where each level from 2 to 4 starts.
    public static let levelMinutes = [5.0, 15, 30]

    /// How dark a cell is drawn, GitHub's way: 0 for no use, then 1 to 4 by fixed bands of minutes in the hour (under
    /// 5, 5 to 15, 15 to 30, 30 or more), so one busy hour doesn't make every other one look the same.
    public func level(_ cell: Cell) -> Int {
        guard let seconds = cell.seconds, seconds > 0 else { return 0 }
        return 1 + Self.levelMinutes.filter { seconds >= $0 * 60 }.count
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
