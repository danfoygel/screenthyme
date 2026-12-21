import Foundation
import ThymeCore

/// The family's lists (PLAN.md §15.15, "The family's lists"): Always Allowed, Uncounted and Blocked beside the other
/// kids', and changes made for them too.
extension AppModel {
    /// The other kids whose lists a parent sees and changes beside `kid`'s, by name, each with `edits` made: kids with a
    /// policy of their own, and test kids only beside a test kid.
    func familyMembers(besides kid: Kid, edits: [FamilyListEdit]) -> [(kid: Kid, member: FamilyMember)] {
        data.sortedKids.filter { $0.id != kid.id && $0.isTest == kid.isTest && data.storedPolicy(for: $0.id) != nil }
            .map { other in
                var member = FamilyMember(policy: data.policy(for: other.id), items: data.items(for: other.id))
                for edit in edits where edit.kidID == other.id {
                    if let policy = member.applying(edit) { member.policy = policy }
                }
                return (other, member)
            }
    }

    /// The other kids `edits` change, with their policies as changed.
    func familyChanges(besides kid: Kid, edits: [FamilyListEdit]) -> [(kid: Kid, policy: Policy)] {
        familyMembers(besides: kid, edits: edits)
            .filter { $0.member.policy != data.policy(for: $0.kid.id) }
            .map { ($0.kid, $0.member.policy) }
    }

    /// Saves what `edits` change for the other kids, each with its own change history entry; with `until`, for some days
    /// as the kid's own save. False when nothing was saved (no Face ID match).
    func saveFamilyEdits(_ edits: [FamilyListEdit], besides kid: Kid, until: Date?) async -> Bool {
        for change in familyChanges(besides: kid, edits: edits) {
            guard await save(change.policy, until: until) else { return false }
        }
        return true
    }
}
