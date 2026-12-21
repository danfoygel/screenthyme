import Foundation

/// A named policy for the whole family, not one kid's (that's `Policy`): a setting for each category, Apple's and the
/// family's own, like Games prohibited and Social allowed (PLAN.md, "Family policies"). Every kid can be given one;
/// none is applied to a kid yet. Edited on parents' phones and synced as one record each, `FamilyPolicy.<id>`.
public struct FamilyPolicy: Codable, Sendable, Hashable, Identifiable {
    public enum Setting: String, Codable, Sendable, CaseIterable {
        case allowed
        case prohibited

        public var label: String {
            switch self {
            case .allowed: "Allowed"
            case .prohibited: "Prohibited"
            }
        }
    }

    /// The setting of a category the policy doesn't name: one added after the policy was saved, say.
    public static let defaultSetting = Setting.allowed

    public var id: UUID
    public var name: String
    /// Category key (Apple's name, or a family category's key: `ItemGroup.category`, which renaming keeps) → its
    /// setting. A category not here has `defaultSetting`.
    public var settings: [String: Setting]
    public var updatedAt: Date
    /// When a parent deleted it. Kept as a record rather than deleted from iCloud, so a deletion made offline goes out
    /// later like any save, and an edit and a deletion on two phones end as the later of the two.
    public var deletedAt: Date?

    public init(id: UUID = UUID(), name: String, settings: [String: Setting] = [:], updatedAt: Date = Date(),
                deletedAt: Date? = nil) {
        self.id = id
        self.name = name
        self.settings = settings
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }

    private enum CodingKeys: String, CodingKey { case id, name, settings, updatedAt, deletedAt }

    /// A setting a later build added is left out, so the rest of the policy still loads.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        let raw = try container.decodeIfPresent([String: String].self, forKey: .settings) ?? [:]
        settings = raw.compactMapValues(Setting.init(rawValue:))
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        deletedAt = try container.decodeIfPresent(Date.self, forKey: .deletedAt)
    }

    public var isDeleted: Bool { deletedAt != nil }

    public func setting(for category: String) -> Setting {
        settings[category] ?? Self.defaultSetting
    }

    /// With `category` set to `setting`, saved at `now`.
    public func setting(_ category: String, to setting: Setting, at now: Date = Date()) -> FamilyPolicy {
        var copy = self
        copy.settings[category] = setting
        copy.updatedAt = now
        return copy
    }

    /// Renamed to `name` (trimmed), saved at `now`; nil for a blank name.
    public func renamed(_ name: String, at now: Date = Date()) -> FamilyPolicy? {
        guard let name = Self.cleaned(name) else { return nil }
        var copy = self
        copy.name = name
        copy.updatedAt = now
        return copy
    }

    /// Deleted at `now`.
    public func deleted(at now: Date = Date()) -> FamilyPolicy {
        var copy = self
        copy.deletedAt = now
        copy.updatedAt = now
        return copy
    }

    /// The prohibited ones of `categories` (keys), in their order.
    public func prohibited(of categories: [String]) -> [String] {
        categories.filter { setting(for: $0) == .prohibited }
    }

    /// `name` trimmed, with runs of spaces made one; nil when nothing is left.
    public static func cleaned(_ name: String) -> String? {
        let words = name.split(whereSeparator: \.isWhitespace)
        return words.isEmpty ? nil : words.joined(separator: " ")
    }

    /// This policy, the one in iCloud, with another phone's save made on top of it: that phone started from `base` (nil
    /// for a policy it added) and saved `ours`. The name and each category `ours` changed from `base` take its value;
    /// everything else keeps this one's, so two parents editing one policy close together keep both edits, and the
    /// later save wins where both changed the same thing. A deletion on either phone stands.
    public func merging(_ ours: FamilyPolicy, base: FamilyPolicy?) -> FamilyPolicy {
        var policy = self
        if ours.name != base?.name { policy.name = ours.name }
        // Settings are only ever set, never cleared, so what `ours` changed is what it holds unlike `base`.
        for (key, setting) in ours.settings where setting != base?.settings[key] { policy.settings[key] = setting }
        if policy.deletedAt == nil, let deleted = ours.deletedAt { policy.deletedAt = deleted }
        policy.updatedAt = Swift.max(updatedAt, ours.updatedAt)
        return policy
    }

    /// What a phone saves for `ours` (made from `base`) when iCloud has `server`: `ours` when nothing was saved there
    /// since `base`, else the two merged (`merging`), stamped later than both so every phone's mirror takes it
    /// (`FamilyPolicies.merge` keeps the newer copy).
    public static func toSave(_ ours: FamilyPolicy, base: FamilyPolicy?, server: FamilyPolicy?,
                              now: Date = Date()) -> FamilyPolicy {
        guard let server, server != base else { return ours }
        var policy = server.merging(ours, base: base)
        policy.updatedAt = ours.updatedAt
        // Nothing of another phone's to keep: ours as it is.
        guard policy != ours else { return ours }
        policy.updatedAt = Swift.max(now, ours.updatedAt, server.updatedAt).addingTimeInterval(1)
        return policy
    }

    /// The newer of two copies of one policy (an edit and a deletion included): the later save, else the deletion.
    public static func newer(_ a: FamilyPolicy?, _ b: FamilyPolicy) -> FamilyPolicy {
        guard let a else { return b }
        if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt ? a : b }
        return b.isDeleted ? b : a
    }
}

/// The family's policies, as a parent's phone has them.
public struct FamilyPolicies: Sendable, Hashable {
    /// Every policy, deleted ones too, by id.
    public private(set) var all: [UUID: FamilyPolicy]

    public init(_ policies: [UUID: FamilyPolicy] = [:]) {
        all = policies
    }

    /// The policies not deleted, by name.
    public var listed: [FamilyPolicy] {
        all.values.filter { !$0.isDeleted }.sorted {
            let order = $0.name.localizedCaseInsensitiveCompare($1.name)
            return order == .orderedSame ? $0.id.uuidString < $1.id.uuidString : order == .orderedAscending
        }
    }

    /// Keeps the newer copy of each (`FamilyPolicy.newer`).
    public mutating func merge(_ policies: [FamilyPolicy]) {
        for policy in policies { all[policy.id] = FamilyPolicy.newer(all[policy.id], policy) }
    }

    /// Whether another listed policy than `except` is named `name` (case and spacing ignored); a blank name counts as
    /// taken.
    public func isTaken(_ name: String, except: UUID? = nil) -> Bool {
        guard let name = FamilyPolicy.cleaned(name)?.lowercased() else { return true }
        return listed.contains { $0.id != except && $0.name.lowercased() == name }
    }

    /// A name for a new policy that no listed one has: "New policy", then "New policy 2" and on.
    public func newName(base: String = "New policy") -> String {
        var number = 1
        while true {
            let name = number == 1 ? base : "\(base) \(number)"
            if !isTaken(name) { return name }
            number += 1
        }
    }

    /// The categories a policy sets, as keys: Apple's and the family's own, by the name each shows with.
    public static func categories(family: FamilyCategories) -> [String] {
        CustomCategories.appleCategories.union(family.own).sorted {
            let order = family.name(of: $0).localizedCaseInsensitiveCompare(family.name(of: $1))
            return order == .orderedSame ? $0 < $1 : order == .orderedAscending
        }
    }
}
