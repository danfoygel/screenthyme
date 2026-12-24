import CloudKit
import Foundation
import ThymeCore

/// Saves a kid's policy without losing another parent's save made since this phone's copy (`Policy.merging`): it
/// starts from the server's record and saves only if that's still the latest (`.ifServerRecordUnchanged`), merging
/// again when it isn't. Every other record type is saved whole (`.allKeys`). Saves made offline wait here with the copy
/// they started from, so they merge onto whatever is newer when they're sent.
enum PolicySaves {
    private static let url = URL.applicationSupportDirectory.appending(path: "pending-policies.json")
    private static let attempts = 3

    private struct Pending: Codable {
        var ours: Policy
        var base: Policy?
    }

    /// Saves `ours`, which this phone made from `base` (its copy then, nil without one), and returns the policy saved:
    /// `ours`, or merged with a save from another phone. Offline, keeps it for `retry` and returns `ours`. A save kept
    /// for the same kid is folded in: `ours` already holds its edit, so it goes from that save's base and replaces it.
    @discardableResult
    static func save(_ ours: Policy, base: Policy?, store: CloudStore) async throws -> Policy {
        // The kept save's base when there is one, even nil (the kid had no policy then).
        let base = load()[ours.kidID].map(\.base) ?? base
        do {
            let saved = try await send(ours, base: base, store: store)
            drop(ours.kidID)
            return saved
        } catch let error as CKError where error.isOffline {
            keep(Pending(ours: ours, base: base))
            return ours
        }
    }

    static var count: Int { load().count }

    /// Sends what's kept; keeps it again if still offline.
    static func retry(store: CloudStore) async {
        let pending = load()
        guard !pending.isEmpty else { return }
        try? FileManager.default.removeItem(at: url)
        for entry in pending.values {
            // Rejected for good (e.g. the family changed): nothing to retry.
            _ = try? await save(entry.ours, base: entry.base, store: store)
        }
    }

    private static func send(_ ours: Policy, base: Policy?, store: CloudStore) async throws -> Policy {
        let id = try ours.record(in: store.zoneID).recordID
        var record: CKRecord
        do {
            record = try await store.database.record(for: id)
        } catch let error as CKError where error.code == .unknownItem {
            // The first save: create-only, so a first save from another phone at the same time is merged, not replaced.
            record = try ours.record(in: store.zoneID)
        }
        var lastError: Error?
        for _ in 0..<attempts {
            let policy = merged(ours, base: base, server: Policy.decode(record))
            try policy.write(to: record)
            let (results, _) = try await store.database.modifyRecords(saving: [record], deleting: [],
                                                                      savePolicy: .ifServerRecordUnchanged)
            switch results[id] {
            case .success?, nil:
                return policy
            case let .failure(error as CKError)? where error.code == .serverRecordChanged:
                lastError = error
                guard let server = error.serverRecord else { record = try await store.database.record(for: id); continue }
                record = server
            case let .failure(error)?:
                throw error
            }
        }
        throw lastError ?? CKError(.serverRecordChanged)
    }

    /// `ours` on top of the server's copy when another phone saved since `base`. The result is newer than both, so
    /// phones that already have either take it (a kid's phone takes only a newer one).
    private static func merged(_ ours: Policy, base: Policy?, server: Policy?) -> Policy {
        let now = Date().wholeMilliseconds
        guard let server, server.current(at: now) != base else { return ours }
        var policy = server.merging(ours, base: base ?? Policy(kidID: ours.kidID, updatedAt: .distantPast)).current(at: now)
        policy.updatedAt = ours.updatedAt
        // Nothing of another phone's to keep: ours as it is.
        guard policy != ours else { return ours }
        policy.updatedAt = max(now, ours.updatedAt, server.updatedAt).addingTimeInterval(1)
        return policy
    }

    /// A later save for a kid replaces the earlier one but keeps its base: the copy the first offline edit started from.
    private static func keep(_ entry: Pending) {
        var pending = load()
        pending[entry.ours.kidID] = Pending(ours: entry.ours, base: pending[entry.ours.kidID]?.base ?? entry.base)
        guard let data = try? JSONEncoder.thyme.encode(pending) else { return }
        try? data.write(to: url, options: .atomic)
    }

    private static func drop(_ kidID: UUID) {
        var pending = load()
        guard pending.removeValue(forKey: kidID) != nil else { return }
        if pending.isEmpty {
            try? FileManager.default.removeItem(at: url)
        } else if let data = try? JSONEncoder.thyme.encode(pending) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private static func load() -> [UUID: Pending] {
        guard let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder.thyme.decode([UUID: Pending].self, from: data)) ?? [:]
    }
}
