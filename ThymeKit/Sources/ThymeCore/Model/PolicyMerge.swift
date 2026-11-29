import Foundation

extension Policy {
    /// This policy, the one in iCloud, with another phone's save made on top of it: that phone started from `base`
    /// and saved `ours`. Each field `ours` changed from `base` takes its value; every other field keeps this one's, so
    /// two parents saving the same kid close together keep both edits, and the later save wins where both changed
    /// the same field. A window, limit, ruleset or group this one deleted stays deleted. Temporary changes from both
    /// are kept. The caller saves the result again (`saving(at:)`) so the policy's own fields follow its rulesets.
    public func merging(_ ours: Policy, base: Policy) -> Policy {
        var policy = replaying(from: base, to: ours, onlyWhereUnchanged: false)
        if ours.ruleSetChoice != base.ruleSetChoice { policy.ruleSetChoice = ours.ruleSetChoice }
        // A chosen ruleset deleted on the other phone can't stay chosen.
        if let choice = policy.ruleSetChoice, !policy.ruleSets.isEmpty,
           !policy.ruleSets.contains(where: { $0.id == choice.ruleSetID }) {
            policy.ruleSetChoice = nil
        }
        let known = Set(temporary.map(\.id))
        policy.temporary += ours.temporary.filter { !known.contains($0.id) }
        policy.updatedAt = Swift.max(updatedAt, ours.updatedAt)
        policy.dropSpentTemporaryChanges()
        return policy
    }
}
