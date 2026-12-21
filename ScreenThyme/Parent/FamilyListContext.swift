import Foundation
import ThymeCore

/// One of a kid's lists (Always Allowed, Uncounted or Blocked) beside the other kids', on a parent's phone (PLAN.md
/// §15.15, "The family's lists"): what to highlight, and changes for this kid, the others, or both. Changes wait in the
/// Screen Time screen's draft and its family edits until Save.
struct FamilyListContext {
    let list: PolicyList
    let kidName: String
    /// This kid, as the draft has them.
    let kid: FamilyMember
    /// The other kids, as stored with the family edits made.
    let others: [(kid: Kid, member: FamilyMember)]
    /// Adds (true) or removes (false) the entry of this kid's id `id` in this kid's list (`here`) and those of the kids
    /// with ids `kids`.
    let apply: (_ id: UUID, _ adding: Bool, _ kids: Set<UUID>, _ here: Bool) -> Void

    var comparison: FamilyListComparison {
        FamilyListComparison(list, kid: kid, others: others.map(\.member))
    }

    var everyone: Set<UUID> { Set(others.map(\.kid.id)) }

    /// "Anna", "Anna and Ben": the kids with `ids`, in the family's order.
    func names(_ ids: Set<UUID>) -> String {
        ListFormatter.localizedString(byJoining: others.filter { ids.contains($0.kid.id) }.map(\.kid.displayName))
    }
}
