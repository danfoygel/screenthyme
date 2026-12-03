import Foundation

/// The parent's Alerts screen in five parts (PLAN.md §15.18): parents' edits, kids' requests for more time, the
/// alerts kids' phones send, the apps and websites kids used for the first time, and the family's bug reports. Each
/// part counts what's new since this phone last showed it (`AlertSeen`), leaving out what this parent did.
public enum AlertFeedKind: String, CaseIterable, Codable, Sendable {
    case edits, requests, alerts, newApps, bugs

    public var title: String {
        switch self {
        case .edits: "Edits"
        case .requests: "Requests"
        case .alerts: "Alerts"
        case .newApps: "New"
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
    /// The Alerts part's alerts: not about a request for more time (those sent with a request, or with the kid's own
    /// approval of one, are the Requests part's), and not a first use of an app or website (the New part's).
    public static func alerts(_ alerts: some Sequence<AlertRecord>, requests: some Collection<TimeRequest>,
                              grants: some Collection<TimeGrant>, rules: [UUID: Rule]) -> [AlertRecord] {
        alerts.filter { alert in
            !isNewApp(alert, rules: rules) && TimeRequest.sent(with: alert, from: requests) == nil
                && TimeGrant.selfApproved(with: alert, from: grants) == nil
        }
    }

    /// The New part's alerts: a kid's first use of an app or website.
    public static func newApps(_ alerts: some Sequence<AlertRecord>, rules: [UUID: Rule]) -> [AlertRecord] {
        alerts.filter { isNewApp($0, rules: rules) }
    }

    /// Whether the alert is a "New app used" rule's (`RuleCondition.newApp`): a first use, which names its app or
    /// website. A rule since deleted is no longer known, so then its words tell (`RuleEngine.firstUse`).
    public static func isNewApp(_ alert: AlertRecord, rules: [UUID: Rule]) -> Bool {
        guard let ruleID = alert.ruleID, alert.itemID != nil else { return false }
        if let rule = rules[ruleID] { return rule.condition == .newApp }
        return alert.body.hasPrefix(RuleEngine.firstUse)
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

    private enum CodingKeys: CodingKey { case dates }

    /// A part added since the dates were saved starts where the part it came out of was, as it was when they were
    /// read: New's alerts were under Alerts, so an update doesn't make them all new. Filled in here, not at each
    /// read, so marking Alerts seen before New is first opened doesn't mark New's seen too.
    public init(from decoder: Decoder) throws {
        dates = try decoder.container(keyedBy: CodingKeys.self).decode([AlertFeedKind: Date].self, forKey: .dates)
        if dates[.newApps] == nil, let alerts = dates[.alerts] { dates[.newApps] = alerts }
    }

    public func seen(_ kind: AlertFeedKind) -> Date { dates[kind] ?? .distantPast }

    public mutating func markSeen(_ kind: AlertFeedKind, at date: Date) {
        dates[kind] = Swift.max(seen(kind), date)
    }
}
