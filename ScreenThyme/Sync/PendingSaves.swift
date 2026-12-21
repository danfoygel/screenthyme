import CloudKit
import Foundation

/// Records a parent phone saved without the internet, kept and retried on every refresh (PLAN.md §17). An answer given
/// to a kid nearby, offline, must still reach CloudKit: for the other parent, and for the kid's phone, which looks for
/// its answer there until it has one.
enum PendingSaves {
    private static let url = URL.applicationSupportDirectory.appending(path: "pending-saves.data")

    /// Saves now, or keeps the records for later when there's no network. Other errors are thrown as before. A save
    /// that goes through drops kept copies of the same records: some have fixed names (`RuleSet.<kid id>`,
    /// `FamilyPlaces`), and a retry of an older copy would overwrite the newer one.
    static func save(_ records: [CKRecord], to store: CloudStore) async throws {
        do {
            try await store.save(records: records)
            forget(Set(records.map(\.recordID)))
        } catch let error as CKError where error.isOffline {
            keep(records)
        }
    }

    static func save<T: CloudRecordable>(_ values: [T], to store: CloudStore) async throws {
        try await save(values.map { try $0.record(in: store.zoneID) }, to: store)
    }

    /// Policies wait in `PolicySaves` and `FamilyPolicySaves`, with the copy they started from.
    static var count: Int { load().count + PolicySaves.count + FamilyPolicySaves.count }

    /// Sends what's kept; keeps it again if still offline.
    static func retry(store: CloudStore) async {
        await PolicySaves.retry(store: store)
        await FamilyPolicySaves.retry(store: store)
        let records = load()
        guard !records.isEmpty else { return }
        try? FileManager.default.removeItem(at: url)
        do {
            try await save(records, to: store)
        } catch {
            // Rejected for good (e.g. the family changed): nothing to retry.
        }
    }

    /// Later saves of a record replace earlier ones.
    private static func keep(_ records: [CKRecord]) {
        var kept = Dictionary(load().map { ($0.recordID, $0) }, uniquingKeysWith: { _, new in new })
        for record in records { kept[record.recordID] = record }
        write(Array(kept.values))
    }

    private static func forget(_ ids: Set<CKRecord.ID>) {
        let kept = load()
        let left = kept.filter { !ids.contains($0.recordID) }
        if left.count < kept.count { write(left) }
    }

    private static func write(_ records: [CKRecord]) {
        guard !records.isEmpty else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        guard let data = try? NSKeyedArchiver.archivedData(withRootObject: records, requiringSecureCoding: true)
        else { return }
        try? data.write(to: url, options: .atomic)
    }

    private static func load() -> [CKRecord] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return unarchive(data)
    }

    /// The classes inside an archived record, its values' included. `unarchivedArrayOfObjects(ofClass: CKRecord.self)`
    /// refuses the dictionary a record keeps its values in, so every load came back empty: nothing was retried, the
    /// count read 0 and each offline save replaced the one before.
    static let archivedClasses: [AnyClass] = [NSArray.self, NSDictionary.self, NSMutableDictionary.self, CKRecord.self,
                                              CKRecord.ID.self, CKRecordZone.ID.self, NSString.self, NSData.self,
                                              NSDate.self, NSNumber.self]

    static func unarchive(_ data: Data) -> [CKRecord] {
        (try? NSKeyedUnarchiver.unarchivedObject(ofClasses: archivedClasses, from: data)) as? [CKRecord] ?? []
    }
}

extension CKError {
    /// No network (or iCloud busy): worth retrying later, not worth an alert.
    var isOffline: Bool {
        [.networkUnavailable, .networkFailure, .serviceUnavailable, .requestRateLimited, .zoneBusy].contains(code)
    }
}
