import Foundation

/// The family's Categories screen (PLAN.md §15.14): every custom category, the same for every kid, with every kid's use
/// (or one kid's) over a range (`CategoryRange`) added up, each opening to its apps and websites, most used first. The same app or website on two
/// kids' phones is one row, by kind and identifier (as the family's moves go, `FamilyCategoryMoves.Key`), with their
/// seconds added; each kid's own category for it counts, so one Apple files differently on two phones shows in both.
public enum FamilyCategoryList {
    /// One kid's part: what a kid's Categories screen used to take.
    public struct KidUse: Sendable {
        /// The kid's policy in force now.
        public var policy: Policy
        /// The kid's items, as Apple has them (not `categorizing`).
        public var items: [UUID: TrackedItem]
        /// Each item's seconds (`CategoryUsage.seconds(days:items:)`).
        public var seconds: [UUID: Double]
        /// The kid's apps whose use was Safari's on their website (`WebMirror`), left out.
        public var mirrored: Set<UUID>

        public init(policy: Policy, items: [UUID: TrackedItem], seconds: [UUID: Double] = [:], mirrored: Set<UUID> = []) {
            self.policy = policy
            self.items = items
            self.seconds = seconds
            self.mirrored = mirrored
        }
    }

    /// An app or website in a category, every kid's together.
    public struct Member: Sendable, Hashable, Identifiable {
        /// The item of the kid who used it most (or, unused, the first by id), to show its name and icon and to move:
        /// a move goes by its bundle ID or domain, for every kid.
        public var item: TrackedItem
        /// Every kid's seconds on it in this category.
        public var seconds: Double
        /// Whether a kid's policy has it moved out of Apple's category.
        public var isMoved: Bool

        public var id: FamilyCategoryMoves.Key { FamilyCategoryMoves.Key(item) }
        /// Apple's category for it, on the phone of the kid whose item it shows.
        public var appleCategory: String? { item.category }

        public init(item: TrackedItem, seconds: Double, isMoved: Bool) {
            self.item = item
            self.seconds = seconds
            self.isMoved = isMoved
        }
    }

    /// A category's row.
    public struct Row: Sendable, Hashable, Identifiable {
        /// The category's key (Apple's name, or the one an own category was made with); nil for apps Apple named no
        /// category for.
        public var key: String?
        /// The name it shows with; nil with no key.
        public var name: String?
        /// Whether a kid's policy has its custom category: only those can be moved into, renamed or removed.
        public var isSetUp: Bool
        /// One of the family's own categories (removable).
        public var isOwn: Bool
        /// Every kid's seconds in it, little-used apps included (hidden ones are in Hidden, which counts nowhere).
        public var seconds: Double
        /// Most used first.
        public var members: [Member]

        public var id: String { key.map { "key:" + $0 } ?? "none" }

        public init(key: String?, name: String?, isSetUp: Bool, isOwn: Bool, seconds: Double, members: [Member]) {
            self.key = key
            self.name = name
            self.isSetUp = isSetUp
            self.isOwn = isOwn
            self.seconds = seconds
            self.members = members
        }
    }

    /// Less use than this, every kid's together, isn't listed, unless it was moved.
    public static let minimumSeconds: Double = 60

    /// Every category set up in any kid's policy, and those Apple's data names (and apps with none) where something
    /// was used, most used first; moved ones are listed even unused. Not Hidden (`CustomCategories.hiddenKey`): its
    /// apps and websites count nowhere and are listed apart (`hidden`).
    public static func build(_ kids: [KidUse], family: FamilyCategories) -> [Row] {
        struct Total {
            var item: TrackedItem
            var most: Double
            var seconds: Double = 0
            var moved = false
        }
        func better(_ item: TrackedItem, _ seconds: Double, than total: Total) -> Bool {
            seconds > total.most || (seconds == total.most && item.id.uuidString < total.item.id.uuidString)
        }
        var totals: [String?: [FamilyCategoryMoves.Key: Total]] = [:]
        var seconds: [String?: Double] = [:]
        var setUp: Set<String> = []
        for kid in kids {
            let custom = CustomCategories(policy: kid.policy, items: kid.items)
            setUp.formUnion(custom.groups.compactMap(\.category))
            for category in CategoryUsage.build(kid.seconds, items: custom.categorizing(kid.items), excluding: kid.mirrored) {
                seconds[category.name, default: 0] += category.seconds
                for app in category.apps {
                    guard let item = kid.items[app.id] else { continue }
                    let id = FamilyCategoryMoves.Key(item)
                    var total = totals[category.name]?[id] ?? Total(item: item, most: app.seconds)
                    total.seconds += app.seconds
                    total.moved = total.moved || custom.moved[item.id] != nil
                    if better(item, app.seconds, than: total) {
                        total.item = item
                        total.most = app.seconds
                    }
                    totals[category.name, default: [:]][id] = total
                }
            }
            // Moved ones the kid didn't use still show in the category they were moved to.
            for group in custom.groups {
                guard let key = group.category, key != CustomCategories.hiddenKey else { continue }
                for itemID in group.moved.sorted(by: { $0.uuidString < $1.uuidString }) {
                    guard let item = kid.items[itemID], FamilyCategoryMoves.moves(item) else { continue }
                    let id = FamilyCategoryMoves.Key(item)
                    var total = totals[key]?[id] ?? Total(item: item, most: 0)
                    total.moved = true
                    if total.seconds == 0, better(item, 0, than: total) { total.item = item }
                    totals[key, default: [:]][id] = total
                }
            }
        }
        /// `listSmall`: a category with nothing over the minimum lists its little-used apps rather than none.
        func members(_ key: String?, listSmall: Bool = false) -> [Member] {
            let all = Array((totals[key] ?? [:]).values)
            var shown = all.filter { $0.moved || $0.seconds >= minimumSeconds }
            if listSmall, !shown.contains(where: { $0.seconds >= minimumSeconds }) {
                shown = all.filter { $0.moved || $0.seconds > 0 }
            }
            return shown
                .sorted { ($0.seconds, $1.item.identifier) > ($1.seconds, $0.item.identifier) }
                .map { Member(item: $0.item, seconds: $0.seconds, isMoved: $0.moved) }
        }
        setUp.remove(CustomCategories.hiddenKey)
        var rows = setUp.map { key in
            Row(key: key, name: family.name(of: key), isSetUp: true, isOwn: family.own.contains(key),
                seconds: seconds[key] ?? 0, members: members(key, listSmall: true))
        }
        for key in Set(seconds.keys).union(totals.keys) where key.map(setUp.contains) != true {
            let listed = members(key)
            guard !listed.isEmpty else { continue }
            rows.append(Row(key: key, name: key.map(family.name), isSetUp: false, isOwn: false,
                            seconds: seconds[key] ?? 0, members: listed))
        }
        return rows.sorted { ($0.seconds, $1.name ?? "") > ($1.seconds, $0.name ?? "") }
    }

    /// A choice in an app's or website's "Move to" menu.
    public struct MoveChoice: Sendable, Hashable, Identifiable {
        /// The category's key, which `FamilyCategoryMoves.move` takes.
        public var key: String
        /// The name it shows with, "Games (Apple's)" for Apple's own category for the app: choosing that moves it back.
        public var title: String

        public var id: String { key }

        public init(key: String, title: String) {
            self.key = key
            self.title = title
        }
    }

    /// The "Move to" menu of an app or website in category `current` (its key; nil for none), as on the Categories
    /// screen: every category set up in any kid's policy but that one, by name, with Apple's own category for it
    /// (`apple`) marked.
    public static func moveChoices(policies: [Policy], family: FamilyCategories, current: String?,
                                   apple: String?) -> [MoveChoice] {
        let keys = Set(policies.flatMap { $0.groups.filter(\.isCategory).compactMap(\.category) })
        return keys.filter { $0 != current }
            .map { key in (key: key, name: family.name(of: key)) }
            .sorted {
                switch $0.name.localizedCaseInsensitiveCompare($1.name) {
                case .orderedAscending: true
                case .orderedDescending: false
                case .orderedSame: $0.key < $1.key
                }
            }
            .map { MoveChoice(key: $0.key, title: $0.key == apple ? "\($0.name) (Apple's)" : $0.name) }
    }

    /// Every kid's apps and websites in the Hidden category (`CustomCategories.hiddenKey`), one for each bundle ID or
    /// domain, by name.
    public static func hidden(_ kids: [KidUse]) -> [TrackedItem] {
        var hidden: [FamilyCategoryMoves.Key: TrackedItem] = [:]
        for kid in kids {
            let custom = CustomCategories(policy: kid.policy, items: kid.items)
            for item in kid.items.values where FamilyCategoryMoves.moves(item) && custom.isHidden(item) {
                let id = FamilyCategoryMoves.Key(item)
                if let kept = hidden[id], kept.id.uuidString < item.id.uuidString { continue }
                hidden[id] = item
            }
        }
        return hidden.values.sorted {
            switch $0.displayName.localizedCaseInsensitiveCompare($1.displayName) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: $0.identifier < $1.identifier
            }
        }
    }
}
