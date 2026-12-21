import Foundation
import ThymeCore

/// The family's policies (PLAN.md, "Family policies"): named, shared by every kid, a setting for each category. Not
/// applied to any kid yet.
extension AppModel {
    /// Adds a policy with a name no other has, every category at its default; returns it to open.
    func addFamilyPolicy() async -> FamilyPolicy? {
        guard !refuseWhileRebuilding() else { return nil }
        let policy = FamilyPolicy(name: data.familyPolicies.newName())
        await save(familyPolicy: policy)
        return policy
    }

    /// Saves a policy, a deleted one included. Phones get it with the zone's changes; offline, it goes out later.
    func save(familyPolicy policy: FamilyPolicy) async {
        guard !refuseWhileRebuilding() else { return }
        data.ingest(IngestBatch(familyPolicies: [policy]))
        guard let store else { return }
        do { try await PendingSaves.save([policy], to: store) } catch { show(error) }
    }

    /// Deletes a policy on every parent's phone (`FamilyPolicy.deletedAt`).
    func delete(familyPolicy policy: FamilyPolicy) async {
        await save(familyPolicy: policy.deleted())
    }
}
