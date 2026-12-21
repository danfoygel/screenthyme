import Foundation

/// The lists a kid has once, the same in every ruleset: Always Allowed, Uncounted and Blocked (PLAN.md §15.15).
public enum PolicyList: String, CaseIterable, Sendable, Hashable, Codable {
    case alwaysAllowed, uncounted, blocked

    public var title: String {
        switch self {
        case .alwaysAllowed: "Always Allowed"
        case .uncounted: "Uncounted"
        case .blocked: "Blocked"
        }
    }

    public var keyPath: WritableKeyPath<Policy, Set<UUID>> {
        switch self {
        case .alwaysAllowed: \.alwaysAllowed
        case .uncounted: \.uncounted
        case .blocked: \.blocked
        }
    }
}

/// An entry of a kid's list as the whole family knows it (PLAN.md §15.15, "The family's lists"). Each kid's items have
/// ids of their own, and a scanned item's identifier is its token's hash, so entries compare by what they stand for: an
/// app's bundle ID or a website's domain (a scanned item's, through its match), one of Apple's categories by name (its
/// item, or the parents' custom category for it), a group of the parents' own by name.
public enum FamilyEntry: Hashable, Sendable {
    case item(ItemKind, String)
    case category(String)
    case group(String)

    /// A group's name as entries compare it: case and spaces around it don't matter.
    static func groupKey(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

/// One kid, for comparing and changing the family's lists: their policy and their phone's items.
public struct FamilyMember: Sendable {
    public var policy: Policy
    public let items: [UUID: TrackedItem]
    /// Scanned items with a token, by what they're matched to: what lists can hold (`id(for:)`), found once rather than
    /// by going through every item for each entry, on each redraw of the screens that compare.
    private let live: [FamilyEntry: [UUID]]

    public init(policy: Policy, items: [UUID: TrackedItem]) {
        self.policy = policy
        self.items = items
        var live: [FamilyEntry: [UUID]] = [:]
        for item in items.values {
            guard let match = item.liveMatch.flatMap({ items[$0] }) else { continue }
            live[Self.entry(of: match), default: []].append(item.id)
        }
        self.live = live
    }

    private static func entry(of item: TrackedItem) -> FamilyEntry {
        item.kind == .category ? .category(item.identifier) : .item(item.kind, item.identifier)
    }

    public var kidID: UUID { policy.kidID }

    /// What a list entry (an item or group id of this kid's) stands for; nil for a scanned item never matched to an app,
    /// which only Apple's label names.
    public func entry(of id: UUID) -> FamilyEntry? {
        if let group = policy.groups.first(where: { $0.id == id }) {
            return group.category.map(FamilyEntry.category) ?? .group(FamilyEntry.groupKey(group.name))
        }
        guard var item = items[id] else { return nil }
        if item.isScanned {
            guard let match = item.match.flatMap({ items[$0] }) else { return nil }
            item = match
        }
        return Self.entry(of: item)
    }

    /// The id that puts `entry` in a list of this kid's: the group, the custom category, or a scanned item with a token
    /// matched to the app, website or category (only those can be shielded, PLAN.md §15.3). One already in `list` comes
    /// first. Nil when this kid's phone hasn't got it.
    public func id(for entry: FamilyEntry, preferring list: PolicyList? = nil) -> UUID? {
        switch entry {
        case let .group(name):
            return policy.groups.first { !$0.isCategory && FamilyEntry.groupKey($0.name) == name }?.id
        case let .category(name):
            if let group = policy.groups.first(where: { $0.category == name }) { return group.id }
        case .item:
            break
        }
        let candidates = live[entry] ?? []
        let listed = list.map { policy[keyPath: $0.keyPath] } ?? []
        return candidates.filter(listed.contains).min { $0.uuidString < $1.uuidString }
            ?? candidates.min { $0.uuidString < $1.uuidString }
    }

    /// The ids in `list` that stand for `entry`: usually one, more when an app was scanned twice.
    public func ids(of entry: FamilyEntry, in list: PolicyList) -> Set<UUID> {
        policy[keyPath: list.keyPath].filter { self.entry(of: $0) == entry }
    }

    /// The id `entry` would have in `list`, if this kid can have it there: their phone has it, and Uncounted holds only
    /// what's Always Allowed.
    func place(for entry: FamilyEntry, in list: PolicyList) -> UUID? {
        guard let id = id(for: entry, preferring: list) else { return nil }
        if list == .uncounted, ids(of: entry, in: .alwaysAllowed).isEmpty { return nil }
        return id
    }

    /// What `list` stands for, entry by entry: entries no longer on the phone (`Policy.staleItems`) and unmatched scanned
    /// items left out.
    func entries(in list: PolicyList) -> [FamilyEntry: Set<UUID>] {
        let ids = policy[keyPath: list.keyPath]
        let stale = Policy.staleItems(ids, items: items)
        var entries: [FamilyEntry: Set<UUID>] = [:]
        for id in ids.subtracting(stale) {
            if let entry = entry(of: id) { entries[entry, default: []].insert(id) }
        }
        return entries
    }

    /// The policy with `edit` made, for this kid; nil when they can't have it: adding what their phone hasn't got, or
    /// Uncounted what isn't Always Allowed for them. Removing what isn't there changes nothing.
    public func applying(_ edit: FamilyListEdit) -> Policy? {
        var policy = policy
        if edit.adding {
            guard ids(of: edit.entry, in: edit.list).isEmpty else { return policy }
            guard let id = place(for: edit.entry, in: edit.list) else { return nil }
            policy[keyPath: edit.list.keyPath].insert(id)
        } else {
            policy[keyPath: edit.list.keyPath].subtract(ids(of: edit.entry, in: edit.list))
        }
        return policy
    }

    /// This kid with each of `edits` that's theirs made, in order: others' edits leave them as they are, and so does one
    /// they can't have.
    public func applying(_ edits: [FamilyListEdit]) -> FamilyMember {
        var member = self
        for edit in edits where edit.kidID == kidID {
            if let policy = member.applying(edit) { member.policy = policy }
        }
        return member
    }
}

/// One kid's list beside the rest of the family's, entry by entry. Another kid counts only for entries their phone has:
/// a kid without an app isn't out of step for not listing it.
public struct FamilyListComparison: Sendable, Hashable {
    /// Entries of this kid's list that other kids' leave out: the entry's id → those kids.
    public var leftOutBy: [UUID: Set<UUID>] = [:]
    /// Entries of other kids' lists that this kid's leaves out: the id this kid would list it by → the kids that list it.
    public var onlyIn: [UUID: Set<UUID>] = [:]

    public var isEmpty: Bool { leftOutBy.isEmpty && onlyIn.isEmpty }

    /// No differences: a list with no family to compare.
    public init() {}

    public init(_ list: PolicyList, kid: FamilyMember, others: [FamilyMember]) {
        let mine = kid.entries(in: list)
        for other in others where other.kidID != kid.kidID {
            let theirs = other.entries(in: list)
            for (entry, ids) in mine where theirs[entry] == nil && other.place(for: entry, in: list) != nil {
                for id in ids { leftOutBy[id, default: []].insert(other.kidID) }
            }
            for entry in theirs.keys where mine[entry] == nil {
                if let id = kid.place(for: entry, in: list) { onlyIn[id, default: []].insert(other.kidID) }
            }
        }
    }
}

/// A change to one of another kid's lists, made beside the same change to the kid a parent is editing ("for everyone").
public struct FamilyListEdit: Sendable, Hashable {
    public var kidID: UUID
    public var list: PolicyList
    public var entry: FamilyEntry
    public var adding: Bool

    public init(kidID: UUID, list: PolicyList, entry: FamilyEntry, adding: Bool) {
        self.kidID = kidID
        self.list = list
        self.entry = entry
        self.adding = adding
    }

    /// `edits` with `edit` after them. The opposite of one already there undoes it rather than following it: ticking an
    /// app again leaves the other kids as they were, even one who had it.
    public static func appending(_ edit: FamilyListEdit, to edits: [FamilyListEdit]) -> [FamilyListEdit] {
        var edits = edits
        if let index = edits.firstIndex(where: { $0.kidID == edit.kidID && $0.list == edit.list && $0.entry == edit.entry }) {
            if edits[index].adding != edit.adding { edits.remove(at: index) }
            return edits
        }
        edits.append(edit)
        return edits
    }
}
