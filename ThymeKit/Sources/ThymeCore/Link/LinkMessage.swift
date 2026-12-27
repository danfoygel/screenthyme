import Foundation

public enum LinkRole: String, Codable, Sendable {
    case kid, parent
}

/// The first message each phone sends on a connection.
public struct LinkHello: Codable, Sendable, Hashable {
    public static let currentVersion = 1

    public var version: Int
    public var role: LinkRole
    /// On a kid phone: the kid it captures for.
    public var kidID: UUID?
    /// "Emma", "Parent A": for status lines.
    public var name: String
    /// Fresh for each connection; both phones' nonces make that connection's keys.
    public var nonce: Data
    public var sentAt: Date

    public init(role: LinkRole, kidID: UUID?, name: String, nonce: Data = LinkHello.makeNonce(), sentAt: Date = Date()) {
        self.version = Self.currentVersion
        self.role = role
        self.kidID = kidID
        self.name = name
        self.nonce = nonce
        self.sentAt = sentAt
    }

    public static func makeNonce() -> Data {
        Data((0..<32).map { _ in UInt8.random(in: .min ... .max) })
    }
}

/// Records one phone sends another: what the other phone would otherwise fetch from CloudKit. A kid phone sends its
/// usage, heartbeat, alerts, requests for more time (and its own approvals of them) and one more minute; a parent phone
/// sends that kid's rules, policy, the family policies its schedule uses, and answers.
/// Every record has the same id it has in CloudKit, so the CloudKit copy that arrives later just overwrites it.
public struct LinkBundle: Codable, Sendable, Hashable {
    public var kids: [Kid] = []
    public var items: [TrackedItem] = []
    public var epochs: [LadderEpoch] = []
    public var fires: [UsageFire] = []
    public var samples: [UsageSample] = []
    public var heartbeats: [Heartbeat] = []
    public var alerts: [AlertRecord] = []
    public var requests: [TimeRequest] = []
    public var ruleSets: [RuleSet] = []
    public var policies: [Policy] = []
    public var grants: [TimeGrant] = []
    /// Optional, so a bundle from a build without it still opens.
    public var extraMinutes: [ExtraMinuteUse]?
    /// Optional, so a bundle from a build without it still opens.
    public var limitsReached: [LimitReached]?
    /// Optional, so a bundle from a build without it still opens.
    public var limitGoalDays: [LimitGoalDay]?
    /// Parent controls (`ParentUnlock`), sent at once rather than every 15 s, and never filtered. Optional, so a bundle
    /// from a build without it still opens.
    public var unlock: [LinkUnlock]?
    /// What the kid's phone has taken in (`PolicyReceipt`), for parents' phones on builds that don't read it from the
    /// heartbeat. Optional, so a bundle from a build without it still opens.
    public var receipts: [PolicyReceipt]?
    /// The kid phone's own build (`BuildCheck`). Optional, so a bundle from a build without it still opens.
    public var phoneBuilds: [PhoneBuild]?
    /// The family policies the kid's schedule uses (`familyPolicies(for:from:)`), deleted ones too, so a utilization
    /// change reaches the kid without the internet. The family's, not one kid's: `only(kid:)` keeps them all, and the
    /// kid's phone keeps only the ones its own schedule uses (`KidSync.saveFamilyPolicies`). Optional, so a bundle
    /// from a build without it still opens.
    public var familyPolicies: [FamilyPolicy]?
    /// The sender is about to close this connection (a kid app's background wake is over): the other phone closes it
    /// too and dials again. Closing a Bluetooth channel from the kid's side alone goes unnoticed. Never filtered, not
    /// a record. Optional, so a bundle from a build without it still opens.
    public var bye: Bool?
    /// This `bye` answers the other phone's, so the sender got everything before it (`LinkSentLedger`). Two that
    /// cross prove nothing. Never filtered. Optional, so a bundle from a build without it still opens.
    public var answersBye: Bool?

    public init() {}

    public var isEmpty: Bool { count == 0 }

    public var count: Int {
        kids.count + items.count + epochs.count + fires.count + samples.count + heartbeats.count + alerts.count
            + requests.count + ruleSets.count + policies.count + grants.count
            + (extraMinutes?.count ?? 0) + (limitsReached?.count ?? 0) + (limitGoalDays?.count ?? 0) + (unlock?.count ?? 0) + (receipts?.count ?? 0)
            + (phoneBuilds?.count ?? 0) + (familyPolicies?.count ?? 0)
    }

    /// The family policies `policy`'s schedule uses (Default's and every mode's), as `all` has them, deleted ones too
    /// (the kid's phone then stops enforcing one), by id.
    public static func familyPolicies(for policy: Policy?, from all: [UUID: FamilyPolicy]) -> [FamilyPolicy] {
        (policy?.schedule.familyPolicyIDs ?? []).compactMap { all[$0] }.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    /// Keeps only the records about one kid: a phone accepts nothing about other kids from a peer.
    public func only(kid: UUID) -> LinkBundle {
        var copy = self
        copy.kids = kids.filter { $0.id == kid }
        copy.items = items.filter { $0.kidID == kid }
        copy.epochs = epochs.filter { $0.kidID == kid }
        copy.fires = fires.filter { $0.kidID == kid }
        copy.samples = samples.filter { $0.kidID == kid }
        copy.heartbeats = heartbeats.filter { $0.kidID == kid }
        copy.alerts = alerts.filter { $0.kidID == kid }
        copy.requests = requests.filter { $0.kidID == kid }
        copy.ruleSets = ruleSets.filter { $0.kidID == kid }
        copy.policies = policies.filter { $0.kidID == kid }
        copy.grants = grants.filter { $0.kidID == kid }
        copy.extraMinutes = extraMinutes?.filter { $0.kidID == kid }
        copy.limitsReached = limitsReached?.filter { $0.kidID == kid }
        copy.limitGoalDays = limitGoalDays?.filter { $0.kidID == kid }
        copy.receipts = receipts?.filter { $0.kidID == kid }
        copy.phoneBuilds = phoneBuilds?.filter { $0.kidID == kid && $0.role == .kid }
        // `familyPolicies` are the family's, kept as they are.
        return copy
    }
}

/// What each other phone is known to have, across connections, so a kid phone woken for a few seconds sends only
/// what changed. A connection's filter counts only once the other phone confirmed it got everything (its `bye` in
/// answer to ours): one that drops mid-bundle sends it all again next time. In memory only, since a filter's
/// hashes hold for one process.
public struct LinkSentLedger: Sendable {
    private var confirmed: [String: LinkSentFilter] = [:]

    public init() {}

    /// Where a new connection to this phone starts.
    public func filter(for phone: String) -> LinkSentFilter {
        confirmed[phone] ?? LinkSentFilter()
    }

    /// The other phone has what this connection's filter saw.
    public mutating func confirm(_ filter: LinkSentFilter, for phone: String) {
        confirmed[phone] = filter
    }
}

/// What a connection already carried, so later bundles hold only new or changed records.
public struct LinkSentFilter: Sendable {
    private var sent: [String: Int] = [:]

    public init() {}

    public mutating func unsent(_ bundle: LinkBundle) -> LinkBundle {
        var out = LinkBundle()
        out.kids = filter(bundle.kids, "Kid", id: \.id)
        out.items = filter(bundle.items, "TrackedItem", id: \.id)
        out.epochs = filter(bundle.epochs, "LadderEpoch", id: \.id)
        out.fires = filter(bundle.fires, "UsageFire", id: \.id)
        out.samples = filter(bundle.samples, "UsageSample", id: \.id)
        out.heartbeats = filter(bundle.heartbeats, "Heartbeat", id: \.id)
        out.alerts = filter(bundle.alerts, "Alert", id: \.id)
        out.requests = filter(bundle.requests, "TimeRequest", id: \.id)
        // A rule set's date changes every time one is built; only its rules matter.
        out.ruleSets = filter(bundle.ruleSets, "RuleSet", id: \.kidID, content: { Set($0.rules) })
        out.policies = filter(bundle.policies, "Policy", id: \.kidID)
        out.grants = filter(bundle.grants, "TimeGrant", id: \.requestID)
        out.unlock = bundle.unlock
        out.bye = bundle.bye
        out.answersBye = bundle.answersBye
        out.extraMinutes = bundle.extraMinutes.map { filter($0, "ExtraMinuteUse", id: \.id) }
        out.limitsReached = bundle.limitsReached.map { filter($0, "LimitReached", id: \.id) }
        out.limitGoalDays = bundle.limitGoalDays.map { filter($0, "LimitGoalDay", id: \.id) }
        out.receipts = bundle.receipts.map { filter($0, "PolicyReceipt", id: \.kidID) }
        // Saved again each day with only `seenAt` changed; that alone needn't go again.
        out.phoneBuilds = bundle.phoneBuilds.map { filter($0, "PhoneBuild", id: \.id, content: { $0.build }) }
        out.familyPolicies = bundle.familyPolicies.map { filter($0, "FamilyPolicy", id: \.id) }
        return out
    }

    /// Forgets everything, so the next bundle is sent in full (after the peer reconnects).
    public mutating func reset() {
        sent = [:]
    }

    private mutating func filter<T: Hashable>(_ values: [T], _ type: String, id: (T) -> UUID) -> [T] {
        filter(values, type, id: id, content: { $0 })
    }

    private mutating func filter<T, C: Hashable>(_ values: [T], _ type: String, id: (T) -> UUID,
                                                 content: (T) -> C) -> [T] {
        values.filter { value in
            let key = "\(type).\(id(value).uuidString)"
            let hash = content(value).hashValue
            guard sent[key] != hash else { return false }
            sent[key] = hash
            return true
        }
    }
}
