import Foundation

/// What a kid's phone has taken in (PLAN.md §15.17): the policy it stores, by the `updatedAt` a parent saved it with,
/// and the answers to requests for more time it applied. It goes in every heartbeat (`Heartbeat.receipt`), and parents'
/// phones compare it with what they saved (`PolicyDelivery`). On each change it still goes as a record of its own too,
/// one per kid, overwritten: parents' phones on builds from before it was in the heartbeat read only that, and would warn
/// that every change hasn't arrived.
public struct PolicyReceipt: Codable, Sendable, Hashable, Identifiable {
    public struct Grant: Codable, Sendable, Hashable {
        public var requestID: UUID
        public var appliedAt: Date

        public init(requestID: UUID, appliedAt: Date) {
            self.requestID = requestID
            self.appliedAt = appliedAt
        }
    }

    public var kidID: UUID
    public var id: UUID { kidID }
    /// When the phone last changed it.
    public var at: Date
    /// The stored policy's `updatedAt`; nil while the phone has none.
    public var policyUpdatedAt: Date?
    /// When that policy arrived; nil when the phone can't tell (it had it before it sent receipts).
    public var policyReceivedAt: Date?
    /// Answers applied in the last `keepDays` days.
    public var grants: [Grant]

    /// How long applied answers are kept: the change history shows older ones without saying whether they arrived.
    public static let keepDays = 3

    public init(kidID: UUID, at: Date, policyUpdatedAt: Date?, policyReceivedAt: Date?, grants: [Grant]) {
        self.kidID = kidID
        self.at = at
        self.policyUpdatedAt = policyUpdatedAt
        self.policyReceivedAt = policyReceivedAt
        self.grants = grants
    }

    /// `previous` brought up to the phone's stored policy and its applied answers, or nil when that changes nothing.
    /// A first receipt doesn't know when its policy arrived.
    public static func noting(_ previous: PolicyReceipt?, kidID: UUID, policyUpdatedAt: Date?,
                              applied: [AppliedGrant], now: Date) -> PolicyReceipt? {
        let cutoff = now.addingTimeInterval(-Double(keepDays) * 86400)
        var grants = (previous?.grants ?? []).filter { $0.appliedAt >= cutoff }
        let known = Set(grants.map(\.requestID))
        grants += applied.filter { !known.contains($0.grant.requestID) }
            .map { Grant(requestID: $0.grant.requestID, appliedAt: $0.appliedAt) }
        var receivedAt = previous?.policyReceivedAt
        if let previous, policyUpdatedAt != previous.policyUpdatedAt { receivedAt = policyUpdatedAt == nil ? nil : now }
        let receipt = PolicyReceipt(kidID: kidID, at: now, policyUpdatedAt: policyUpdatedAt,
                                    policyReceivedAt: receivedAt, grants: grants)
        if let previous, previous.policyUpdatedAt == policyUpdatedAt, previous.grants == grants { return nil }
        return receipt
    }

    /// The newer of a phone's heartbeat's receipt and its own record, which older builds send alone.
    public static func latest(heartbeat: Heartbeat?, record: PolicyReceipt?) -> PolicyReceipt? {
        guard let carried = heartbeat?.receipt, let record else { return heartbeat?.receipt ?? record }
        return record.at > carried.at ? record : carried
    }

    public func applied(_ requestID: UUID) -> Grant? {
        grants.first { $0.requestID == requestID }
    }
}

/// Whether something a parent sent has reached the kid's phone.
public enum DeliveryStatus: Sendable, Hashable {
    /// Arrived; at nil when the phone can't tell when.
    case onPhone(at: Date?)
    case waiting(since: Date)
    /// The phone sends no receipts (a build from before them), or the answer is older than they keep.
    case unknown
}

/// Compares what parents sent a kid's phone with its `PolicyReceipt` (PLAN.md §15.17).
public enum PolicyDelivery {
    /// A change or an approval that hasn't reached the phone.
    public struct Waiting: Sendable, Hashable {
        public var since: Date
        /// The approval's request; nil for the policy.
        public var grant: UUID?
    }

    public struct Status: Sendable, Hashable {
        /// The latest save of the policy; nil when there's none.
        public var policy: DeliveryStatus?
        /// Each parent's answer (not the kid's own approvals), by request.
        public var grants: [UUID: DeliveryStatus]
        /// The latest save and today's approvals (not ended early) that aren't on the phone yet, oldest first.
        public var waiting: [Waiting]

        /// What has waited longer than `interval` at `now`.
        public func waiting(longerThan interval: TimeInterval, now: Date) -> [Waiting] {
            waiting.filter { now.timeIntervalSince($0.since) > interval }
        }
    }

    /// `policy` is the latest saved (a parent's mirror), `grants` the kid's answers, `requests` the kid's requests (by
    /// id). The kid's phone fetches answers only to today's requests (`KidSync.openRequests`), so only those can wait.
    public static func status(policy: Policy?, receipt: PolicyReceipt?, grants: some Sequence<TimeGrant>,
                              requests: [UUID: TimeRequest], now: Date, calendar: Calendar = .current) -> Status {
        var status = Status(policy: nil, grants: [:], waiting: [])
        if let policy {
            if let receipt {
                if let stored = receipt.policyUpdatedAt, !policy.updatedAt.isLaterSave(than: stored) {
                    // Also when this mirror is behind the phone.
                    status.policy = .onPhone(at: receipt.policyReceivedAt)
                } else {
                    status.policy = .waiting(since: policy.updatedAt)
                    status.waiting.append(Waiting(since: policy.updatedAt, grant: nil))
                }
            } else {
                status.policy = .unknown
            }
        }
        let today = DayKey(now, calendar: calendar)
        for grant in grants where !grant.isSelfApproved {
            guard let receipt else { status.grants[grant.requestID] = .unknown; continue }
            if let applied = receipt.applied(grant.requestID) {
                status.grants[grant.requestID] = .onPhone(at: applied.appliedAt)
            } else if let request = requests[grant.requestID], DayKey(request.at, calendar: calendar) == today {
                status.grants[grant.requestID] = .waiting(since: grant.at)
                if grant.approved, grant.endedAt == nil {
                    status.waiting.append(Waiting(since: grant.at, grant: grant.requestID))
                }
            } else {
                // A day's requests end with it: the phone no longer fetches their answers.
                status.grants[grant.requestID] = .unknown
            }
        }
        status.waiting.sort { $0.since < $1.since }
        return status
    }
}
