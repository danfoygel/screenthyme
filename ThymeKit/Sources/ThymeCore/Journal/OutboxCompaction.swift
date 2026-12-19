import Foundation

/// Keeps a kid phone's outboxes (alerts, requests, extra minutes, limits reached, self-approvals, place events, new
/// items) from growing for the life of the install: records that went up and are older than `keepDays` leave the
/// outbox, then their ledger lines leave the ledger. Parents keep everything in CloudKit. On the kid's phone, an app's
/// details read them for the last 30 days (`AppDetails.usageDays`), the nearby link for 2, and the places test screen
/// for the day it shows; the Day timeline (`KidTimelineView`, `.thisPhone`) pages back without a limit, so a day more
/// than `keepDays` back shows its use (journal, sample day files) without its limits reached, one more minutes,
/// requests or alerts. Answers come from the grant history, which isn't compacted.
public enum OutboxCompaction {
    /// Days of uploaded records an outbox keeps.
    public static let keepDays = 31

    /// The oldest time an uploaded record is kept from.
    public static func cutoff(now: Date) -> Date {
        now.addingTimeInterval(-Double(keepDays) * 24 * 60 * 60)
    }

    /// What a compaction drops: every line of these records, and these ledger entries.
    public struct Plan: Sendable, Equatable {
        public var records: Set<UUID> = []
        public var ledger: Set<UUID> = []
        /// Lines of the outbox that go.
        public var lines = 0

        public var isEmpty: Bool { lines == 0 }

        /// Worth rewriting the files for: enough lines go, or most of them.
        public func isWorthIt(of total: Int) -> Bool {
            lines >= 20 || (lines > 0 && lines * 2 >= total)
        }
    }

    /// The records whose latest version went up (`OutboxPending` says it isn't pending) and is old (`isOld`), with
    /// every ledger entry of any of their versions.
    /// - Parameters:
    ///   - key: the ledger entry for a line, as in `OutboxPending.pending`.
    ///   - isOld: whether a record is past keeping; an outbox nothing reads but the upload (items) says always.
    public static func plan<T: Identifiable>(_ lines: [T], uploaded: [UUID], key: (T) -> UUID,
                                             isOld: (T) -> Bool) -> Plan where T.ID == UUID {
        let pending = Set(OutboxPending.pending(lines, uploaded: uploaded, key: key).map(\.id))
        var latest: [UUID: T] = [:]
        for value in lines { latest[value.id] = value }
        var plan = Plan()
        plan.records = Set(latest.values.filter { !pending.contains($0.id) && isOld($0) }.map(\.id))
        for value in lines where plan.records.contains(value.id) {
            plan.lines += 1
            plan.ledger.insert(key(value))
        }
        return plan
    }

    /// Drops the records `plan` picks from the outbox, then their entries from the ledger, each under the lock its
    /// appends take. The plan is made from the outbox as it is under its lock, so a version appended meanwhile stays.
    /// In that order: should the second step not happen, a ledger entry for a record that's gone is ignored, while a
    /// record without its entry would go up again. Returns what went.
    @discardableResult
    public static func compact<T: Identifiable & Codable & Sendable>(_ outbox: JSONLinesFile<T>,
                                                                      ledger: JSONLinesFile<UUID>,
                                                                      key: (T) -> UUID,
                                                                      isOld: (T) -> Bool) throws -> Plan
        where T.ID == UUID {
        var plan = Plan()
        try outbox.rewrite { lines in
            plan = Self.plan(lines, uploaded: ledger.readAll(), key: key, isOld: isOld)
            return Set(lines.indices.filter { plan.records.contains(lines[$0].id) })
        }
        if !plan.isEmpty { try ledger.rewrite { !plan.ledger.contains($0) } }
        return plan
    }
}
