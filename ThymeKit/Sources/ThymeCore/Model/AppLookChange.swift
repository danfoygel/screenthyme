import Foundation

/// One parent's change to the name or icon an app, website or category shows on every phone (`AppNames`, `AppIcon`),
/// for the Alerts screen's Edits: who, when, and what it was before, with Apple's name, since a name like "Calculator"
/// could hide what an app is. Saved as `AppLookChange.<id>`; only parents' phones read them. Names and icons cover the
/// whole family, so it belongs to no kid.
public struct AppLookChange: Codable, Sendable, Hashable, Identifiable {
    public enum What: Codable, Sendable, Hashable {
        /// The parent's name before and after; nil is Apple's.
        case name(from: String?, to: String?)
        /// A picture chosen (`true`) or Apple's icon back (`false`), with the parent's name for it then, if any.
        case icon(chosen: Bool, name: String?)
        /// Hidden from lists (`true`) or shown again (`false`), with the parent's name for it then, if any. Only in
        /// records saved before hiding became a move to the Hidden category (`PolicyEdit.categoryMove` now).
        case hidden(Bool, name: String?)
    }

    public var id: UUID
    public var at: Date
    /// The parent's name, as on their grants (`AppModel.senderName`).
    public var by: String
    public var kind: ItemKind
    /// Bundle ID, domain or category, as in Apple's data (a scanned item's match's).
    public var identifier: String
    /// The App Store's name or the item's own, without a parent's.
    public var appleName: String
    public var what: What

    public init(id: UUID = UUID(), at: Date, by: String, kind: ItemKind, identifier: String, appleName: String,
                what: What) {
        self.id = id
        self.at = at
        self.by = by
        self.kind = kind
        self.identifier = identifier
        self.appleName = appleName
        self.what = what
    }

    /// A rename, or nil when the name stays as it was (blank and Apple's own count as Apple's).
    public static func rename(from old: String?, to new: String?, at: Date, by: String, kind: ItemKind,
                              identifier: String, appleName: String) -> AppLookChange? {
        func parents(_ name: String?) -> String? {
            guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
                  name != appleName.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
            return name
        }
        let (from, to) = (parents(old), parents(new))
        guard from != to else { return nil }
        return AppLookChange(at: at, by: by, kind: kind, identifier: identifier, appleName: appleName,
                             what: .name(from: from, to: to))
    }

    /// One line for Edits, then lines of detail.
    public func describe() -> (title: String, details: [String]) {
        func quoted(_ name: String) -> String { "\u{201C}\(name)\u{201D}" }
        switch what {
        case let .name(from, to):
            let was = from.map { "Was \(quoted($0))" } ?? "Was Apple's name"
            guard let to else { return ("Renamed \(appleName) back to Apple's name", [was]) }
            return ("Renamed \(appleName): \(quoted(to))", [was])
        case let .icon(chosen, name):
            let shown = AppNames.shown(name, apple: appleName)
            return (chosen ? "Changed the icon of \(shown)" : "Put back Apple's icon for \(shown)", [])
        case let .hidden(hidden, name):
            let shown = AppNames.shown(name, apple: appleName)
            return (hidden ? "Hid \(shown) from lists" : "Showed \(shown) in lists again", [])
        }
    }
}
