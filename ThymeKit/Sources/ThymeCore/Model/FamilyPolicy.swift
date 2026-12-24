import Foundation

/// A named policy for the whole family, not one kid's (that's `Policy`): a setting for each category, Apple's and the
/// family's own, like Games prohibited and Social allowed (PLAN.md, "Family policies"), and how much of the time the
/// phone may be used (`utilization`). Every kid can be given one, for each of their modes and Default; the kid's phone
/// enforces the one in effect: breaks for its utilization, shields for its prohibited categories. Edited on parents'
/// phones and synced as one record each, `FamilyPolicy.<id>`.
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
    /// How much of the time the phone may be used, enforced with breaks on the kid's phone (`BreakTracker`).
    public var utilization: Utilization
    /// A favorite shows as a quick button on each kid's page on parents' phones, to apply for a while in place of the
    /// kid's schedule (`PolicyOverride`, PLAN.md "Overrides").
    public var isFavorite: Bool
    /// The color a parent gave it as a favorite: its button's, and its star's wherever it shows. Nil for none: each
    /// place's own. Kept when it stops being a favorite.
    public var color: PolicyColor?
    public var updatedAt: Date
    /// When a parent deleted it. Kept as a record rather than deleted from iCloud, so a deletion made offline goes out
    /// later like any save, and an edit and a deletion on two phones end as the later of the two.
    public var deletedAt: Date?

    public init(id: UUID = UUID(), name: String, settings: [String: Setting] = [:],
                utilization: Utilization = .unlimited, isFavorite: Bool = false, color: PolicyColor? = nil,
                updatedAt: Date = Date(), deletedAt: Date? = nil) {
        self.id = id
        self.name = name
        self.settings = settings
        self.utilization = utilization
        self.isFavorite = isFavorite
        self.color = color
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, settings, utilization, isFavorite, color, updatedAt, deletedAt
    }

    /// A setting or color a later build added is left out, so the rest of the policy still loads.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        let raw = try container.decodeIfPresent([String: String].self, forKey: .settings) ?? [:]
        settings = raw.compactMapValues(Setting.init(rawValue:))
        utilization = (try? container.decodeIfPresent(Utilization.self, forKey: .utilization)) ?? .unlimited
        isFavorite = try container.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        color = (try? container.decodeIfPresent(String.self, forKey: .color)).flatMap(PolicyColor.init(rawValue:))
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

    /// With `utilization`, saved at `now`.
    public func setting(utilization: Utilization, at now: Date = Date()) -> FamilyPolicy {
        var copy = self
        copy.utilization = utilization
        copy.updatedAt = now
        return copy
    }

    /// A favorite or not, saved at `now`.
    public func setting(favorite: Bool, at now: Date = Date()) -> FamilyPolicy {
        var copy = self
        copy.isFavorite = favorite
        copy.updatedAt = now
        return copy
    }

    /// With `color` (nil for none), saved at `now`.
    public func setting(color: PolicyColor?, at now: Date = Date()) -> FamilyPolicy {
        var copy = self
        copy.color = color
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
    /// later save wins where both changed the same thing. So do the utilization, being a favorite and the color. A
    /// deletion on either phone stands.
    public func merging(_ ours: FamilyPolicy, base: FamilyPolicy?) -> FamilyPolicy {
        var policy = self
        if ours.name != base?.name { policy.name = ours.name }
        if ours.utilization != base?.utilization ?? .unlimited { policy.utilization = ours.utilization }
        if ours.isFavorite != base?.isFavorite ?? false { policy.isFavorite = ours.isFavorite }
        if ours.color != base?.color { policy.color = ours.color }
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

/// The colors a favorite policy can have (`FamilyPolicy.color`): a fixed few, for a button filled with one under white text
/// and for text on a light or dark background (so no yellow). Synced by name, so never rename one; the app gives each
/// its look.
public enum PolicyColor: String, Codable, Sendable, CaseIterable {
    case red
    case orange
    case green
    case teal
    case blue
    case indigo
    case purple
    case pink
    case brown

    public var label: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
}

/// The family's policies, as a parent's phone has them.
public struct FamilyPolicies: Sendable, Hashable {
    /// Every policy, deleted ones too, by id.
    public private(set) var all: [UUID: FamilyPolicy]

    public init(_ policies: [UUID: FamilyPolicy] = [:]) {
        all = policies
    }

    /// The listed policies that are favorites, by name.
    public var favorites: [FamilyPolicy] { listed.filter(\.isFavorite) }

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

/// How much of the time a kid's phone may be used (PLAN.md "Utilization"): at most `percent` of any `windowMinutes` of
/// the clock, a rolling window. At 75% of an hour, 45 minutes of use in a row means a 15-minute break; 30 minutes, a
/// 10-minute rest and 15 more mean a 5-minute break, as the hour before then holds 15 minutes of rest. 100% is no limit.
/// Use is counted as all-apps limits count it: Always Allowed, ScreenThyme and Phone don't count.
public struct Utilization: Codable, Sendable, Hashable {
    public var percent: Int
    public var windowMinutes: Int

    public init(percent: Int = 100, windowMinutes: Int = 60) {
        self.percent = percent
        self.windowMinutes = windowMinutes
    }

    public static let unlimited = Utilization()
    /// The choices parents have.
    public static let percents = Array(stride(from: 5, through: 100, by: 5))
    public static let windows = [15, 30, 60, 90, 120, 180, 240]

    /// Less than all of the time: there are breaks.
    public var isLimited: Bool { percent < 100 && windowMinutes > 0 }

    /// The most use any window may hold.
    public var budgetSeconds: Double { Double(windowMinutes * 60 * max(0, percent)) / 100 }

    /// "75% of each hour", "50% of every 2 hours", or "No limit".
    public var summary: String {
        guard isLimited else { return "No limit" }
        return "\(percent)% of " + (windowMinutes == 60 ? "each hour" : "every \(Self.windowName(windowMinutes))")
    }

    /// "45 min of use, then a 15 min break": what using the phone without a rest comes to.
    public var example: String {
        "\(Self.duration(budgetSeconds)) of use, then a \(Self.duration(Double(windowMinutes) * 60 - budgetSeconds)) break"
    }

    /// A window's length: "15 min", "1 hour", "90 min", "2 hours".
    public static func windowName(_ minutes: Int) -> String {
        guard minutes % 60 == 0 else { return "\(minutes) min" }
        return minutes == 60 ? "1 hour" : "\(minutes / 60) hours"
    }

    /// "45 min", "1 h 30 min", "2 min 15 s", "45 s".
    public static func duration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let (hours, minutes, rest) = (total / 3600, total % 3600 / 60, total % 60)
        if hours > 0 { return minutes == 0 ? "\(hours) h" : "\(hours) h \(minutes) min" }
        if minutes == 0 { return "\(rest) s" }
        return rest == 0 ? "\(minutes) min" : "\(minutes) min \(rest) s"
    }
}

extension ModeNow {
    /// The family policy that applies now (`policy`); nil for none, or a deleted or unknown one.
    public func familyPolicy(policies: [UUID: FamilyPolicy]) -> FamilyPolicy? {
        guard let id = policy, let family = policies[id], !family.isDeleted else { return nil }
        return family
    }

    /// The utilization of the family policy that applies now when it limits use; nil for none, a deleted or unknown
    /// one, or 100%.
    public func utilization(policies: [UUID: FamilyPolicy]) -> Utilization? {
        guard let family = familyPolicy(policies: policies), family.utilization.isLimited else { return nil }
        return family.utilization
    }

    /// The categories (keys: Apple's name, or a family category's) the family policy that applies now prohibits; none
    /// for no policy, or a deleted or unknown one.
    public func prohibited(policies: [UUID: FamilyPolicy]) -> Set<String> {
        familyPolicy(policies: policies)?.prohibited ?? []
    }
}

extension FamilyPolicy {
    /// The categories (keys) it prohibits.
    public var prohibited: Set<String> { Set(settings.filter { $0.value == .prohibited }.keys) }

    /// Whether the kid's phone has anything of it to enforce: a utilization or a prohibited category.
    public var enforcesAnything: Bool { utilization.isLimited || settings.values.contains(.prohibited) }
}
