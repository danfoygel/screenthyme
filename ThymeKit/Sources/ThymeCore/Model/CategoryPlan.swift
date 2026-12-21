import Foundation

/// A whole sorting of the family's categories at once (PLAN.md §15.14), for development: names for Apple's categories,
/// categories of the family's own, moves and hidden apps, read from a file a parent's phone is launched with
/// (`-applyCategoryPlan`). Applying it is what doing each by hand would do, for every kid.
public struct CategoryPlan: Codable, Sendable, Hashable {
    public struct Item: Codable, Sendable, Hashable {
        public var kind: ItemKind
        /// Bundle ID or domain, as in Apple's data.
        public var identifier: String
        /// For a move: the category, by its key (Apple's name, or an own category's) or its new name; nil is Apple's.
        public var to: String?

        public init(kind: ItemKind, identifier: String, to: String? = nil) {
            self.kind = kind
            self.identifier = identifier
            self.to = to
        }
    }

    public enum Problem: Error, Equatable, CustomStringConvertible {
        /// A name for an Apple category that isn't one of Apple's.
        case notAppleCategory(String)
        /// An own category named like one of Apple's, or two categories given one name.
        case nameTaken(String)
        /// A move to a category that's neither Apple's nor the family's.
        case unknownCategory(String)

        public var description: String {
            switch self {
            case let .notAppleCategory(name): "\u{201C}\(name)\u{201D} isn't one of Apple's categories"
            case let .nameTaken(name): "\u{201C}\(name)\u{201D} names two categories"
            case let .unknownCategory(name): "No category \u{201C}\(name)\u{201D}"
            }
        }
    }

    /// Apple's category → its name for the family.
    public var renamed: [String: String]
    /// Categories of the family's own, by name.
    public var custom: [String]
    public var moves: [Item]
    public var hidden: [Item]

    public init(renamed: [String: String] = [:], custom: [String] = [], moves: [Item] = [], hidden: [Item] = []) {
        self.renamed = renamed
        self.custom = custom
        self.moves = moves
        self.hidden = hidden
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        renamed = try container.decodeIfPresent([String: String].self, forKey: .renamed) ?? [:]
        custom = try container.decodeIfPresent([String].self, forKey: .custom) ?? []
        moves = try container.decodeIfPresent([Item].self, forKey: .moves) ?? []
        hidden = try container.decodeIfPresent([Item].self, forKey: .hidden) ?? []
    }

    /// The category key `name` stands for: a key itself, or a new name for one of Apple's.
    func key(for name: String, existing: FamilyCategories) throws -> String {
        let keys = CustomCategories.appleCategories.union(custom).union(existing.own)
        if keys.contains(name) { return name }
        if let apple = renamed.first(where: { $0.value == name })?.key { return apple }
        if let key = keys.first(where: { existing.name(of: $0) == name }) { return key }
        throw Problem.unknownCategory(name)
    }

    /// The kids' policies and the family's names with the plan applied. `items` are every kid's; a move of an app no
    /// kid has yet is kept for when one does. Applying twice changes nothing more.
    public func applied(to policies: [Policy], items: [UUID: TrackedItem], appNames: AppNames,
                        now: Date = Date()) throws -> (policies: [Policy], appNames: AppNames) {
        let existing = FamilyCategories(policies: policies)
        for key in renamed.keys where !CustomCategories.appleCategories.contains(key) {
            throw Problem.notAppleCategory(key)
        }
        var names: Set<String> = []
        for name in Array(renamed.values) + custom {
            guard !CustomCategories.appleCategories.subtracting(renamed.keys).contains(name), names.insert(name).inserted
            else { throw Problem.nameTaken(name) }
        }

        var moves = FamilyCategoryMoves(policies: policies, items: items)
        let byKey = Dictionary(items.values.filter(FamilyCategoryMoves.moves).map { (FamilyCategoryMoves.Key($0), $0) },
                               uniquingKeysWith: { a, _ in a })
        for move in self.moves {
            let target = try move.to.map { try key(for: $0, existing: existing) }
            let key = FamilyCategoryMoves.Key(kind: move.kind, identifier: move.identifier)
            if let item = byKey[key] { moves.move(item, to: target) } else { moves.move(key, to: target) }
        }

        let updated = policies.map { policy in
            var policy = policy.withCustomCategories(items: items)
            for name in custom { policy.addOwnCategory(name) }
            // The family's names first, so a group set-up or a move adds keeps a rename the plan doesn't repeat.
            policy = policy.withFamilyMoves(moves, items: items).withFamilyCategories(existing)
            for (key, name) in renamed { policy.renameCategory(key, to: name) }
            return policy
        }
        var appNames = appNames
        for item in hidden {
            let key = AppNames.key(kind: item.kind, identifier: item.identifier)
            if !appNames.hidden.contains(key) { appNames = appNames.hiding(true, key: key, at: now) }
        }
        return (updated, appNames)
    }
}
