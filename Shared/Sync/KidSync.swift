import CloudKit
import Foundation
import ThymeCore

/// Keeps a kid phone's rules, policy and answers to its requests current without relying on silent pushes, which
/// iOS rations (PLAN.md §14, §15). The monitor extension fetches `RuleSet.<kid>` and `Policy.<kid>` by name at every
/// wake (every minute of use; `interval` only skips back-to-back wakes), and `TimeGrant.<request>` for open requests
/// and for running approvals, which a parent may end early.
/// A parent's change reaches a phone in use within about a minute. The family's places (`FamilyPlaces`) come the same
/// way, for the app to fence (`PlaceWatcher`), and so do the names parents gave apps (`AppNames`), for the kid's
/// screens, alerts and the block page; and the family policies the kid's schedule uses, for their utilization.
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
        let namesID = id(AppNames.recordType, AppNames.fixedID)
        var ids = open.map { id(TimeGrant.recordType, $0.id) }
        // A parent may end or change a running approval: the same record, with its end or new minutes.
        if due {
            ids += [ruleSetID, policyID, namesID] + runningGrants(now: now).map { id(TimeGrant.recordType, $0) }
                + familyPolicyIDs().map { id(FamilyPolicy.recordType, $0) }
        }
        do {
            let results = try await store.database.records(for: ids)
            // Saved after the loop: the policy's schedule, maybe in this same fetch, says which ones the phone keeps.
            var families: [FamilyPolicy] = []
            for (recordID, result) in results {
                switch result {
                case let .success(record):
                    if let set = RuleSet.decode(record) {
                        saveRules(set, checkedAt: now)
                    } else if let policy = Policy.decode(record) {
                        savePolicy(policy)
                    } else if let grant = TimeGrant.decode(record) {
                        Enforcer.apply(grant, now: now)
                    } else if let names = AppNames.decode(record) {
                        saveAppNames(names)
                    } else if let family = FamilyPolicy.decode(record) {
                        families.append(family)
                    }
                case let .failure(error as CKError) where error.code == .unknownItem:
                    // No RuleSet yet: keep what we have. No Policy: nothing to enforce. No grant: still waiting.
                    if recordID == ruleSetID { saveRules(local?.rules ?? config.rules, checkedAt: now) }
                case let .failure(error):
                    try? AppGroup.journal.append(.note("kid sync: \(recordID.recordName): \(error)"))
                }
            }
            // A policy that just arrived may use a family policy this phone hasn't kept (a parent's override, a mode's
            // new policy): fetched now, so it's enforced at this wake rather than the next.
            let asked = Set(ids.map(\.recordName))
            let kept = AppGroup.familyPolicies()
            let missing = familyPolicyIDs().filter { kept[$0] == nil }.map { id(FamilyPolicy.recordType, $0) }
                .filter { !asked.contains($0.recordName) }
            if !missing.isEmpty {
                for case let (_, .success(record)) in (try? await store.database.records(for: missing)) ?? [:] {
                    if let family = FamilyPolicy.decode(record) { families.append(family) }
                }
            }
            if !families.isEmpty { saveFamilyPolicies(families) }
        } catch {
            try? AppGroup.journal.append(.note("kid sync failed: \(error)"))
        }
    }

    /// The phone's `PolicyReceipt`, brought up to the stored policy and today's applied answers, while parents haven't
    /// been sent it: whoever synced uploads then (`Uploader.flush`, whose heartbeat carries it), so that they learn at
    /// once what arrived.
    static func pendingReceipt(kid: UUID, now: Date = Date()) -> PolicyReceipt? {
        let file = noteReceipt(kid: kid, now: now)
        return file.uploadedAt == file.receipt.at ? nil : file.receipt
    }

    /// The same, sent or not: for a heartbeat.
    static func notedReceipt(kid: UUID, now: Date = Date()) -> PolicyReceipt {
        noteReceipt(kid: kid, now: now).receipt
    }

    private static func noteReceipt(kid: UUID, now: Date) -> PolicyReceiptFile {
        let now = now.wholeMilliseconds
        return AppGroup.withLock("receipt") {
            let file = AppGroup.load(PolicyReceiptFile.self, from: AppGroup.policyReceiptURL)
                .flatMap { $0.receipt.kidID == kid ? $0 : nil }
            let policyUpdatedAt = AppGroup.load(Policy.self, from: AppGroup.policyURL)?.updatedAt
            let applied = Enforcer.loadState(now: now).grants
            let changed = PolicyReceipt.noting(file?.receipt, kidID: kid, policyUpdatedAt: policyUpdatedAt,
                                               applied: applied, now: now)
            if changed == nil, let file { return file }
            // `noting` always makes a first receipt.
            let receipt = changed ?? PolicyReceipt(kidID: kid, at: now, policyUpdatedAt: policyUpdatedAt,
                                                   policyReceivedAt: nil, grants: [])
            let noted = PolicyReceiptFile(receipt: receipt, uploadedAt: nil)
            AppGroup.save(noted, to: AppGroup.policyReceiptURL)
            return noted
        }
    }

    /// Whether parents were sent this receipt.
    static func isUploaded(_ receipt: PolicyReceipt) -> Bool {
        let file = AppGroup.load(PolicyReceiptFile.self, from: AppGroup.policyReceiptURL)
        return file?.uploadedAt == receipt.at.wholeMilliseconds
    }

    static func markReceiptUploaded(_ receipt: PolicyReceipt) {
        AppGroup.withLock("receipt") {
            guard var file = AppGroup.load(PolicyReceiptFile.self, from: AppGroup.policyReceiptURL) else { return }
            // An older heartbeat's save can land after the current one's and replace it in CloudKit, receipt and all:
            // send the current receipt again.
            file.uploadedAt = file.receipt.at == receipt.at.wholeMilliseconds ? receipt.at : nil
            AppGroup.save(file, to: AppGroup.policyReceiptURL)
        }
    }

    /// Today's requests without an answer yet.
    static func openRequests(now: Date = Date()) -> [TimeRequest] {
        let answered = Set(Enforcer.loadState(now: now).grants.map(\.grant.requestID))
        let today = DayKey(now)
        return AppGroup.requests.readAll().filter { DayKey($0.at) == today && !answered.contains($0.id) }
    }

    /// Today's applied approvals a parent may still end or change: past their minutes too, since a change this phone
    /// hasn't fetched may have made them longer.
    static func runningGrants(now: Date = Date()) -> [UUID] {
        Enforcer.loadState(now: now).grants.map(\.grant).filter { $0.mayStillChange(at: now) }.map(\.requestID)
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

    /// Stores the family's places as Wife360 last had them (`Wife360PlaceFetch`); `PlaceWatcher` fences them.
    static func saveWife360Places(_ places: [Place], fetchedAt: Date = Date()) {
        AppGroup.withLock("places") {
            try? FileManager.default.createDirectory(at: AppGroup.wife360PlacesURL.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            AppGroup.save(FamilyPlaces(places: places, updatedAt: fetchedAt), to: AppGroup.wife360PlacesURL)
        }
    }

    /// Stores the names parents gave apps if newer.
    static func saveAppNames(_ names: AppNames) {
        AppGroup.withLock("app-names") {
            guard names.updatedAt > (AppGroup.appNames()?.updatedAt ?? .distantPast) else { return }
            AppGroup.save(names, to: AppGroup.appNamesURL)
        }
    }

    /// The family policies the stored policy's schedule uses: Default's and every mode's, so a mode starting finds its
    /// policy here without the internet.
    static func familyPolicyIDs() -> Set<UUID> {
        AppGroup.loadPolicy()?.schedule.familyPolicyIDs ?? []
    }

    /// Stores the newer copy of each family policy the schedule uses, dropping the ones it no longer uses, and
    /// enforces them when what they enforce changed: their utilization or prohibited categories.
    static func saveFamilyPolicies(_ policies: [FamilyPolicy]) {
        let changed = AppGroup.withLock("family-policies") { () -> Bool in
            let stored = AppGroup.familyPolicies()
            var merged = FamilyPolicies(stored)
            merged.merge(policies)
            let used = familyPolicyIDs()
            let kept = merged.all.filter { used.contains($0.key) }
            guard kept != stored else { return false }
            AppGroup.save(kept.values.sorted { $0.id.uuidString < $1.id.uuidString }, to: AppGroup.familyPoliciesURL)
            return kept.mapValues(\.utilization) != stored.mapValues(\.utilization)
                || kept.mapValues(\.prohibited) != stored.mapValues(\.prohibited)
                || kept.mapValues(\.isDeleted) != stored.mapValues(\.isDeleted)
        }
        guard changed else { return }
        let enforcing = policies.filter { $0.enforcesAnything && !$0.isDeleted }.map { policy in
            ([policy.utilization.isLimited ? "\(policy.utilization.percent)% of \(policy.utilization.windowMinutes) min" : nil]
                + policy.prohibited.sorted().map { "no \($0)" }).compactMap { $0 }.joined(separator: ", ")
        }
        try? AppGroup.journal.append(.note("family policies updated: \(enforcing.isEmpty ? "nothing enforced" : enforcing.joined(separator: "; "))"))
        Enforcer.reconcile()
    }

    /// Stores a newer policy and enforces it.
    static func savePolicy(_ policy: Policy) {
        let changed = AppGroup.withLock("policy") { () -> Bool in
            guard policy.updatedAt.isLaterSave(than: AppGroup.loadPolicy()?.updatedAt ?? .distantPast) else { return false }
            AppGroup.savePolicy(policy)
            return true
        }
        guard changed else { return }
        try? AppGroup.journal.append(.note("policy updated: \(policy.enabled ? "on" : "off"), \(policy.downtime.count) downtime, \(policy.limits.count) limits, \(policy.groups.count) groups, \(policy.temporary.count) temporary, \(policy.schedule.modes.count) modes"))
        Enforcer.reconcile()
    }
}

/// The kid phone's `PolicyReceipt`, and whether parents were sent it (`uploadedAt` is the receipt's `at` once they were).
struct PolicyReceiptFile: Codable {
    var receipt: PolicyReceipt
    var uploadedAt: Date?
}
