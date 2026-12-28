import Foundation

/// What a kid used lately, for the last hour on their card, or today when the hour had none (PLAN.md "The Kids
/// screen").
public struct RecentUse: Sendable, Hashable {
    public struct Item: Sendable, Hashable, Identifiable {
        public var id: UUID
        public var minutes: Int
    }

    /// Apps and websites with at least half a minute, most used first.
    public var items: [Item]
    /// All of it together, never more than the window lasts.
    public var minutes: Int
    /// The whole day so far, not the last hour (`forCard`).
    public private(set) var isToday = false

    /// The card's: the last hour's use, or the day's so far when the hour has none.
    /// - Parameters:
    ///   - blocks: today's, and yesterday's too when the last hour reaches past midnight.
    ///   - dayStart: today's midnight.
    public static func forCard(blocks: [UsageBlock], dayStart: Date, now: Date,
                               counts: (UUID) -> Bool = { _ in true }) -> RecentUse {
        let hour = RecentUse(blocks: blocks, window: DateInterval(start: now.addingTimeInterval(-3600), end: now),
                             counts: counts)
        if hour.minutes > 0 { return hour }
        var today = RecentUse(blocks: blocks, window: DateInterval(start: dayStart, end: now), counts: counts)
        today.isToday = true
        return today
    }

    /// - Parameters:
    ///   - blocks: the days' blocks (`DayTimeline.blocks`): yesterday's too when the window reaches past midnight.
    ///   - window: the stretch that counts. A block partly in it counts by the share of it that is.
    ///   - counts: false for what no list shows (apps in the Hidden category).
    public init(blocks: some Sequence<UsageBlock>, window: DateInterval, counts: (UUID) -> Bool = { _ in true }) {
        var seconds: [UUID: Double] = [:]
        for block in blocks where counts(block.itemID) {
            let length = block.end.timeIntervalSince(block.start)
            let share = if length > 0 {
                max(0, min(block.end, window.end).timeIntervalSince(max(block.start, window.start))) / length
            } else {
                window.contains(block.start) ? 1.0 : 0
            }
            // A browser's time on a website is the site's, which has blocks of its own.
            seconds[block.itemID, default: 0] += block.ownSeconds * share
        }
        let most = Int((window.duration / 60).rounded())
        let rounded = { (seconds: Double) in min(most, Int((seconds / 60).rounded())) }
        items = seconds.filter { $0.value >= 30 }
            .sorted { ($0.value, $1.key.uuidString) > ($1.value, $0.key.uuidString) }
            .map { Item(id: $0.key, minutes: rounded($0.value)) }
        minutes = rounded(seconds.values.reduce(0, +))
    }
}
