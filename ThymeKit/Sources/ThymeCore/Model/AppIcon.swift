import Foundation

/// An icon parents chose for an app or website, shown instead of Apple's on every phone and for every kid. One record
/// per app or website, under an id made from its kind and identifier, so choosing again replaces it. A `TrackedItem`
/// can't carry it: the kid's phone owns those and rewrites them. "Use Apple's icon" saves the record without an image
/// rather than deleting it, so the change reaches every phone like any other save.
public struct AppIcon: Codable, Sendable, Hashable, Identifiable {
    /// Images are scaled to this many pixels square: a few KB as JPEG.
    public static let side = 128

    public var id: UUID
    public var kind: ItemKind
    /// Bundle ID or domain, as in Apple's data (never a scanned item's).
    public var identifier: String
    /// A square image (JPEG), `side` pixels; nil goes back to Apple's icon.
    public var image: Data?
    public var updatedAt: Date

    public init(kind: ItemKind, identifier: String, image: Data?, updatedAt: Date = Date()) {
        self.id = Self.id(kind: kind, identifier: identifier)
        self.kind = kind
        self.identifier = identifier
        self.image = image
        self.updatedAt = updatedAt
    }

    public static func id(kind: ItemKind, identifier: String) -> UUID {
        Replay.stableUUID("icon", kind.rawValue, identifier)
    }

    /// `AppIcons.key(kind:identifier:)` of this icon.
    public var key: String { AppIcons.key(kind: kind, identifier: identifier) }
}

/// Finding a parent's icon for an item.
public enum AppIcons {
    public static func key(kind: ItemKind, identifier: String) -> String {
        "\(kind.rawValue):\(identifier)"
    }

    /// The app or website whose icon an item shows: a scanned item goes by its match, from Apple's data. Nil for a
    /// scanned item not matched yet, and for categories.
    public static func target(for item: TrackedItem, items: [UUID: TrackedItem]) -> (kind: ItemKind, identifier: String)? {
        var item = item
        if item.isScanned {
            guard let match = item.match.flatMap({ items[$0] }), !match.isScanned else { return nil }
            item = match
        }
        guard item.kind != .category else { return nil }
        return (item.kind, item.identifier)
    }

    /// The key an item's icon is kept under (see `target(for:items:)`).
    public static func key(for item: TrackedItem, items: [UUID: TrackedItem]) -> String? {
        target(for: item, items: items).map { key(kind: $0.kind, identifier: $0.identifier) }
    }

    /// Key → image, the newest record for each; those going back to Apple's icon are left out.
    public static func images(_ icons: some Sequence<AppIcon>) -> [String: Data] {
        var newest: [String: AppIcon] = [:]
        for icon in icons where icon.updatedAt >= (newest[icon.key]?.updatedAt ?? .distantPast) {
            newest[icon.key] = icon
        }
        return newest.compactMapValues(\.image)
    }

    /// The centered square to crop a `width` × `height` image to, in its pixels.
    public static func squareCrop(width: Double, height: Double) -> (x: Double, y: Double, side: Double) {
        let side = min(width, height)
        return ((width - side) / 2, (height - side) / 2, side)
    }
}
