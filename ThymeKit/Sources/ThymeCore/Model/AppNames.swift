import Foundation

/// Names parents gave apps, websites and categories ("Gmail" for "Gmail - Email by Google"), one record for the whole
/// family under a fixed name, so a name covers that app on every kid's phone. Parents save it; kids' phones fetch it
/// by name (`KidSync`) for their own screens and the block page. A `TrackedItem` can't carry it: the kid's phone owns
/// those and rewrites them.
public struct AppNames: Codable, Sendable, Hashable, Identifiable {
    public static let fixedID = Replay.stableUUID("app-names")

    public var id: UUID
    /// `key(kind:identifier:)` → name.
    public var names: [String: String]
    /// Apps and websites parents hid from lists (`key(kind:identifier:)`): ad, tracker and sign-in addresses, say.
    /// Their time still counts toward totals, categories and limits; only lists leave them out.
    public var hidden: Set<String>
    public var updatedAt: Date

    public init(names: [String: String] = [:], hidden: Set<String> = [], updatedAt: Date = Date()) {
        self.id = Self.fixedID
        self.names = names
        self.hidden = hidden
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey { case id, names, hidden, updatedAt }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        names = try container.decode([String: String].self, forKey: .names)
        hidden = try container.decodeIfPresent(Set<String>.self, forKey: .hidden) ?? []
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
    }

    /// Whether parents hid the item (a scanned one's match) from lists.
    public func isHidden(_ item: TrackedItem, in items: [UUID: TrackedItem]) -> Bool {
        guard !hidden.isEmpty else { return false }
        let named = Self.named(item, in: items)
        return hidden.contains(Self.key(kind: named.kind, identifier: named.identifier))
    }

    /// With the item (a scanned one's match) hidden from lists, or shown again.
    public func hiding(_ hide: Bool, _ item: TrackedItem, in items: [UUID: TrackedItem], at now: Date = Date()) -> AppNames {
        let named = Self.named(item, in: items)
        return hiding(hide, key: Self.key(kind: named.kind, identifier: named.identifier), at: now)
    }

    public func hiding(_ hide: Bool, key: String, at now: Date = Date()) -> AppNames {
        var copy = self
        if hide { copy.hidden.insert(key) } else { copy.hidden.remove(key) }
        copy.updatedAt = now
        return copy
    }

    /// `items` without the hidden ones, for lists.
    public func listed(_ items: [TrackedItem], in all: [UUID: TrackedItem]) -> [TrackedItem] {
        guard !hidden.isEmpty else { return items }
        return items.filter { !isHidden($0, in: all) }
    }

    public static func key(kind: ItemKind, identifier: String) -> String {
        "\(kind.rawValue):\(identifier)"
    }

    /// A parent's name with Apple's after it, "Calculator (Gmail)", so a name can't hide what an app is; Apple's alone
    /// when there's no other name.
    public static func shown(_ name: String?, apple: String) -> String {
        guard let name = cleaned(name), name != apple.trimmingCharacters(in: .whitespacesAndNewlines) else { return apple }
        return "\(name) (\(apple))"
    }

    /// The item a name is kept under: a scanned item goes by its match, from Apple's data.
    public static func named(_ item: TrackedItem, in items: [UUID: TrackedItem]) -> TrackedItem {
        if item.isScanned, let match = item.match.flatMap({ items[$0] }) { return match }
        return item
    }

    /// The parent's name for the item (a scanned one's match), if one is set.
    public func name(for item: TrackedItem, in items: [UUID: TrackedItem]) -> String? {
        let named = Self.named(item, in: items)
        return Self.cleaned(names[Self.key(kind: named.kind, identifier: named.identifier)])
    }

    /// With the item's name set to `name`; nil, empty or blank goes back to Apple's.
    public func setting(_ name: String?, for item: TrackedItem, in items: [UUID: TrackedItem],
                        at now: Date = Date()) -> AppNames {
        let named = Self.named(item, in: items)
        var copy = self
        copy.names[Self.key(kind: named.kind, identifier: named.identifier)] = Self.cleaned(name)
        copy.updatedAt = now
        return copy
    }

    /// The items with each parent's name as their nickname, for showing (never for saving: the kid's phone owns them).
    public func applied(to items: [UUID: TrackedItem]) -> [UUID: TrackedItem] {
        guard !names.isEmpty else { return items }
        var named = items
        for (id, item) in items {
            if let name = name(for: item, in: items) { named[id]?.nickname = name }
        }
        return named
    }

    public func applied(to items: [TrackedItem]) -> [TrackedItem] {
        guard !names.isEmpty else { return items }
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return items.map { item in
            var item = item
            if let name = name(for: item, in: byID) { item.nickname = name }
            return item
        }
    }

    /// The Name field's starting text: the parent's name, or Apple's to edit from when there's none.
    public static func fieldText(saved: String?, apple: String) -> String {
        cleaned(saved) ?? apple
    }

    /// The name to save from the Name field's text: nil (Apple's name) when it's empty or Apple's own, so the field's
    /// starting text never saves as a copy of Apple's name.
    public static func nameToSave(_ text: String, apple: String) -> String? {
        guard let name = cleaned(text), name != apple.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        return name
    }

    private static func cleaned(_ name: String?) -> String? {
        guard let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}
