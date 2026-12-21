import Foundation

/// A few apps and websites that show what each category holds, for the family policy screen: each category's most used
/// over the last week, across every kid. The same app or website on two kids' phones is one example, by kind and
/// identifier, with their seconds added; each kid's own category for it counts (the family's moves included).
public enum CategoryExamples {
    /// One example: an app or website and every kid's seconds on it.
    public struct Example: Sendable, Hashable {
        /// The item of the kid who used it most, to show its name and icon.
        public var item: TrackedItem
        /// Every kid's seconds on it, together.
        public var seconds: Double

        public init(item: TrackedItem, seconds: Double) {
            self.item = item
            self.seconds = seconds
        }
    }

    /// One kid's use, as `CategoryUsage.build` takes it.
    public struct KidUse: Sendable {
        /// Each item's seconds (`CategoryUsage.seconds(days:items:)`).
        public var seconds: [UUID: Double]
        /// The kid's items, with the family's moves (`CustomCategories.categorizing`).
        public var items: [UUID: TrackedItem]
        /// The kid's apps whose use was Safari's on their website (`WebMirror`), left out.
        public var mirrored: Set<UUID>

        public init(seconds: [UUID: Double], items: [UUID: TrackedItem], mirrored: Set<UUID> = []) {
            self.seconds = seconds
            self.items = items
            self.mirrored = mirrored
        }
    }

    /// Examples a category shows at most.
    public static let limit = 3
    /// Less use than this, every kid's together, isn't an example.
    public static let minimumSeconds: Double = 60

    /// Category key → its most used apps and websites, most first: at most `limit`, each used at least
    /// `minimumSeconds` in all. Apps parents hid from lists (`AppNames`), iOS's sheets over apps, scanned items and
    /// uncategorized apps are left out; a category nobody used has no entry.
    public static func build(_ kids: [KidUse], hidden: AppNames = AppNames(), limit: Int = limit) -> [String: [Example]] {
        struct Total {
            var item: TrackedItem
            var most: Double
            var seconds: Double
        }
        var totals: [String: [FamilyCategoryMoves.Key: Total]] = [:]
        for kid in kids {
            for category in CategoryUsage.build(kid.seconds, items: kid.items, excluding: kid.mirrored) {
                guard let key = category.name else { continue }
                for app in category.apps {
                    guard let item = kid.items[app.id], !item.isOverlay, !hidden.isHidden(item, in: kid.items) else {
                        continue
                    }
                    let id = FamilyCategoryMoves.Key(item)
                    var total = totals[key]?[id] ?? Total(item: item, most: app.seconds, seconds: 0)
                    total.seconds += app.seconds
                    if app.seconds > total.most || (app.seconds == total.most && item.id.uuidString < total.item.id.uuidString) {
                        total.item = item
                        total.most = app.seconds
                    }
                    totals[key, default: [:]][id] = total
                }
            }
        }
        return totals.mapValues { byItem in
            byItem.values.filter { $0.seconds >= minimumSeconds }
                .sorted { ($0.seconds, $1.item.identifier) > ($1.seconds, $0.item.identifier) }
                .prefix(max(limit, 0))
                .map { Example(item: $0.item, seconds: $0.seconds) }
        }
        .filter { !$0.value.isEmpty }
    }

    /// `recent`'s examples, with each category that has fewer than `limit` filled up from `older` (a longer window's
    /// examples), most used first, leaving out those it already shows (the same kind and identifier).
    public static func filling(_ recent: [String: [Example]], from older: [String: [Example]],
                               limit: Int = limit) -> [String: [Example]] {
        var result = recent
        for (key, extra) in older {
            var shown = result[key] ?? []
            guard shown.count < limit else { continue }
            var seen = Set(shown.map { FamilyCategoryMoves.Key($0.item) })
            for example in extra where shown.count < limit {
                if seen.insert(FamilyCategoryMoves.Key(example.item)).inserted { shown.append(example) }
            }
            if !shown.isEmpty { result[key] = shown }
        }
        return result
    }
}
