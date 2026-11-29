import Foundation

/// The parent's Alerts screen in four parts (PLAN.md §15.18): parents' edits, kids' requests for more time, the
/// alerts kids' phones send, and the family's bug reports. Each part counts what's new since this phone last showed
/// it (`AlertSeen`), leaving out what this parent did.
public enum AlertFeedKind: String, CaseIterable, Codable, Sendable {
    case edits, requests, alerts, bugs

    public var title: String {
        switch self {
        case .edits: "Edits"
        case .requests: "Requests"
        case .alerts: "Alerts"
        case .bugs: "Bugs"
        }
    }
}

/// One line in a part of the feed, for counting what's new.
public struct AlertFeedItem: Sendable, Hashable {
    public var at: Date
    /// Who made it, when a parent did; nil for what a kid's phone sent.
    public var by: String?
    /// Made on this phone, whoever's name is on it (a bug report filed here).
    public var isMine: Bool

    public init(at: Date, by: String? = nil, isMine: Bool = false) {
        self.at = at
        self.by = by
        self.isMine = isMine
    }
}

public enum AlertFeed {
    /// The alerts that aren't about a request for more time: those sent with a request, or with the kid's own
    /// approval of one, are the Requests part's.
    public static func alerts(_ alerts: some Sequence<AlertRecord>, requests: some Collection<TimeRequest>,
                              grants: some Collection<TimeGrant>) -> [AlertRecord] {
        alerts.filter { TimeRequest.sent(with: $0, from: requests) == nil && TimeGrant.selfApproved(with: $0, from: grants) == nil }
    }

    /// What's new: after `seen`, not in the future (a temporary change that's still to change back), and not this
    /// parent's (`me`) own.
    public static func unseen(_ items: some Sequence<AlertFeedItem>, seen: Date, me: String?, now: Date) -> Int {
        items.filter { isNew($0, seen: seen, me: me, now: now) }.count
    }

    public static func isNew(_ item: AlertFeedItem, seen: Date, me: String?, now: Date) -> Bool {
        item.at > seen && item.at <= now && !item.isMine && (me == nil || item.by != me)
    }
}

/// When this phone last showed each part of the feed. Kept on the phone: each parent has their own.
public struct AlertSeen: Codable, Sendable, Equatable {
    public private(set) var dates: [AlertFeedKind: Date]

    /// A first start counts everything before `now` as seen, so the history so far isn't all new.
    public init(now: Date) {
        dates = Dictionary(uniqueKeysWithValues: AlertFeedKind.allCases.map { ($0, now) })
    }

    public func seen(_ kind: AlertFeedKind) -> Date { dates[kind] ?? .distantPast }

    public mutating func markSeen(_ kind: AlertFeedKind, at date: Date) {
        dates[kind] = Swift.max(seen(kind), date)
    }
}
