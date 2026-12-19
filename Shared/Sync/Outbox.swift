import Foundation
import ThymeCore

/// Uploads App Group outbox files, which the ledger files track.
enum Outbox {
    /// Uploads the latest version of each record the ledger doesn't list yet, then records it there. Then drops
    /// records that went up more than `OutboxCompaction.keepDays` ago from both files, when enough have.
    /// - Parameter versioned: the outbox rewrites records (items), so the ledger lists versions, not ids.
    /// - Parameter date: when a record happened, for how long it's kept; nil keeps none once uploaded (nothing but the
    ///   upload reads the outbox).
    /// - Parameter step: what to call this outbox in `progress`, which says where an upload failed or stopped.
    static func send<T: CloudRecordable & Identifiable>(_ file: JSONLinesFile<T>, ledger: JSONLinesFile<UUID>,
                                                        versioned: Bool = false, date: ((T) -> Date)?,
                                                        to store: CloudStore, step: String,
                                                        progress: UploadProgress) async throws -> Int
                                                        where T.ID == UUID {
        func key(_ value: T) -> UUID { versioned ? OutboxPending.version(of: value) : value.id }
        let lines = file.readAll()
        let uploaded = ledger.readAll()
        let values = OutboxPending.pending(lines, uploaded: uploaded, key: key)
        progress.begin(step, records: values.count)
        try await store.save(values)
        let keys = values.map(key)
        try ledger.append(contentsOf: keys)
        compact(file, ledger: ledger, lines: lines, uploaded: uploaded + keys, key: key, date: date)
        return values.count
    }

    /// Compacts the outbox when `lines` and `uploaded` (the files as just read, with what just went up) show enough
    /// to drop. The compaction itself reads both files again, under the outbox's lock.
    static func compact<T: Identifiable & Codable & Sendable>(_ file: JSONLinesFile<T>, ledger: JSONLinesFile<UUID>,
                                                              lines: [T], uploaded: [UUID], key: (T) -> UUID,
                                                              date: ((T) -> Date)?, now: Date = Date())
                                                              where T.ID == UUID {
        let cutoff = OutboxCompaction.cutoff(now: now)
        func isOld(_ value: T) -> Bool { date.map { $0(value) < cutoff } ?? true }
        let plan = OutboxCompaction.plan(lines, uploaded: uploaded, key: key, isOld: isOld)
        guard plan.isWorthIt(of: lines.count) else { return }
        try? OutboxCompaction.compact(file, ledger: ledger, key: key, isOld: isOld)
    }
}
