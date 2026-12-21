import Foundation
import ThymeCore

/// The family's policies (PLAN.md, "Family policies"): named, shared by every kid, a setting for each category and a
/// utilization. Every change asks for Face ID first (`unlockPolicyEdits`, PLAN.md §15.16), as a kid's policy's does.
extension AppModel {
    /// Adds a policy with a name no other has, every category at its default; returns it to open. Nil when nothing was
    /// added: still syncing, or no Face ID match.
    func addFamilyPolicy() async -> FamilyPolicy? {
        let policy = FamilyPolicy(name: data.familyPolicies.newName())
        return await save(familyPolicy: policy) ? policy : nil
    }

    /// Saves a policy, a deleted one included, made from this phone's copy, after Face ID. Merged with another parent's
    /// save made since, if there was one (`FamilyPolicySaves`). Phones get it with the zone's changes; offline, it goes
    /// out later. False when nothing was saved (still syncing, or no match): the old one stays.
    @discardableResult
    func save(familyPolicy policy: FamilyPolicy) async -> Bool {
        guard !refuseWhileRebuilding(), await unlockPolicyEdits(kidName: nil) else { return false }
        let base = data.familyPolicies.all[policy.id]
        data.ingest(IngestBatch(familyPolicies: [policy]))
        guard let store else { return true }
        do {
            let saved = try await FamilyPolicySaves.save(policy, base: base, store: store)
            if saved != policy { data.ingest(IngestBatch(familyPolicies: [saved])) }
        } catch {
            show(error)
        }
        return true
    }

    /// Deletes a policy on every parent's phone (`FamilyPolicy.deletedAt`), after Face ID.
    @discardableResult
    func delete(familyPolicy policy: FamilyPolicy) async -> Bool {
        await save(familyPolicy: policy.deleted())
    }
}
