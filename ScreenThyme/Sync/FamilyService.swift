import CloudKit
import Foundation
import ThymeCore
import UIKit
import UserNotifications

/// Family zone, sharing and subscriptions (PLAN.md §4.3).
enum FamilyService {
    static var container: CKContainer { CKContainer(identifier: AppGroup.cloudContainer) }

    /// Parent A: creates the zone in their private database.
    static func createFamily() async throws -> FamilyLocation {
        let zone = CKRecordZone(zoneName: CloudStore.zoneName)
        _ = try await container.privateCloudDatabase.modifyRecordZones(saving: [zone], deleting: [])
        return FamilyLocation(zoneName: CloudStore.zoneName, ownerName: CKCurrentUserDefaultName, isOwner: true)
    }

    /// The zone-wide share Parent A sends to Parent B and each kid's Apple ID.
    static func share(for family: FamilyLocation) async throws -> CKShare {
        let store = CloudStore(family: family)
        let shareID = CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: store.zoneID)
        if let existing = try? await store.database.record(for: shareID) as? CKShare {
            return existing
        }
        let share = CKShare(recordZoneID: store.zoneID)
        share[CKShare.SystemFieldKey.title] = "ScreenThyme family"
        share.publicPermission = .none
        let (results, _) = try await store.database.modifyRecords(saving: [share], deleting: [])
        guard let saved = try results[share.recordID]?.get() as? CKShare else { throw CKError(.internalError) }
        return saved
    }

    static func accept(_ metadata: CKShare.Metadata) async throws -> FamilyLocation {
        _ = try await container.accept(metadata)
        let zoneID = metadata.share.recordID.zoneID
        return FamilyLocation(zoneName: zoneID.zoneName, ownerName: zoneID.ownerName, isOwner: false)
    }

    static let alertsSubscriptionID = "alerts-visible"

    /// Silent pushes for every zone change; on the owner's parent device also a visible push per Alert, built by
    /// CloudKit from the record's title/body without waking the app.
    static func installSubscriptions(family: FamilyLocation, isParent: Bool) async throws {
        let store = CloudStore(family: family)
        let silent = CKSubscription.NotificationInfo()
        silent.shouldSendContentAvailable = true

        if family.isOwner {
            let zone = CKRecordZoneSubscription(zoneID: store.zoneID, subscriptionID: "family-zone")
            zone.notificationInfo = silent
            var subscriptions: [CKSubscription] = [zone]
            if !isParent {
                // A phone that switched from parent to kid (test mode) must stop getting alert banners.
                _ = try await store.database.modifySubscriptions(saving: [], deleting: [alertsSubscriptionID])
            } else {
                let alerts = CKQuerySubscription(recordType: AlertRecord.recordType, predicate: NSPredicate(value: true),
                                                 subscriptionID: alertsSubscriptionID, options: [.firesOnRecordCreation])
                alerts.zoneID = store.zoneID
                let info = CKSubscription.NotificationInfo()
                info.titleLocalizationKey = "%1$@"
                info.titleLocalizationArgs = ["title"]
                info.alertLocalizationKey = "%1$@"
                info.alertLocalizationArgs = ["body"]
                info.soundName = "default"
                alerts.notificationInfo = info
                subscriptions.append(alerts)
            }
            try await save(subscriptions, in: store.database)
        } else {
            let shared = CKDatabaseSubscription(subscriptionID: "shared-db")
            shared.notificationInfo = silent
            try await save([shared], in: store.database)
        }
    }

    /// `modifySubscriptions` throws only when the whole request fails; each subscription's own error is in its result.
    private static func save(_ subscriptions: [CKSubscription], in database: CKDatabase) async throws {
        let (saved, _) = try await database.modifySubscriptions(saving: subscriptions, deleting: [])
        for result in saved.values { _ = try result.get() }
    }
}

/// Development: what this phone knows about push delivery, written to Application Support/push-diagnostics.txt so it
/// can be pulled off the device with devicectl.
enum PushDiagnostics {
    /// The last failure of `installSubscriptions` at launch.
    @MainActor static var installError: String?

    @MainActor static func write(family: FamilyLocation?, kids: [Kid]) async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        var lines = [
            "at \(Date().formatted(.iso8601))",
            "authorization \(settings.authorizationStatus.rawValue), alert \(settings.alertSetting.rawValue), "
                + "lockScreen \(settings.lockScreenSetting.rawValue), center \(settings.notificationCenterSetting.rawValue), "
                + "banner style \(settings.alertStyle.rawValue), sound \(settings.soundSetting.rawValue)",
            "registered for remote notifications: \(UIApplication.shared.isRegisteredForRemoteNotifications)",
            "subscription install at launch: \(installError ?? "ok")",
        ]
        if let family {
            lines.append("family owner \(family.isOwner), zone \(family.zoneName) / \(family.ownerName)")
            do {
                for subscription in try await CloudStore(family: family).database.allSubscriptions() {
                    let info = subscription.notificationInfo
                    lines.append("subscription \(subscription.subscriptionID) type \(subscription.subscriptionType.rawValue), "
                                 + "alert \(info?.alertLocalizationKey ?? info?.alertBody ?? "-"), "
                                 + "title \(info?.titleLocalizationKey ?? info?.title ?? "-"), "
                                 + "content-available \(info?.shouldSendContentAvailable ?? false)")
                }
            } catch {
                lines.append("subscriptions: \(error)")
            }
            let store = CloudStore(family: family)
            for kid in kids {
                let id = CKRecord.ID(recordName: "\(RuleSet.recordType).\(kid.id.uuidString)", zoneID: store.zoneID)
                do {
                    let set = try await store.database.record(for: id)
                    let count = RuleSet.decode(set).map { "\($0.rules.count) rules" } ?? "undecodable"
                    lines.append("RuleSet \(kid.displayName): \(count)")
                } catch {
                    lines.append("RuleSet \(kid.displayName): \(error)")
                }
            }
        }
        let url = URL.applicationSupportDirectory.appending(path: "push-diagnostics.txt")
        try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }
}

/// Incremental fetch of the family zone, with the change token kept per zone.
enum ChangeFetcher {
    /// With `page`, each page goes to it as it arrives, with the change token it ends at (archived, as saved) and
    /// whether more pages follow, and the token is saved after it: an interrupted fetch (a background launch cut
    /// short, an error on a later page) resumes where it stopped instead of fetching the whole backlog again.
    /// `timing` hears of each page after it's kept: how long CloudKit took to send it, decoding it, and keeping it.
    static func fetch(store: CloudStore,
                      page: (@MainActor (_ batch: IngestBatch, _ token: Data?, _ moreComing: Bool) -> Void)? = nil,
                      timing: (@MainActor (_ batch: IngestBatch, _ cloudKit: Duration, _ decode: Duration,
                                           _ keeping: Duration) -> Void)? = nil)
        async throws -> IngestBatch {
        let key = "changeToken.\(store.zoneID.ownerName).\(store.zoneID.zoneName)"
        var token = loadToken(key)
        var batch = IngestBatch()
        var moreComing = true
        let clock = ContinuousClock()
        while moreComing {
            let asked = clock.now
            let changes: (modificationResultsByID: [CKRecord.ID: Result<CKDatabase.RecordZoneChange.Modification, any Error>],
                          deletions: [CKDatabase.RecordZoneChange.Deletion],
                          changeToken: CKServerChangeToken,
                          moreComing: Bool)
            do {
                changes = try await store.database.recordZoneChanges(inZoneWith: store.zoneID, since: token)
            } catch let error as CKError where error.code == .changeTokenExpired {
                token = nil
                continue
            }
            let answered = clock.now
            var received = IngestBatch()
            for (_, result) in changes.modificationResultsByID {
                if case let .success(modification) = result {
                    received.add(modification.record)
                }
            }
            for deletion in changes.deletions { received.addDeletion(deletion.recordID.recordName) }
            token = changes.changeToken
            moreComing = changes.moreComing
            let decoded = clock.now
            if let page {
                await page(received, archived(token), moreComing)
                saveToken(token, key: key)
            }
            if let timing { await timing(received, answered - asked, decoded - answered, clock.now - decoded) }
            batch.append(received)
        }
        saveToken(token, key: key)
        return batch
    }

    /// The records named, as they are now (`FamilyData.rebuildByName`); those the zone no longer has come back as
    /// deletions, and `failed` names those that failed for another lasting reason. Throws when the request fails, or a
    /// record's fetch does for being offline or busy. A request too large is asked for in halves.
    static func records(named names: [String],
                        store: CloudStore) async throws -> (batch: IngestBatch, failed: [String]) {
        let ids = names.map { CKRecord.ID(recordName: $0, zoneID: store.zoneID) }
        let results: [CKRecord.ID: Result<CKRecord, any Error>]
        do {
            results = try await store.database.records(for: ids)
        } catch let error as CKError where error.code == .limitExceeded && names.count > 1 {
            // Too much for one request (large app icons): ask for each half.
            let half = names.count / 2
            let first = try await records(named: Array(names[..<half]), store: store)
            let second = try await records(named: Array(names[half...]), store: store)
            var batch = first.batch
            batch.append(second.batch)
            return (batch, first.failed + second.failed)
        }
        var batch = IngestBatch()
        var failed: [String] = []
        for (id, result) in results {
            switch result {
            case let .success(record):
                batch.add(record)
            case let .failure(error as CKError) where error.code == .unknownItem:
                batch.addDeletion(id.recordName)
            case let .failure(error as CKError) where error.isOffline:
                // Busy or throttled, not lasting: the rebuild stays pending for the next refresh, as when the whole
                // request fails so.
                throw error
            case .failure:
                failed.append(id.recordName)
            }
        }
        return (batch, failed.sorted())
    }

    static func resetToken(for store: CloudStore) {
        UserDefaults.standard.removeObject(forKey: "changeToken.\(store.zoneID.ownerName).\(store.zoneID.zoneName)")
    }

    /// Fetches on from `token` (archived, as `tokenData(for:)` returns it): the one the mirror's raw records end at,
    /// when they're rebuilt from (`FamilyData.rebuildLocally`).
    static func setToken(_ token: Data, for store: CloudStore) {
        UserDefaults.standard.set(token, forKey: "changeToken.\(store.zoneID.ownerName).\(store.zoneID.zoneName)")
    }

    /// The saved token, archived as saved: what the mirror's `RawRecordLog` notes after each fetch it keeps.
    static func tokenData(for store: CloudStore) -> Data? {
        UserDefaults.standard.data(forKey: "changeToken.\(store.zoneID.ownerName).\(store.zoneID.zoneName)")
    }

    private static func loadToken(_ key: String) -> CKServerChangeToken? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: data)
    }

    private static func saveToken(_ token: CKServerChangeToken?, key: String) {
        guard let data = archived(token) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    /// As `saveToken` saves it, so `tokenData(for:)` returns the same bytes.
    private static func archived(_ token: CKServerChangeToken?) -> Data? {
        token.flatMap { try? NSKeyedArchiver.archivedData(withRootObject: $0, requiringSecureCoding: true) }
    }
}
