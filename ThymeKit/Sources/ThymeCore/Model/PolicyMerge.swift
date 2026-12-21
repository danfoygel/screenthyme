import Foundation

extension Policy {
    /// This policy, the one in iCloud, with another phone's save made on top of it: that phone started from `base`
    /// and saved `ours`. Each field `ours` changed from `base` takes its value; every other field keeps this one's, so
    /// two parents saving the same kid close together keep both edits, and the later save wins where both changed
    /// the same field. A window, limit, group or mode this one deleted stays deleted. Temporary changes from both
    /// are kept.
    public func merging(_ ours: Policy, base: Policy) -> Policy {
        var policy = replaying(from: base, to: ours, onlyWhereUnchanged: false)
        let known = Set(temporary.map(\.id))
        policy.temporary += ours.temporary.filter { !known.contains($0.id) }
        policy.updatedAt = Swift.max(updatedAt, ours.updatedAt)
        policy.dropSpentTemporaryChanges()
        return policy
    }
}
