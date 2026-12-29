import Foundation

/// What a kid used lately, for the last hour on their card, or today when the phone wasn't used in it (PLAN.md "The Kids
/// screen").
public struct RecentUse: Sendable, Hashable {
    public struct Item: Sendable, Hashable, Identifiable {
        public var id: UUID
        public var minutes: Int
    }

    /// Apps and websites with at least half a minute (any use at all, on a card whose hour has none that long), most
    /// used first.
    public var items: [Item]
    /// All of it together, never more than the window lasts.
    public var minutes: Int
    /// The whole day so far, not the last hour (`forCard`).
    public private(set) var isToday = false
    /// The card's last hour when the phone was used in it but no listed app's use says for how long (app reports
    /// behind the wake fires, or only hidden apps): there's no figure to show, not even a small one.
    public var isUnknown: Bool { !isToday && items.isEmpty && minutes == 0 }

    /// The card's: the last hour's use, or the day's so far when the phone wasn't used in the hour. However brief the
    /// use, it stays the last hour, as the card says it was used then (`isUnknown` when nothing says how long).
    /// - Parameters:
    ///   - blocks: today's, and yesterday's too when the last hour reaches past midnight.
    ///   - lastUsed: when the phone was last seen in use, as the card says it.
    ///   - dayStart: today's midnight.
    public static func forCard(blocks: [UsageBlock], lastUsed: Date?, dayStart: Date, now: Date,
                               counts: (UUID) -> Bool = { _ in true }) -> RecentUse {
        let window = DateInterval(start: now.addingTimeInterval(-3600), end: now)
        var hour = RecentUse(blocks: blocks, window: window, counts: counts)
        if hour.items.isEmpty { hour = RecentUse(blocks: blocks, window: window, atLeast: 0, counts: counts) }
        if !hour.items.isEmpty || lastUsed.map({ $0 > window.start }) == true { return hour }
        var today = RecentUse(blocks: blocks, window: DateInterval(start: dayStart, end: now), counts: counts)
        today.isToday = true
        return today
    }

    /// - Parameters:
    ///   - blocks: the days' blocks (`DayTimeline.blocks`): yesterday's too when the window reaches past midnight.
    ///   - window: the stretch that counts. A block partly in it counts by the share of it that is.
    ///   - atLeast: the seconds an app needs to be listed.
    ///   - counts: false for what no list shows (apps in the Hidden category).
    public init(blocks: some Sequence<UsageBlock>, window: DateInterval, atLeast: Double = 30,
                counts: (UUID) -> Bool = { _ in true }) {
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
        items = seconds.filter { $0.value > 0 && $0.value >= atLeast }
            .sorted { ($0.value, $1.key.uuidString) > ($1.value, $0.key.uuidString) }
            .map { Item(id: $0.key, minutes: rounded($0.value)) }
        minutes = rounded(seconds.values.reduce(0, +))
    }
}
