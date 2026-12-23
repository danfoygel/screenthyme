import CloudKit
import Foundation
import ThymeCore

/// The family's places, read from Wife360's iCloud container (PLAN.md §19, "Places from Wife360"). Every member of the
/// family's Wife360 group has its zone: the creator in their private database, everyone else in their shared one. Only
/// the app fetches them, never the monitor extension: on a kid's phone at launch, background refreshes and the wakes
/// iOS gives it for a visit or a fence crossing, at most every half hour.
enum Wife360PlaceFetch {
    enum Outcome: Sendable, Equatable {
        case places([Place])
        /// iCloud answered, but this account is in no Wife360 family.
        case noFamily
        case failed(String)

        var worked: Bool {
            if case .places = self { true } else { false }
        }

        var summary: String {
            switch self {
            case let .places(places): "\(places.count) \(places.count == 1 ? "place" : "places")"
            case .noFamily: "not in a Wife360 family"
            case let .failed(reason): "failed: \(reason)"
            }
        }
    }

    private static let fetchedAtKey = "wife360PlacesFetchedAt"
    private static let outcomeKey = "wife360PlacesOutcome"
    private static let workedKey = "wife360PlacesWorked"
    private static let reportKey = "wife360FetchReport"

    /// When this phone last asked Wife360's container, and what came of it: for the Places screens.
    static var lastAttempt: (at: Date, summary: String, worked: Bool)? {
        let defaults = UserDefaults.standard
        guard let at = defaults.object(forKey: fetchedAtKey) as? Date, let summary = defaults.string(forKey: outcomeKey)
        else { return nil }
        return (at, summary, defaults.bool(forKey: workedKey))
    }

    /// The last attempt and since when this phone has had no Wife360 places, for a kid's heartbeat: parents are told
    /// when that lasts (`HealthIssue.noWife360Places`).
    static var report: Wife360FetchReport? {
        UserDefaults.standard.data(forKey: reportKey).flatMap { try? JSONDecoder.thyme.decode(Wife360FetchReport.self, from: $0) }
    }

    /// Fetches the places and stores them for the app group when that worked; skipped (nil) within `interval` of the
    /// last attempt. A failure keeps the places stored before.
    @discardableResult
    static func refresh(interval: TimeInterval, now: Date = Date()) async -> Outcome? {
        let defaults = UserDefaults.standard
        if let last = defaults.object(forKey: fetchedAtKey) as? Date, now.timeIntervalSince(last) < interval { return nil }
        defaults.set(now, forKey: fetchedAtKey)
        let outcome = await fetch()
        defaults.set(outcome.summary, forKey: outcomeKey)
        if case let .places(places) = outcome { KidSync.saveWife360Places(places, fetchedAt: now) }
        defaults.set(outcome.worked, forKey: workedKey)
        let report = Wife360FetchReport.after(report, at: now, outcome: outcome.summary, worked: outcome.worked,
                                              places: AppGroup.load(FamilyPlaces.self, from: AppGroup.wife360PlacesURL)?.places.count)
        defaults.set(try? JSONEncoder.thyme.encode(report), forKey: reportKey)
        return outcome
    }

    /// A Place record whose payload isn't the form `Wife360Place` reads.
    struct Unreadable: LocalizedError {
        var id: String
        var errorDescription: String? { "a Wife360 Place it can't read (\(id))" }
    }

    static func fetch() async -> Outcome {
        let container = CKContainer(identifier: Wife360.containerIdentifier)
        do {
            var inFamily = false
            var places: [Wife360Place] = []
            for database in [container.privateCloudDatabase, container.sharedCloudDatabase] {
                let zones = try await database.allRecordZones()
                    .filter { $0.zoneID.zoneName.hasPrefix(Wife360.groupZonePrefix) }
                for zone in zones {
                    inFamily = true
                    places += try await self.places(in: zone.zoneID, database: database)
                }
            }
            return inFamily ? .places(Wife360Place.places(places)) : .noFamily
        } catch {
            return .failed((error as? CKError).map { "CKError \($0.code.rawValue)" } ?? error.localizedDescription)
        }
    }

    /// The zone's record ids and types only, then its Places in full: the zone also holds members, photos and more.
    private static func places(in zoneID: CKRecordZone.ID, database: CKDatabase) async throws -> [Wife360Place] {
        var ids: [CKRecord.ID] = []
        var token: CKServerChangeToken?
        var moreComing = true
        while moreComing {
            let changes = try await database.recordZoneChanges(inZoneWith: zoneID, since: token, desiredKeys: [])
            for result in changes.modificationResultsByID.values {
                // A record that didn't come could be a place: a list without it isn't the family's places.
                let modification = try result.get()
                if modification.record.recordType == Wife360.placeRecordType { ids.append(modification.record.recordID) }
            }
            token = changes.changeToken
            moreComing = changes.moreComing
        }
        var places: [Wife360Place] = []
        for start in stride(from: 0, to: ids.count, by: 200) {
            let chunk = Array(ids[start..<min(start + 200, ids.count)])
            for result in try await database.records(for: chunk).values {
                let record: CKRecord
                do {
                    record = try result.get()
                } catch let error as CKError where error.code == .unknownItem {
                    continue  // Removed in Wife360 since the list.
                }
                // Any other failure fails the fetch, which keeps the places stored before: saving a list missing one
                // would drop its fence until the next fetch. So does a Place that doesn't decode (Wife360 changed
                // its format).
                guard let payload = record.encryptedValues[Wife360.payloadKey] as? Data,
                      let place = Wife360Place.decode(payload: payload) else { throw Unreadable(id: record.recordID.recordName) }
                places.append(place)
            }
        }
        return places
    }
}
