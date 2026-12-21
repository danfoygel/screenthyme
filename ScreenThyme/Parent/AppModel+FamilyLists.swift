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

    /// Saves what `edits` change for the other kids, after the kid's own save, each with its own change history entry;
    /// with `until`, for some days as the kid's own save. False when a save didn't happen (no Face ID match, a full
    /// fetch under way): the kids left are named, and the edits stay, so Save again saves only what isn't saved yet
    /// (they're made again on each kid's stored policy).
    func saveFamilyEdits(_ edits: [FamilyListEdit], besides kid: Kid, until: Date?) async -> Bool {
        let changes = familyChanges(besides: kid, edits: edits)
        for (index, change) in changes.enumerated() {
            guard await save(change.policy, until: until) else {
                let left = ListFormatter.localizedString(byJoining: changes[index...].map(\.kid.displayName))
                // After the reason, when there is one (still syncing).
                message = (editsBlocked ? "Still syncing with iCloud. " : "")
                    + "Not saved for \(left). Tap Save again to save it for them\(editsBlocked ? " once it finishes" : "")."
                return false
            }
        }
        return true
    }
}
