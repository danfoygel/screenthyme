import Foundation

/// The time axis of a kid's page (PLAN.md "A kid's page"): 6 AM to midnight, wider when the phone was used before.
public struct DayAxis: Sendable, Hashable {
    public struct Tick: Sendable, Hashable {
        public var at: Date
        /// Every third hour of the clock, which gets a label (but not at the axis's ends) and a taller tick.
        public var isMajor: Bool
    }

    public let span: DateInterval
    /// Every hour, the ends too.
    public let ticks: [Tick]

    static let firstHour = 6

    /// - Parameter use: when the phone was in use that day.
    public init(day: DateInterval, use: some Sequence<DateInterval>, calendar: Calendar = .current) {
        let usual = calendar.date(bySettingHour: Self.firstHour, minute: 0, second: 0, of: day.start) ?? day.start
        let earliest = use.map(\.start).min().flatMap { calendar.dateInterval(of: .hour, for: $0)?.start } ?? usual
        let start = min(max(day.start, min(usual, earliest)), day.end)
        span = DateInterval(start: start, end: day.end)
        var ticks: [Tick] = []
        var at = start
        while at <= day.end {
            ticks.append(Tick(at: at, isMajor: calendar.component(.hour, from: at) % 3 == 0))
            at += 3600
        }
        self.ticks = ticks
    }

    /// The labeled ticks: the major ones inside the axis.
    public var labels: [Date] { ticks.filter { $0.isMajor && $0.at > span.start && $0.at < span.end }.map(\.at) }

    /// Where `date` is along the axis, 0 to 1.
    public func fraction(_ date: Date) -> Double {
        span.duration > 0 ? min(1, max(0, date.timeIntervalSince(span.start) / span.duration)) : 0
    }

    /// Minutes of use in each hour of the axis, by its start, from the day's in-use stretches (`InUseStrip`).
    public func hourlyMinutes(_ stretches: [InUseStretch]) -> [(hour: Date, minutes: Double)] {
        ticks.dropLast().map { tick in
            let end = tick.at + 3600
            let seconds = stretches.reduce(0.0) { sum, stretch in
                sum + max(0, min(stretch.end, end).timeIntervalSince(max(stretch.start, tick.at))) * stretch.intensity
            }
            return (tick.at, min(60, seconds / 60))
        }
    }
}

extension UsageBlock {
    /// Whether an app's row draws the block: a browser's that was all a website's is drawn on the website's row alone.
    public var isOwnUse: Bool { ownSeconds >= min(30, seconds / 2) }
}
