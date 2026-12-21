import CloudKit
import Foundation
import ThymeCore

/// Saves a family policy without losing another parent's save made since this phone's copy (`FamilyPolicy.merging`),
/// as `PolicySaves` does for a kid's policy: it starts from the server's record and saves only if that's still the
/// latest (`.ifServerRecordUnchanged`), merging again when it isn't. Saves made offline wait here with the copy they
/// started from, so they merge onto whatever is newer when they're sent. Saves run one at a time, in order: each tap on
/// a policy's screen saves, and a save started from the copy the one before it made must find that copy in iCloud.
enum FamilyPolicySaves {
    private static let url = URL.applicationSupportDirectory.appending(path: "pending-family-policies.json")
    private static let attempts = 3

    private struct Pending: Codable {
        var ours: FamilyPolicy
        var base: FamilyPolicy?
    }

    /// The save under way, which the next one waits for.
    @MainActor private static var last: Task<Void, Never>?

    /// Saves `ours`, which this phone made from `base` (its copy then; nil for a policy it added), after the saves
    /// before it, and returns the policy saved: `ours`, or merged with another phone's save. Offline, keeps it for
    /// `retry` and returns `ours`.
    @MainActor @discardableResult
    static func save(_ ours: FamilyPolicy, base: FamilyPolicy?, store: CloudStore) async throws -> FamilyPolicy {
        let previous = last
        let task = Task { @MainActor in
            await previous?.value
            return try await saveNow(ours, base: base, store: store)
        }
        last = Task { _ = try? await task.value }
        return try await task.value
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

    /// A save kept for the same policy is folded in: `ours` already holds its edit, so it goes from that save's base
    /// and replaces it.
    private static func saveNow(_ ours: FamilyPolicy, base: FamilyPolicy?, store: CloudStore) async throws -> FamilyPolicy {
        let base = load()[ours.id].map(\.base) ?? base
        do {
            let saved = try await send(ours, base: base, store: store)
            drop(ours.id)
            return saved
        } catch let error as CKError where error.isOffline {
            keep(Pending(ours: ours, base: base))
            return ours
        }
    }

    private static func send(_ ours: FamilyPolicy, base: FamilyPolicy?, store: CloudStore) async throws -> FamilyPolicy {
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
            let policy = FamilyPolicy.toSave(ours, base: base, server: FamilyPolicy.decode(record))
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

    /// A later save of a policy replaces the earlier one but keeps its base: the copy the first offline edit started
    /// from.
    private static func keep(_ entry: Pending) {
        var pending = load()
        pending[entry.ours.id] = Pending(ours: entry.ours, base: pending[entry.ours.id]?.base ?? entry.base)
        guard let data = try? JSONEncoder.thyme.encode(pending) else { return }
        try? data.write(to: url, options: .atomic)
    }

    private static func drop(_ id: UUID) {
        var pending = load()
        guard pending.removeValue(forKey: id) != nil else { return }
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
