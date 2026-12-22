import Foundation

/// The parents' version of Apple's categories (PLAN.md §15.14): a group for each (`ItemGroup.category`) holding Apple's
/// category items and the apps and websites moved into it from another category. Downtime, limits, Always Allowed,
/// Uncounted and Blocked name these groups, never Apple's categories. A moved app counts and is blocked only with its new
/// category: `categorizing` gives it that category for counting and lists, Apple's category shields let it through
/// (`movedOut`), and its own token is shielded with its new category (`Policy.resolved(items:)`).
public struct CustomCategories: Sendable {
    /// The custom categories, by name.
    public let groups: [ItemGroup]
    /// Each moved app and website → its custom category: the item moved, the scanned items matched to it (their tokens
    /// shield it) and, for a scanned item moved, its match.
    public let moved: [UUID: ItemGroup]

    public init(policy: Policy, items: [UUID: TrackedItem]) {
        groups = policy.groups.filter(\.isCategory).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        var moved: [UUID: ItemGroup] = [:]
        // Where an app sits in two groups' `moved` (never by a move, which takes it out of every other), the first by
        // key wins: by name, renaming a category, which needs no Face ID, could change what an app counts under.
        for group in groups.sorted(by: { ($0.category ?? "", $0.id.uuidString) < ($1.category ?? "", $1.id.uuidString) }) {
            for id in group.moved.sorted(by: { $0.uuidString < $1.uuidString }) where moved[id] == nil {
                moved[id] = group
                if let match = items[id]?.match, moved[match] == nil { moved[match] = group }
            }
        }
        for item in items.values {
            if moved[item.id] == nil, let match = item.match, let group = moved[match] { moved[item.id] = group }
        }
        self.moved = moved
    }

    /// The key of the family's Hidden category (PLAN.md §15.14): one of the family's own that every family has, named
    /// "Hidden" for good (it can't be renamed or removed). Apps and websites moved into it (ads, trackers, sign-in
    /// pages) leave the lists, and their time counts nowhere: not in day totals, category totals or limits.
    public static let hiddenKey = "Hidden"

    /// Whether `item`, with its category as `categorizing` gives it, is in the Hidden category.
    public static func isHidden(_ item: TrackedItem?) -> Bool {
        item?.kind != .category && item?.category == hiddenKey
    }

    /// Whether `item` (a scanned one through its match) is in the Hidden category.
    public func isHidden(_ item: TrackedItem) -> Bool {
        group(of: item)?.category == Self.hiddenKey
    }

    /// The category name `item` counts under: its custom category's for one moved, else Apple's.
    public func categoryName(of item: TrackedItem) -> String? {
        moved[item.id]?.category ?? item.category
    }

    /// The custom category `item` is in: the one it was moved to, else the one for Apple's category; nil for an app
    /// Apple named no category for, or whose category has no group yet.
    public func group(of item: TrackedItem) -> ItemGroup? {
        moved[item.id] ?? categoryName(of: item).flatMap { name in groups.first { $0.category == name } }
    }

    /// `items` with each moved app's and website's `category` its custom category's: what counting, category shields'
    /// exceptions and lists go by. Apple's category items stay as they are.
    public func categorizing(_ items: [UUID: TrackedItem]) -> [UUID: TrackedItem] {
        guard !moved.isEmpty else { return items }
        var items = items
        for (id, group) in moved where items[id] != nil && items[id]?.kind != .category {
            items[id]?.category = group.category
        }
        return items
    }

    /// Apps and websites Apple puts in one of `categories` (names) that were moved to another: a shield of those
    /// categories lets them through, and iOS's threshold event for them would count them. `items` as Apple has them.
    public func movedOut(of categories: Set<String>, items: [UUID: TrackedItem]) -> Set<UUID> {
        guard !categories.isEmpty else { return [] }
        return Set(moved.compactMap { id, group in
            guard let item = items[id] else { return nil }
            let apple = item.category ?? item.match.flatMap { items[$0]?.category }
            guard let apple, categories.contains(apple), apple != group.category else { return nil }
            return id
        })
    }

    /// The apps and websites moved into the custom categories for `categories` (names).
    public func movedIn(to categories: Set<String>) -> Set<UUID> {
        guard !categories.isEmpty else { return [] }
        return Set(moved.filter { $0.value.category.map(categories.contains) == true }.keys)
    }

    /// The name a category shows with: its custom category's, which parents can change, else `key` itself (what
    /// `TrackedItem.category` and `ItemGroup.category` hold).
    public func name(of key: String) -> String {
        groups.first { $0.category == key }?.name ?? key
    }

    /// Apple's categories, as Apple's data names them. A category of the parents' own can't take one of these names,
    /// even one the kids' phones haven't seen yet.
    public static let appleCategories: Set<String> = [
        "Creativity", "Education", "Entertainment", "Games", "Health & Fitness", "Information & Reading", "Other",
        "Productivity & Finance", "Shopping & Food", "Social", "System", "Travel", "Utilities",
    ]
}

extension Policy {
    /// A custom category's id: the same on every parent's phone, so two phones setting up categories agree.
    public static func categoryGroupID(kid: UUID, category: String) -> UUID {
        Replay.stableUUID("custom-category", kid.uuidString, category)
    }

    /// The policy with a custom category for each of Apple's categories the kid's phone has seen, each holding Apple's
    /// category items for it (scanned ones matched later join), and every use of an Apple category (Downtime, limits,
    /// Always Allowed, Uncounted, Blocked, and what temporary changes change back to) naming its custom category
    /// instead. The parents' own groups keep Apple's categories (groups don't nest); those stand for the custom
    /// categories anyway (`resolved(items:)`). Doing it twice changes nothing.
    public func withCustomCategories(items: [UUID: TrackedItem]) -> Policy {
        // Category items by Apple's name: their own, or a scanned one's match's.
        var byName: [String: Set<UUID>] = [:]
        for item in items.values where item.kind == .category && item.kidID == kidID {
            let name = item.isScanned ? item.match.flatMap { items[$0] }?.identifier : item.identifier
            if let name { byName[name, default: []].insert(item.id) }
        }
        var policy = self
        var groupOf: [UUID: UUID] = [:]
        for (name, ids) in byName.sorted(by: { $0.key < $1.key }) {
            let id = Self.categoryGroupID(kid: kidID, category: name)
            if let index = policy.groups.firstIndex(where: { $0.id == id }) {
                policy.groups[index].items.formUnion(ids)
            } else {
                policy.groups.append(ItemGroup(id: id, name: name, items: ids, category: name))
            }
            for item in ids { groupOf[item] = id }
        }
        guard !groupOf.isEmpty else { return self }
        policy.replaceCategories(groupOf)
        for index in policy.temporary.indices {
            policy.temporary[index].before.replaceCategories(groupOf)
            policy.temporary[index].after.replaceCategories(groupOf)
        }
        return policy
    }

    /// Apple's category items named in Downtime, limits, Always Allowed, Uncounted and Blocked → their
    /// custom category.
    private mutating func replaceCategories(_ groupOf: [UUID: UUID]) {
        func replace(_ ids: Set<UUID>) -> Set<UUID> { Set(ids.map { groupOf[$0] ?? $0 }) }
        // Uncounted first: setting Always Allowed keeps only Uncounted entries it holds.
        let uncounted = replace(self.uncounted)
        alwaysAllowed = replace(alwaysAllowed)
        self.uncounted = uncounted
        blocked = replace(blocked)
        for index in limits.indices { limits[index].items = replace(limits[index].items) }
        for index in downtime.indices { downtime[index].items = replace(downtime[index].items) }
    }

    /// Adds a category of the parents' own named `name`, which is also its key; nil when the policy already has a
    /// category by that name or key (check `FamilyCategories.isTaken` across the family first).
    @discardableResult
    public mutating func addOwnCategory(_ name: String) -> UUID? {
        guard let name = FamilyCategories.cleaned(name),
              !groups.contains(where: { $0.isCategory && ($0.category == name || $0.name == name) }) else { return nil }
        let id = Self.categoryGroupID(kid: kidID, category: name)
        groups.append(ItemGroup(id: id, name: name, category: name, isOwn: true))
        return id
    }

    /// Whether anything is in the Hidden category (`CustomCategories.hiddenKey`): then the day's total leaves its apps
    /// out, which needs the web mirror (`DayTotal`, `RuleEngine`) as Uncounted does.
    public var hidesAnything: Bool {
        groups.contains { $0.category == CustomCategories.hiddenKey && !$0.moved.isEmpty }
    }

    /// Renames the category with key `key`; an empty name, or the key itself, goes back to the key. Hidden keeps its
    /// name.
    public mutating func renameCategory(_ key: String, to name: String) {
        guard key != CustomCategories.hiddenKey else { return }
        let name = FamilyCategories.cleaned(name) ?? key
        for index in groups.indices where groups[index].category == key { groups[index].name = name }
    }

    /// Removes a category of the parents' own and every use of it; its apps go back to Apple's categories. Never one of
    /// Apple's, even one marked own by mistake, and never Hidden.
    public mutating func removeOwnCategory(_ key: String) {
        guard !CustomCategories.appleCategories.contains(key), key != CustomCategories.hiddenKey else { return }
        for group in groups where group.isOwn && group.category == key { removeGroup(group.id) }
    }

    /// Moves an app or website (Apple's item) to custom category `groupID`, or with nil back to Apple's category. Moving
    /// one to the custom category of Apple's own category for it is moving it back.
    public mutating func move(_ itemID: UUID, to groupID: UUID?, items: [UUID: TrackedItem]) {
        for index in groups.indices where groups[index].isCategory { groups[index].moved.remove(itemID) }
        guard let groupID, let index = groups.firstIndex(where: { $0.id == groupID && $0.isCategory }) else { return }
        let apple = items[itemID]?.category
        if groups[index].category != apple { groups[index].moved.insert(itemID) }
    }
}

extension Policy {
    /// The policy with `current`'s custom categories (names, the family's own, and the apps and websites moved between
    /// them) in place of its own, and its own other groups and rules. For a draft of the Screen Time screen, which
    /// doesn't edit categories, against the saved policy: Settings › Categories saves at once, while the draft is open
    /// too, and a draft saved whole would undo that. A category gone from `current` (removed) leaves the rules too.
    /// Groups keep `current`'s order, so a draft with no edits of its own equals `current`.
    public func keepingCategories(of current: Policy) -> Policy {
        var policy = self
        let kept = Set(current.groups.filter(\.isCategory).map(\.id))
        for group in groups where group.isCategory && !kept.contains(group.id) { policy.removeGroup(group.id) }
        let own = Dictionary(policy.groups.filter { !$0.isCategory }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var merged = current.groups.compactMap { group in group.isCategory ? group : own[group.id] }
        let listed = Set(merged.map(\.id))
        merged += policy.groups.filter { !$0.isCategory && !listed.contains($0.id) }
        policy.groups = merged
        return policy
    }
}

/// The family's moves (PLAN.md §15.14): which custom category an app or website is in, by bundle ID or domain, the same
/// for every kid. Each kid's policy holds its own copy (`ItemGroup.moved`, what its phone enforces); a parent's move
/// goes to every kid's policy (`Policy.withFamilyMoves`), and kids who see the app later get it at set-up.
public struct FamilyCategoryMoves: Sendable, Hashable {
    public struct Key: Sendable, Hashable {
        public var kind: ItemKind
        public var identifier: String

        public init(_ item: TrackedItem) {
            kind = item.kind
            identifier = item.identifier
        }

        public init(kind: ItemKind, identifier: String) {
            self.kind = kind
            self.identifier = identifier
        }
    }

    /// Each moved app and website → the name of Apple's category its custom category starts from.
    public private(set) var categories: [Key: String]

    /// Apps and websites (Apple's items) that move: not categories, and not scanned items, whose identifiers differ
    /// between kids.
    public static func moves(_ item: TrackedItem) -> Bool {
        item.kind != .category && !item.isScanned
    }

    /// The moves in the kids' policies. Where they disagree (moves made before they were shared), a move beats none and
    /// the newest policy's beats the rest.
    public init(policies: [Policy], items: [UUID: TrackedItem]) {
        var categories: [Key: String] = [:]
        for policy in policies.sorted(by: { ($0.updatedAt, $0.kidID.uuidString) > ($1.updatedAt, $1.kidID.uuidString) }) {
            for group in policy.groups {
                guard let category = group.category else { continue }
                for id in group.moved {
                    guard let item = items[id], Self.moves(item) else { continue }
                    let key = Key(item)
                    if categories[key] == nil, item.category != category { categories[key] = category }
                }
            }
        }
        self.categories = categories
    }

    /// The custom category `item` is moved to, by Apple's category name; nil when it's in Apple's own.
    public func category(of item: TrackedItem) -> String? {
        guard Self.moves(item), let category = categories[Key(item)], category != item.category else { return nil }
        return category
    }

    /// Moves `item`'s app or website, for every kid, to the custom category with key `category`; nil moves it back to
    /// Apple's, on each kid's phone the category Apple files it in there. A category that's Apple's own for `item` is
    /// kept, a move for kids whose phones file it elsewhere (`category(of:)` tells each kid's apart): to send it back
    /// for everyone, pass nil.
    public mutating func move(_ item: TrackedItem, to category: String?) {
        guard Self.moves(item) else { return }
        categories[Key(item)] = category
    }

    /// Moves `key` (an app's or website's kind and identifier, for every kid) to `category`; nil is Apple's.
    public mutating func move(_ key: Key, to category: String?) {
        guard key.kind != .category, !key.identifier.hasPrefix(TrackedItem.scannedPrefix) else { return }
        categories[key] = category
    }

    /// Moves everything in `category` back to Apple's categories: it's being removed.
    public mutating func emptying(_ category: String) {
        categories = categories.filter { $0.value != category }
    }

    /// No moves.
    public init() {
        categories = [:]
    }

    /// The apps and websites in the Hidden category (`CustomCategories.hiddenKey`), by kind and identifier.
    public var hidden: Set<Key> {
        Set(categories.filter { $0.value == CustomCategories.hiddenKey }.keys)
    }

    /// Whether `item` (a scanned one through its match) is in the Hidden category, for every kid: lists leave it out.
    public func isHidden(_ item: TrackedItem, in items: [UUID: TrackedItem]) -> Bool {
        guard !categories.isEmpty else { return false }
        let named = item.isScanned ? item.match.flatMap { items[$0] } ?? item : item
        return Self.moves(named) && categories[Key(named)] == CustomCategories.hiddenKey
    }

    /// `items` without the hidden ones, for lists.
    public func listed(_ items: [TrackedItem], in all: [UUID: TrackedItem]) -> [TrackedItem] {
        guard categories.values.contains(CustomCategories.hiddenKey) else { return items }
        return items.filter { !isHidden($0, in: all) }
    }
}

extension Policy {
    /// The policy with each of the kid's apps and websites in the custom category the family's moves give it, adding
    /// that category when the kid's phone hasn't seen it (its items join at set-up). `items` are the kid's; moves of
    /// items it doesn't have are kept.
    public func withFamilyMoves(_ moves: FamilyCategoryMoves, items: [UUID: TrackedItem]) -> Policy {
        var policy = self
        let own = items.values.filter { $0.kidID == kidID && FamilyCategoryMoves.moves($0) }
        for index in policy.groups.indices where policy.groups[index].isCategory {
            policy.groups[index].moved.subtract(own.map(\.id))
        }
        for item in own.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            guard let category = moves.category(of: item) else { continue }
            let id = Self.categoryGroupID(kid: kidID, category: category)
            if let index = policy.groups.firstIndex(where: { $0.id == id }) {
                policy.groups[index].moved.insert(item.id)
            } else {
                // Named with its key: callers follow with `withFamilyCategories`, which gives it the family's name
                // and marks one of its own. Saved without that, this newer policy would undo a rename for every kid.
                policy.groups.append(ItemGroup(id: id, name: category, category: category, moved: [item.id]))
            }
        }
        return policy
    }
}

/// The family's category names and its own categories (PLAN.md §15.14), the same for every kid. Each kid's policy holds
/// its own copy (each category group's `name`, and a group for each own category), which parents save to every kid at
/// once; kids who get a policy later get them at set-up (`Policy.withFamilyCategories`).
public struct FamilyCategories: Sendable, Hashable {
    /// Category key → the name parents gave it, where it isn't the key.
    public private(set) var names: [String: String]
    /// The keys of the family's own categories, Hidden (`CustomCategories.hiddenKey`) always among them.
    public private(set) var own: Set<String>

    /// From the kids' policies: a key's name from the newest policy that has the category, own categories from any.
    /// Hidden is every family's, with its own name.
    public init(policies: [Policy]) {
        var named: [String: String] = [:]
        var own: Set<String> = []
        for policy in policies.sorted(by: { ($0.updatedAt, $0.kidID.uuidString) > ($1.updatedAt, $1.kidID.uuidString) }) {
            for group in policy.groups {
                guard let key = group.category else { continue }
                if named[key] == nil { named[key] = group.name }
                // One of Apple's is never the family's own, whatever a policy says.
                if group.isOwn, !CustomCategories.appleCategories.contains(key) { own.insert(key) }
            }
        }
        own.insert(CustomCategories.hiddenKey)
        named[CustomCategories.hiddenKey] = nil
        names = named.filter { $0.key != $0.value }
        self.own = own
    }

    /// The name category `key` shows with.
    public func name(of key: String) -> String { names[key] ?? key }

    /// Without category `key`: it's being removed, so set-up mustn't add it back or keep its name. Never Hidden.
    public mutating func remove(_ key: String) {
        guard key != CustomCategories.hiddenKey else { return }
        own.remove(key)
        names[key] = nil
    }

    /// Whether `name` is already a category's name or key, Apple's or the family's (case and spacing ignored), other
    /// than category `except`'s own.
    public func isTaken(_ name: String, except: String? = nil) -> Bool {
        guard let name = Self.cleaned(name)?.lowercased() else { return true }
        let keys = CustomCategories.appleCategories.union(own).union(names.keys)
        return keys.contains { key in
            key != except && (key.lowercased() == name || self.name(of: key).lowercased() == name)
        }
    }

    /// Trimmed, with runs of spaces made one; nil when nothing's left.
    static func cleaned(_ name: String) -> String? {
        let words = name.split(whereSeparator: \.isWhitespace)
        return words.isEmpty ? nil : words.joined(separator: " ")
    }
}

extension Policy {
    /// The policy with the family's own categories (added where the kid lacks one) and every category's name as the
    /// family has it. Doing it twice changes nothing.
    public func withFamilyCategories(_ family: FamilyCategories) -> Policy {
        var policy = self
        for key in family.own.sorted() {
            if let index = policy.groups.firstIndex(where: { $0.category == key }) {
                policy.groups[index].isOwn = true
            } else {
                policy.groups.append(ItemGroup(id: Self.categoryGroupID(kid: kidID, category: key), name: key,
                                               category: key, isOwn: true))
            }
        }
        for index in policy.groups.indices {
            guard let key = policy.groups[index].category else { continue }
            policy.groups[index].name = family.name(of: key)
        }
        return policy
    }
}
