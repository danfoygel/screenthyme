import CloudKit
import Foundation
import ThymeCore

/// Keeps a kid phone's rules, policy and answers to its requests current without relying on silent pushes, which
/// iOS rations (PLAN.md §14, §15). The monitor extension fetches `RuleSet.<kid>` and `Policy.<kid>` by name at every
/// wake (every minute of use; `interval` only skips back-to-back wakes), and `TimeGrant.<request>` for open requests
/// and for running approvals, which a parent may end early.
/// A parent's change reaches a phone in use within about a minute. The family's places (`FamilyPlaces`) come the same
/// way, for the app to fence (`PlaceWatcher`), and so do the names parents gave apps (`AppNames`), for the kid's
/// screens, alerts and the block page.
enum KidSync {
    static let interval: TimeInterval = 45

    static func refreshIfDue(config: SharedConfig, now: Date = Date(), force: Bool = false) async {
        guard let family = config.family, let kid = config.kid else { return }
        let local = AppGroup.loadRules()
        let due = force || now.timeIntervalSince(local?.checkedAt ?? .distantPast) >= interval
        let open = openRequests(now: now)
        guard due || !open.isEmpty else { return }

        let store = CloudStore(family: family)
        func id(_ type: String, _ uuid: UUID) -> CKRecord.ID {
            CKRecord.ID(recordName: "\(type).\(uuid.uuidString)", zoneID: store.zoneID)
        }
        let ruleSetID = id(RuleSet.recordType, kid.id)
        let policyID = id(Policy.recordType, kid.id)
        let placesID = id(FamilyPlaces.recordType, FamilyPlaces.fixedID)
        let namesID = id(AppNames.recordType, AppNames.fixedID)
        var ids = open.map { id(TimeGrant.recordType, $0.id) }
        // A parent may end a running approval early: the same record, with its end.
        if due { ids += [ruleSetID, policyID, placesID, namesID] + runningGrants(now: now).map { id(TimeGrant.recordType, $0) } }
        do {
            let results = try await store.database.records(for: ids)
            for (recordID, result) in results {
                switch result {
                case let .success(record):
                    if let set = RuleSet.decode(record) {
                        saveRules(set, checkedAt: now)
                    } else if let policy = Policy.decode(record) {
                        savePolicy(policy)
                    } else if let grant = TimeGrant.decode(record) {
                        Enforcer.apply(grant, now: now)
                    } else if let places = FamilyPlaces.decode(record) {
                        saveFamilyPlaces(places)
                    } else if let names = AppNames.decode(record) {
                        saveAppNames(names)
                    }
                case let .failure(error as CKError) where error.code == .unknownItem:
                    // No RuleSet yet: keep what we have. No Policy: nothing to enforce. No grant: still waiting.
                    if recordID == ruleSetID { saveRules(local?.rules ?? config.rules, checkedAt: now) }
                case let .failure(error):
                    try? AppGroup.journal.append(.note("kid sync: \(recordID.recordName): \(error)"))
                }
            }
        } catch {
            try? AppGroup.journal.append(.note("kid sync failed: \(error)"))
        }
    }

    /// Today's requests without an answer yet.
    static func openRequests(now: Date = Date()) -> [TimeRequest] {
        let answered = Set(Enforcer.loadState(now: now).grants.map(\.grant.requestID))
        let today = DayKey(now)
        return AppGroup.requests.readAll().filter { DayKey($0.at) == today && !answered.contains($0.id) }
    }

    /// Today's applied approvals that may still be letting something through.
    static func runningGrants(now: Date = Date()) -> [UUID] {
        Enforcer.loadState(now: now).grants.map(\.grant).filter { $0.mightBeRunning(at: now) }.map(\.requestID)
    }

    /// Writes the rules if they changed; always records the check.
    static func saveRules(_ rules: [Rule], checkedAt: Date) {
        AppGroup.withLock("rules") {
            let current = AppGroup.loadRules()
            if let current, Set(current.rules) != Set(rules) {
                try? AppGroup.journal.append(.note("rules updated: \(rules.count)"))
            }
            AppGroup.saveRules(LocalRules(rules: rules, checkedAt: checkedAt, updatedAt: current?.updatedAt))
        }
    }

    /// Writes a rule set unless this phone has a newer one: from CloudKit (with `checkedAt`, which records the check),
    /// or from a parent phone nearby, whose copy may be older than what CloudKit already delivered.
    static func saveRules(_ set: RuleSet, checkedAt: Date? = nil) {
        AppGroup.withLock("rules") {
            let current = AppGroup.loadRules()
            let checked = checkedAt ?? current?.checkedAt ?? .distantPast
            guard set.updatedAt >= (current?.updatedAt ?? .distantPast) else {
                if let checkedAt, var current {
                    current.checkedAt = checkedAt
                    AppGroup.saveRules(current)
                }
                return
            }
            if let current, Set(current.rules) != Set(set.rules) {
                try? AppGroup.journal.append(.note("rules updated: \(set.rules.count)\(checkedAt == nil ? " (nearby)" : "")"))
            }
            AppGroup.saveRules(LocalRules(rules: set.rules, checkedAt: checked, updatedAt: set.updatedAt))
        }
    }

    /// Stores the family's places if newer. The app fences them when it next runs (`PlaceWatcher`).
    static func saveFamilyPlaces(_ places: FamilyPlaces) {
        AppGroup.withLock("places") {
            guard places.updatedAt > (AppGroup.familyPlaces()?.updatedAt ?? .distantPast) else { return }
            try? FileManager.default.createDirectory(at: AppGroup.familyPlacesURL.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            AppGroup.save(places, to: AppGroup.familyPlacesURL)
        }
    }

    /// Stores the names parents gave apps if newer.
    static func saveAppNames(_ names: AppNames) {
        AppGroup.withLock("app-names") {
            guard names.updatedAt > (AppGroup.appNames()?.updatedAt ?? .distantPast) else { return }
            AppGroup.save(names, to: AppGroup.appNamesURL)
        }
    }

    /// Stores a newer policy and enforces it.
    static func savePolicy(_ policy: Policy) {
        let changed = AppGroup.withLock("policy") { () -> Bool in
            guard policy.updatedAt > (AppGroup.loadPolicy()?.updatedAt ?? .distantPast) else { return false }
            AppGroup.savePolicy(policy)
            return true
        }
        guard changed else { return }
        try? AppGroup.journal.append(.note("policy updated: \(policy.enabled ? "on" : "off"), \(policy.downtime.count) downtime, \(policy.limits.count) limits, \(policy.groups.count) groups, \(policy.temporary.count) temporary\(policy.ruleSet(on: Date()).map { ", ruleset \($0.name)" } ?? "")"))
        Enforcer.reconcile()
    }
}
