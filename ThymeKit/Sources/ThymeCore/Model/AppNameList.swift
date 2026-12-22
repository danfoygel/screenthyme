import Foundation

/// ScreenThyme › Settings › App names and icons: every kid's apps and websites, one row for each bundle ID or domain
/// (as the family's names go, `AppNames`), by the name they show, to give one a name or icon of the family's own.
/// Scanned items go by their match, so they aren't listed apart; categories are named in Categories.
public enum AppNameList {
    public struct Row: Sendable, Hashable, Identifiable {
        /// The item to show its icon and to name: of every kid's for this app or website, the first by id.
        public var item: TrackedItem
        /// The App Store's name or the item's own, without a parent's.
        public var appleName: String
        /// The parent's name, if one is set.
        public var name: String?
        /// In the Hidden category (`FamilyCategoryMoves.isHidden`); still listed here, to rename.
        public var isHidden: Bool

        public var id: FamilyCategoryMoves.Key { FamilyCategoryMoves.Key(item) }
        public var isRenamed: Bool { name != nil }
        /// The name it shows with: the parent's, else Apple's.
        public var shownName: String { name ?? appleName }

        public init(item: TrackedItem, appleName: String, name: String?, isHidden: Bool) {
            self.item = item
            self.appleName = appleName
            self.name = name
            self.isHidden = isHidden
        }
    }

    /// Each kid's items (`kids`) as rows, by the name they show (then bundle ID or domain), apps and websites
    /// together. `appleName` is the App Store's name or the item's own, without a parent's; `moves` are the family's,
    /// whose Hidden category marks rows hidden.
    public static func build(_ kids: [[UUID: TrackedItem]], names: AppNames, moves: FamilyCategoryMoves = FamilyCategoryMoves(),
                             appleName: (TrackedItem) -> String) -> [Row] {
        var chosen: [FamilyCategoryMoves.Key: (item: TrackedItem, items: [UUID: TrackedItem])] = [:]
        for items in kids {
            for item in items.values where !item.isScanned && item.kind != .category && !item.identifier.isEmpty {
                let key = FamilyCategoryMoves.Key(item)
                if let kept = chosen[key], kept.item.id.uuidString < item.id.uuidString { continue }
                chosen[key] = (item, items)
            }
        }
        let rows = chosen.values.map { item, items in
            Row(item: item, appleName: appleName(item), name: names.name(for: item, in: items),
                isHidden: moves.isHidden(item, in: items))
        }
        return rows.sorted { a, b in
            switch a.shownName.localizedCaseInsensitiveCompare(b.shownName) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: (a.item.identifier, a.item.kind.rawValue) < (b.item.identifier, b.item.kind.rawValue)
            }
        }
    }

    /// The rows whose name (the parent's or Apple's), bundle ID or domain holds `query`, ignoring case and accents;
    /// every row for an empty query.
    public static func matching(_ rows: [Row], query: String) -> [Row] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return rows }
        return rows.filter { row in
            [row.name, row.appleName, row.item.identifier].contains { $0?.localizedStandardContains(query) == true }
        }
    }
}
