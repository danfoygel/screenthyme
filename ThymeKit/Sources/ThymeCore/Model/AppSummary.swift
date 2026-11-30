import Foundation

/// A sentence or two on what an app or website is, written once by Apple Intelligence on one parent's phone and shown
/// on every phone, for every kid, under About on its details screen. One record per app or website, under an id made
/// from its kind and identifier like `AppIcon`'s, so the family keeps one. A record without text means there was
/// nothing to go on (no App Store listing, a page without words) or Apple Intelligence wouldn't write one: no phone
/// tries that app or website again.
public struct AppSummary: Codable, Sendable, Hashable, Identifiable {
    public enum Origin: String, Codable, Sendable {
        /// The App Store's description of the app.
        case appStore
        /// The website's home page.
        case website
    }

    public var id: UUID
    public var kind: ItemKind
    /// Bundle ID or domain, as in Apple's data (never a scanned item's).
    public var identifier: String
    /// The summary; nil when none could be written.
    public var text: String?
    public var origin: Origin
    public var madeAt: Date

    public init(kind: ItemKind, identifier: String, text: String?, origin: Origin, madeAt: Date = Date()) {
        self.id = Self.id(kind: kind, identifier: identifier)
        self.kind = kind
        self.identifier = identifier
        self.text = text
        self.origin = origin
        self.madeAt = madeAt
    }

    public static func id(kind: ItemKind, identifier: String) -> UUID {
        Replay.stableUUID("summary", kind.rawValue, identifier)
    }

    /// The summary record for an item: a scanned item goes by its match's. Nil for categories and unmatched scans.
    public static func id(for item: TrackedItem, items: [UUID: TrackedItem]) -> UUID? {
        AppIcons.target(for: item, items: items).map { id(kind: $0.kind, identifier: $0.identifier) }
    }
}
