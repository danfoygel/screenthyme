import Foundation

/// How far a full re-fetch of the family zone has come, and about how long it has left, for the Syncing notice.
/// CloudKit sends a zone's changes oldest first and never says how many there are, so progress is how far the pages'
/// change dates have come toward now, and the time left is the change time still to come at the recent pages' pace.
public struct RebuildProgress: Codable, Sendable, Equatable {
    /// One kept page, for the pace.
    public struct Page: Codable, Sendable, Equatable {
        /// Wall-clock seconds from asking for the page to having kept it.
        public var seconds: Double
        /// Change time the page moved through, in seconds: its newest change date minus the newest before it.
        public var span: Double
    }

    /// Pages and records kept since counting began (with this re-fetch, or with the build that took it over).
    public private(set) var pages = 0
    public private(set) var records = 0
    /// The oldest change date since counting began, and the newest: how far the re-fetch has come.
    public private(set) var firstChange: Date?
    public private(set) var lastChange: Date?
    /// The last `window` pages.
    public private(set) var recent: [Page] = []

    static let window = 20

    public init() {}

    /// A page of `count` records, changed from `earliest` through `latest`, kept `seconds` after it was asked for.
    public mutating func add(records count: Int, from earliest: Date?, through latest: Date?, seconds: Double) {
        pages += 1
        records += count
        if let earliest { firstChange = min(firstChange ?? earliest, earliest) }
        guard let latest else { return }
        let before = lastChange ?? firstChange ?? latest
        recent.append(Page(seconds: max(0, seconds), span: max(0, latest.timeIntervalSince(before))))
        if recent.count > Self.window { recent.removeFirst(recent.count - Self.window) }
        lastChange = max(lastChange ?? latest, latest)
    }

    /// How much of the change time from the first page to `now` the re-fetch has come through, 0 to 1.
    public func fraction(now: Date) -> Double? {
        guard let first = firstChange, let last = lastChange, now > first else { return nil }
        return min(1, max(0, last.timeIntervalSince(first) / now.timeIntervalSince(first)))
    }

    /// Seconds left while the app is open: the change time still to come over the change time a second of fetching
    /// goes through. That pace is the median of the recent pages': a page can wait minutes while iOS has the app
    /// suspended, and one such page would otherwise make the estimate hours. Nil until three pages show a pace.
    public func remaining(now: Date) -> TimeInterval? {
        guard let last = lastChange else { return nil }
        let paces = recent.filter { $0.seconds > 0 }.map { $0.span / $0.seconds }.sorted()
        guard paces.count >= 3 else { return nil }
        let pace = paces.count % 2 == 1
            ? paces[paces.count / 2]
            : (paces[paces.count / 2 - 1] + paces[paces.count / 2]) / 2
        guard pace > 0 else { return nil }
        return max(0, now.timeIntervalSince(last)) / pace
    }

    /// "About 25 min", "About 1 h 10 min", "Under a minute": the time left, for the notice.
    public static func describe(remaining seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes < 1 { return "Under a minute" }
        if minutes < 60 { return "About \(minutes) min" }
        let rest = minutes % 60
        return "About \(minutes / 60) h" + (rest == 0 ? "" : " \(rest) min")
    }
}
