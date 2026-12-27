import Foundation

/// What ScreenThyme enforces on one kid's phone (PLAN.md §15): Downtime, App Limits, Always Allowed (some of it
/// Uncounted), blocked items and Content & Privacy restrictions, and the kid's schedule of modes (`schedule`, PLAN.md
/// "Schedule and modes"). Edited on parent phones and synced as one record, `Policy.<kid id>`.
/// Items are `TrackedItem` ids (apps, websites and categories found in Apple's activity data) or `ItemGroup` ids, which
/// stand for their items (`resolved`).
/// A new field, here or in what it holds, goes into `replaying` too, or a merged save drops it and a temporary change
/// to it never changes back (`PolicyMergeTests` checks every field).
public struct Policy: Codable, Sendable, Hashable {
    public var kidID: UUID
    public var updatedAt: Date
    /// Off: nothing is blocked or restricted (the policy is kept).
    public var enabled: Bool
    public var downtime: [DowntimeWindow]
    /// Leaving Always Allowed leaves Uncounted too.
    public var alwaysAllowed: Set<UUID> {
        didSet { uncounted.formIntersection(alwaysAllowed) }
    }
    /// Always Allowed entries (items or groups) whose use is left out of the day's total and the phone-wide time alert,
    /// though it still shows as theirs. Always a subset of `alwaysAllowed`.
    public var uncounted: Set<UUID>
    public var limits: [AppLimit]
    public var blocked: Set<UUID>
    public var restrictions: Restrictions
    /// The parents' own categories, used in Downtime, limits, Always Allowed, Uncounted and Blocked (PLAN.md §15.8).
    public var groups: [ItemGroup]
    /// Saves made for some days only, each changing back at its end (`current(at:)`, PLAN.md §15.10).
    public var temporary: [TemporaryChange]
    /// Retired mandatory breaks (PLAN.md §15.13), replaced by family policies' utilization: no longer enforced or
    /// edited, kept so old saves and their change history still read.
    public var breaks: BreakRule?
    /// Percentages of a limit's day at which the kid's phone posts a notification (`LimitWarning`), for every limit.
    public var limitWarningPercents: [Int]
    /// Apps' own websites, which follow the app's rules (`InAppSites`).
    public var inAppSites: [InAppSite]
    /// The kid's modes and when (and where) each is in effect, each with a family policy whose utilization and
    /// prohibited categories the kid's phone enforces while it is.
    public var schedule: Schedule
    /// Whether the kid may approve their own requests for more time, and how long they wait first (PLAN.md §15.11).
    public var selfApproval: SelfApprovalRule

    public init(kidID: UUID, updatedAt: Date = Date(), enabled: Bool = true, downtime: [DowntimeWindow] = [],
                alwaysAllowed: Set<UUID> = [], uncounted: Set<UUID> = [], limits: [AppLimit] = [], blocked: Set<UUID> = [],
                restrictions: Restrictions = Restrictions(), groups: [ItemGroup] = [], temporary: [TemporaryChange] = [],
                breaks: BreakRule? = nil, limitWarningPercents: [Int] = [], inAppSites: [InAppSite] = [],
                schedule: Schedule = Schedule(), selfApproval: SelfApprovalRule = SelfApprovalRule()) {
        self.kidID = kidID
        self.updatedAt = updatedAt
        self.enabled = enabled
        self.downtime = downtime
        self.alwaysAllowed = alwaysAllowed
        self.uncounted = uncounted.intersection(alwaysAllowed)
        self.limits = limits
        self.blocked = blocked
        self.restrictions = restrictions
        self.groups = groups
        self.temporary = temporary
        self.breaks = breaks
        self.limitWarningPercents = limitWarningPercents
        self.inAppSites = inAppSites
        self.schedule = schedule
        self.selfApproval = selfApproval
    }

    /// Policies saved before a field existed still load.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kidID = try container.decode(UUID.self, forKey: .kidID)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        enabled = try container.decode(Bool.self, forKey: .enabled)
        downtime = try container.decode([DowntimeWindow].self, forKey: .downtime)
        alwaysAllowed = try container.decode(Set<UUID>.self, forKey: .alwaysAllowed)
        uncounted = try (container.decodeIfPresent(Set<UUID>.self, forKey: .uncounted) ?? []).intersection(alwaysAllowed)
        limits = try container.decode([AppLimit].self, forKey: .limits)
        blocked = try container.decode(Set<UUID>.self, forKey: .blocked)
        restrictions = try container.decode(Restrictions.self, forKey: .restrictions)
        groups = try container.decodeIfPresent([ItemGroup].self, forKey: .groups) ?? []
        temporary = try container.decodeIfPresent([TemporaryChange].self, forKey: .temporary) ?? []
        breaks = try container.decodeIfPresent(BreakRule.self, forKey: .breaks)
        limitWarningPercents = try container.decodeIfPresent([Int].self, forKey: .limitWarningPercents) ?? []
        inAppSites = try container.decodeIfPresent([InAppSite].self, forKey: .inAppSites) ?? []
        schedule = try container.decodeIfPresent(Schedule.self, forKey: .schedule) ?? Schedule()
        selfApproval = try container.decodeIfPresent(SelfApprovalRule.self, forKey: .selfApproval) ?? SelfApprovalRule()
        // Saved with rulesets (Weekday, Weekend, Travel), which schedules replaced: the rules of the one in effect on
        // most days (Weekday, which kept the rules' own ids, wherever a parent moved it; the first on a tie) are the
        // policy's, every day. A ruleset chosen for some days (`ruleSetChoice`) ends. Blocked is what any of them
        // blocked, as when Blocked became the kid's in every ruleset, so nothing blocked before is let through.
        let legacy = try decoder.container(keyedBy: LegacyKeys.self)
        let sets = try legacy.decodeIfPresent([LegacyRuleSet].self, forKey: .ruleSets) ?? []
        let most = sets.map { $0.weekdays?.count ?? 0 }.max() ?? 0
        if let first = sets.first(where: { ($0.weekdays?.count ?? 0) == most }) {
            downtime = first.downtime ?? []
            limits = first.limits ?? []
            blocked = sets.reduce(blocked) { $0.union($1.blocked ?? []) }
            // Warnings and breaks saved before each ruleset had its own were the policy's.
            if let percents = first.limitWarningPercents { limitWarningPercents = percents }
            if let rule = first.breaks { breaks = rule }
        }
    }

    private enum LegacyKeys: String, CodingKey { case ruleSets }

    /// A ruleset's rules, as policies saved before schedules held them.
    private struct LegacyRuleSet: Decodable {
        var weekdays: Set<Int>?
        var downtime: [DowntimeWindow]?
        var limits: [AppLimit]?
        var blocked: Set<UUID>?
        var limitWarningPercents: [Int]?
        var breaks: BreakRule?
    }

    /// `ids` with each group's id replaced by its items (a category's moved-in apps too).
    public func expandingGroups(_ ids: Set<UUID>) -> Set<UUID> {
        guard !groups.isEmpty else { return ids }
        var result = ids
        for group in groups where result.remove(group.id) != nil { result.formUnion(group.members) }
        return result
    }

    /// The policy as enforced: Always Allowed, Uncounted, Blocked and limits name items, never groups. Downtime windows keep
    /// theirs: a window of an emptied group must still block nothing rather than the whole phone, so the planner
    /// expands them (`downtimeItems`). Resolving twice changes nothing.
    public var resolved: Policy {
        var policy = self
        // Uncounted first: setting Always Allowed keeps only Uncounted entries it holds.
        policy.uncounted = expandingGroups(uncounted)
        policy.alwaysAllowed = expandingGroups(alwaysAllowed)
        policy.blocked = expandingGroups(blocked)
        for index in policy.limits.indices { policy.limits[index].items = expandingGroups(limits[index].items) }
        return policy
    }

    /// `resolved`, following new tokens first (`followingNewTokens`). An Apple category named anywhere (a group of the
    /// parents' own, say) stands for its custom category: the apps moved into it come along, with the scanned items
    /// that hold their tokens (`CustomCategories`). So does a custom category named itself, a category of the parents'
    /// own included, which has no Apple category item to go by.
    public func resolved(items: [UUID: TrackedItem]) -> Policy {
        let base = followingNewTokens(items: items)
        var policy = base.resolved
        let custom = CustomCategories(policy: base, items: items)
        guard !custom.moved.isEmpty else { return policy }
        let keyOf = Dictionary(base.groups.compactMap { group in group.category.map { (group.id, $0) } },
                               uniquingKeysWith: { a, _ in a })
        // `named`: the list as the parents set it, before its groups were expanded.
        func withMovedIn(_ ids: Set<UUID>, named: Set<UUID>) -> Set<UUID> {
            let categories = EnforcementPlanner.categoryNames(base.expandingGroups(ids), items: items)
                .union(named.compactMap { keyOf[$0] })
            return ids.union(custom.movedIn(to: categories))
        }
        let uncounted = withMovedIn(policy.uncounted, named: base.uncounted)
        policy.alwaysAllowed = withMovedIn(policy.alwaysAllowed, named: base.alwaysAllowed)
        policy.uncounted = uncounted
        policy.blocked = withMovedIn(policy.blocked, named: base.blocked)
        // By id: `resolved` keeps them in order, but nothing here should depend on that.
        let namedLimits = Dictionary(base.limits.map { ($0.id, $0.items) }, uniquingKeysWith: { a, _ in a })
        let namedWindows = Dictionary(base.downtime.map { ($0.id, $0.items) }, uniquingKeysWith: { a, _ in a })
        for index in policy.limits.indices {
            let limit = policy.limits[index]
            policy.limits[index].items = withMovedIn(limit.items, named: namedLimits[limit.id] ?? [])
        }
        for index in policy.downtime.indices where !policy.downtime[index].isWholePhone {
            let window = policy.downtime[index]
            policy.downtime[index].items = withMovedIn(window.items, named: namedWindows[window.id] ?? window.items)
        }
        return policy
    }

    /// What a family policy prohibiting the categories `keys` (Apple's names, or the family's own categories' keys)
    /// shields on this kid's phone: each one's custom category (Apple's category items and the apps moved in, with the
    /// scanned items holding their tokens), and for a category the kid's policy has no custom category for yet, Apple's
    /// category items and the scanned categories matched to them. A key the kid's phone has never seen gives nothing.
    public func prohibitedItems(_ keys: Set<String>, items: [UUID: TrackedItem]) -> Set<UUID> {
        guard !keys.isEmpty else { return [] }
        let base = followingNewTokens(items: items)
        let groups = base.groups.filter { $0.category.map(keys.contains) == true }
        let covered = Set(groups.compactMap(\.category))
        var ids = base.expandingGroups(Set(groups.map(\.id)))
        for item in items.values where item.kind == .category {
            let key = item.match.flatMap { items[$0] }?.identifier ?? item.identifier
            if keys.contains(key), !covered.contains(key) { ids.insert(item.id) }
        }
        return ids.union(CustomCategories(policy: base, items: items).movedIn(to: keys))
    }

    /// The policy with each scanned item that lost its token replaced by the scanned items with a token matched to the
    /// same app, website or category: a later app scan gave it a new token, and Downtime, limits, Always Allowed,
    /// Uncounted, Blocked and groups follow it there. One with no such item stays, for an app no longer on the kid's phone
    /// (`staleItems`). Following twice changes nothing.
    public func followingNewTokens(items: [UUID: TrackedItem]) -> Policy {
        let stale = Self.staleItems(allItemIDs, items: items).compactMap { items[$0] }.filter { $0.match != nil }
        guard !stale.isEmpty else { return self }
        var live: [UUID: [UUID]] = [:]
        for item in items.values { if let match = item.liveMatch { live[match, default: []].append(item.id) } }
        var replacements: [UUID: [UUID]] = [:]
        for item in stale {
            guard let ids = live[item.match!]?.filter({ items[$0]?.kind == item.kind }), !ids.isEmpty else { continue }
            replacements[item.id] = ids
        }
        guard !replacements.isEmpty else { return self }
        return replacingItems(replacements)
    }

    /// Temporary changes follow too, so what they added or removed still changes back.
    private func replacingItems(_ replacements: [UUID: [UUID]]) -> Policy {
        func follow(_ ids: Set<UUID>) -> Set<UUID> {
            Set(ids.flatMap { replacements[$0] ?? [$0] })
        }
        var policy = self
        policy.uncounted = follow(uncounted)
        policy.alwaysAllowed = follow(alwaysAllowed)
        policy.blocked = follow(blocked)
        for index in policy.limits.indices { policy.limits[index].items = follow(limits[index].items) }
        for index in policy.downtime.indices { policy.downtime[index].items = follow(downtime[index].items) }
        for index in policy.groups.indices { policy.groups[index].items = follow(groups[index].items) }
        for index in policy.inAppSites.indices {
            policy.inAppSites[index].app = follow([inAppSites[index].app]).min() ?? inAppSites[index].app
            policy.inAppSites[index].sites = follow(inAppSites[index].sites)
        }
        for index in policy.temporary.indices {
            policy.temporary[index].before = temporary[index].before.replacingItems(replacements)
            policy.temporary[index].after = temporary[index].after.replacingItems(replacements)
        }
        return policy
    }

    /// Scanned items in `ids` that lost their token. In a policy that followed new tokens, they had none to follow: apps
    /// no longer on the kid's phone, or not picked in the latest app scan. They block and allow nothing.
    public static func staleItems(_ ids: Set<UUID>, items: [UUID: TrackedItem]) -> Set<UUID> {
        ids.filter { id in items[id].map { $0.isScanned && $0.tokenData == nil } ?? false }
    }

    /// Every item id the policy names, in groups, websites inside apps and temporary changes too.
    var allItemIDs: Set<UUID> {
        var ids = alwaysAllowed.union(blocked)
        for limit in limits { ids.formUnion(limit.items) }
        for window in downtime { ids.formUnion(window.items) }
        for group in groups { ids.formUnion(group.items) }
        for entry in inAppSites { ids.formUnion(entry.sites.union([entry.app])) }
        for change in temporary { ids.formUnion(change.before.allItemIDs.union(change.after.allItemIDs)) }
        return ids
    }

    /// What `window` blocks, as items; nil for the whole phone.
    public func downtimeItems(_ window: DowntimeWindow) -> Set<UUID>? {
        window.isWholePhone ? nil : expandingGroups(window.items)
    }

    /// Whether `itemID` is Always Allowed, itself or through a group (following new tokens).
    public func isAlwaysAllowed(_ itemID: UUID, items: [UUID: TrackedItem]) -> Bool {
        resolved(items: items).alwaysAllowed.contains(itemID)
    }

    /// Seconds of Apple's per-app use (`usage`) that Uncounted apps and websites hold: what all-apps totals
    /// (`EnforcementPlanner.totalSeconds`) leave out for them, beyond `mirrored` apps, whose use is Safari's on their
    /// website (`WebMirror`). Call it on a resolved policy.
    public func uncountedSeconds(items: [UUID: TrackedItem], usage: [UUID: Double], mirrored: Set<UUID> = []) -> Double {
        guard !uncounted.isEmpty else { return 0 }
        return EnforcementPlanner.totalSeconds(items: items, usage: usage, excluding: mirrored)
            - EnforcementPlanner.totalSeconds(items: items, usage: usage, excluding: mirrored.union(uncounted))
    }

    /// The policy with an approved request to always allow an app applied: the app is Always Allowed, and no longer
    /// Blocked. Any other grant leaves the policy as it is.
    public func applying(_ grant: TimeGrant) -> Policy {
        guard grant.approved, grant.reason == .alwaysAllow, let itemID = grant.itemID else { return self }
        var policy = self
        policy.alwaysAllowed.insert(itemID)
        policy.blocked.remove(itemID)
        return policy
    }

    /// Removes a group and every use of it.
    public mutating func removeGroup(_ id: UUID) {
        groups.removeAll { $0.id == id }
        alwaysAllowed.remove(id)
        uncounted.remove(id)
        blocked.remove(id)
        for index in limits.indices { limits[index].items.remove(id) }
        for index in downtime.indices { downtime[index].items.remove(id) }
    }
}

/// A parent's own category: apps, websites and Apple's categories under one name, like "Games" or "Homework
/// distractions". An app may be in several groups. Groups don't contain groups.
///
/// A custom category (`category` set, PLAN.md §15.14) is one of Apple's categories as the parents sort it: `items` are
/// Apple's category items (its own and scanned ones), `moved` the apps and websites moved into it from another. A
/// category of the parents' own (`isOwn`) has no Apple category behind it: no `items`, only apps moved into it.
public struct ItemGroup: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var name: String
    /// `TrackedItem` ids.
    public var items: Set<UUID>
    /// For a custom category: Apple's category name it starts from ("Games"); nil for a group of the parents' own.
    public var category: String?
    /// For a custom category: apps and websites (Apple's items, from its data) moved into it from another category.
    public var moved: Set<UUID>
    /// A category of the parents' own, not one of Apple's: `category` is its key, the name it was made with, which
    /// stays when it's renamed.
    public var isOwn: Bool

    public init(id: UUID = UUID(), name: String, items: Set<UUID> = [], category: String? = nil, moved: Set<UUID> = [],
                isOwn: Bool = false) {
        self.id = id
        self.name = name
        self.items = items
        self.category = category
        self.moved = moved
        self.isOwn = isOwn
    }

    /// Groups saved before a field existed still load.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        items = try container.decode(Set<UUID>.self, forKey: .items)
        category = try container.decodeIfPresent(String.self, forKey: .category)
        moved = try container.decodeIfPresent(Set<UUID>.self, forKey: .moved) ?? []
        isOwn = try container.decodeIfPresent(Bool.self, forKey: .isOwn) ?? false
    }

    public var isCategory: Bool { category != nil }

    /// What the group stands for: its items, and a custom category's moved-in apps and websites.
    public var members: Set<UUID> { items.union(moved) }
}

/// A break the kid had to take after a stretch of use (PLAN.md §15.13): after `useMinutes` of use with no rest of
/// `breakMinutes`, everything but Always Allowed was blocked for `breakMinutes`. Retired: family policies' utilization
/// (`Utilization`) gives breaks now. Kept for old saves and their change history.
public struct BreakRule: Codable, Sendable, Hashable {
    public var enabled: Bool
    public var useMinutes: Int
    public var breakMinutes: Int

    public init(enabled: Bool = true, useMinutes: Int = 45, breakMinutes: Int = 15) {
        self.enabled = enabled
        self.useMinutes = useMinutes
        self.breakMinutes = breakMinutes
    }
}

/// Whether the kid may approve their own requests for more time, and after how long (PLAN.md §15.11). The wait is
/// the parents' time to answer first: the kid's phone shows a countdown from the request, and offers self-approval
/// only once it ends. On by default, after 10 minutes, for policies saved before it existed too.
public struct SelfApprovalRule: Codable, Sendable, Hashable {
    public var enabled: Bool
    /// Minutes from the request until the kid can approve it themself.
    public var waitMinutes: Int

    /// The wait a kid starts with: time for a parent to see the request and answer.
    public static let defaultWaitMinutes = 10

    public init(enabled: Bool = true, waitMinutes: Int = SelfApprovalRule.defaultWaitMinutes) {
        self.enabled = enabled
        self.waitMinutes = waitMinutes
    }

    /// When the kid can approve `request` themself: `never` when it's off or the request can't be self-approved,
    /// `after` the wait's end while it lasts, then `now`.
    public enum Availability: Sendable, Hashable {
        case never
        case after(Date)
        case now
    }

    public func availability(for request: TimeRequest, at now: Date) -> Availability {
        guard enabled, request.canSelfApprove else { return .never }
        let opens = opens(for: request)
        return now < opens ? .after(opens) : .now
    }

    /// When the wait for `request` ends.
    public func opens(for request: TimeRequest) -> Date {
        request.at.addingTimeInterval(Double(max(0, waitMinutes)) * 60)
    }
}

/// Minutes of day; `endMinute < startMinute` wraps past midnight. `weekdays` uses Calendar numbering (1 = Sunday),
/// refers to the day the window starts, and empty means every day.
public struct DowntimeWindow: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var name: String
    public var startMinute: Int
    public var endMinute: Int
    public var weekdays: Set<Int>
    /// What the window blocks: empty is the whole phone but Always Allowed; otherwise only these apps, websites,
    /// categories and groups (PLAN.md §15.8).
    public var items: Set<UUID>

    public init(id: UUID = UUID(), name: String, startMinute: Int, endMinute: Int, weekdays: Set<Int> = [],
                items: Set<UUID> = []) {
        self.id = id
        self.name = name
        self.startMinute = startMinute
        self.endMinute = endMinute
        self.weekdays = weekdays
        self.items = items
    }

    /// Windows saved before a field existed still load.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        startMinute = try container.decode(Int.self, forKey: .startMinute)
        endMinute = try container.decode(Int.self, forKey: .endMinute)
        weekdays = try container.decode(Set<Int>.self, forKey: .weekdays)
        items = try container.decodeIfPresent(Set<UUID>.self, forKey: .items) ?? []
    }

    /// Blocks the whole phone, not only some apps.
    public var isWholePhone: Bool { items.isEmpty }
}

/// A daily budget shared by its items, like Apple's App Limits.
public struct AppLimit: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var name: String
    public var items: Set<UUID>
    /// Every app and website but Always Allowed ones, like Apple's All Apps & Categories; `items` is then ignored.
    public var allApps: Bool
    public var minutes: Int
    /// Per-weekday budgets (Calendar numbering) that replace `minutes` on those days.
    public var weekdayMinutes: [Int: Int]
    public var enabled: Bool
    /// Adapts the limit from day to day (PLAN.md "Adaptive goals"); `minutes` stay what parents set.
    public var goal: LimitGoal?

    public init(id: UUID = UUID(), name: String, items: Set<UUID>, allApps: Bool = false, minutes: Int,
                weekdayMinutes: [Int: Int] = [:], enabled: Bool = true, goal: LimitGoal? = nil) {
        self.id = id
        self.name = name
        self.items = items
        self.allApps = allApps
        self.minutes = minutes
        self.weekdayMinutes = weekdayMinutes
        self.enabled = enabled
        self.goal = goal
    }

    /// Policies saved before a field existed still load.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        items = try container.decode(Set<UUID>.self, forKey: .items)
        allApps = try container.decodeIfPresent(Bool.self, forKey: .allApps) ?? false
        minutes = try container.decode(Int.self, forKey: .minutes)
        weekdayMinutes = try container.decodeIfPresent([Int: Int].self, forKey: .weekdayMinutes) ?? [:]
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        goal = try container.decodeIfPresent(LimitGoal.self, forKey: .goal)
    }

    public func minutes(on weekday: Int) -> Int {
        weekdayMinutes[weekday] ?? minutes
    }
}

/// Content & Privacy restrictions available to third-party apps (ManagedSettings). `nil` ratings mean no limit.
/// Rating values are Apple's: apps 100 = 4+, 200 = 9+, 300 = 12+, 600 = 17+; US movies 100 = G … 500 = NC-17;
/// US TV 100 = TV-Y … 600 = TV-MA.
public struct Restrictions: Codable, Sendable, Hashable {
    public var denyAppInstallation = false
    public var denyAppRemoval = false
    public var denyInAppPurchases = false
    public var requirePasswordForPurchases = false
    public var maximumAppRating: Int?
    public var denyExplicitContent = false
    public var maximumMovieRating: Int?
    public var maximumTVShowRating: Int?
    public var denyBookstoreErotica = false
    public var denyMusicService = false
    public var webFilter: WebFilter = .unrestricted
    public var denySiri = false
    public var denyMultiplayerGaming = false
    public var denyAddingFriends = false
    public var lockAccounts = false
    public var lockPasscode = false
    public var lockAppCellularData = false
    public var lockCellularPlan = false
    public var lockESIM = false
    public var requireAutomaticDateAndTime = false
    public var denySafariAutoFill = false

    public init() {}

    public var isEmpty: Bool { self == Restrictions() }
}

public enum WebFilter: Codable, Sendable, Hashable {
    case unrestricted
    /// Apple's adult-content filter, plus domains always allowed and always blocked.
    case limitAdult(allowed: [String], blocked: [String])
    case allowedOnly([String])
}

/// Why something is blocked: what a block page says and what a request for more time asks to lift.
public enum BlockReason: Codable, Sendable, Hashable {
    case downtime(UUID)
    case limit(UUID)
    case blocked
    /// A break (`BreakTracker`, from the utilization in effect).
    case breakTime
    /// A category the family policy in effect (this id) prohibits, while it's in effect (`EnforcementPlan.prohibited`).
    case prohibited(UUID)
    /// Not a block: the kid asks for the app to be Always Allowed. Approving it changes the policy
    /// (`Policy.applying`); the grant lets nothing through by itself.
    case alwaysAllow
}

/// The kid asked for more time, in ScreenThyme (opened from a block page). `minutes == nil` asks for the rest of the day
/// (or of Downtime).
public struct TimeRequest: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var kidID: UUID
    public var itemID: UUID?
    public var reason: BlockReason
    public var minutes: Int?
    public var at: Date
    /// The kid's words to the parents.
    public var note: String?

    public init(id: UUID = UUID(), kidID: UUID, itemID: UUID?, reason: BlockReason, minutes: Int?, at: Date,
                note: String? = nil) {
        self.id = id
        self.kidID = kidID
        self.itemID = itemID
        self.reason = reason
        self.minutes = minutes
        self.at = at
        self.note = note
    }
}

/// A parent's answer, saved as `TimeGrant.<request id>` so the kid's phone can fetch it by name.
/// For a limit, the item is let through it for `minutes` of its use (with no item, `minutes` are added to the limit
/// today); for the rest of today when `minutes == nil`. For Downtime, the item (or with no item, the whole phone) is
/// exempt for `minutes` of use or of the clock, or until the window ends when `minutes == nil`; for a break,
/// likewise until the break ends. For a category the policy in effect prohibits, the item (or with no item, everything
/// it prohibits) is let through for `minutes`, never past the mode it was given in (`AppliedGrant.modeUntil`).
public struct TimeGrant: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID { requestID }
    public var requestID: UUID
    public var kidID: UUID
    public var itemID: UUID?
    public var reason: BlockReason
    public var approved: Bool
    public var minutes: Int?
    public var at: Date
    public var by: String
    /// The kid's reason, when the kid approved their own request because no parent could answer (`selfApproved`);
    /// nil for a parent's answer. `by` is then the kid's name.
    public var selfApproval: String?
    /// A parent ended the approval early (PLAN.md §15.12): from then on it lets nothing through. The record keeps
    /// everything else, so a self-approval stays marked.
    public var endedAt: Date?
    public var endedBy: String?
    /// A parent changed how long it lasts while it was running (`changing`); nil while it has its first length.
    public var changed: Change?

    /// A parent's change of a running approval's length (PLAN.md §15.12): `minutes` holds the new length, and this
    /// what it was first given, so the answer still reads as it was.
    public struct Change: Codable, Sendable, Hashable {
        public var at: Date
        public var by: String
        /// The minutes first given, before any change; nil for the rest of the day (or window).
        public var from: Int?

        public init(at: Date, by: String, from: Int?) {
            self.at = at
            self.by = by
            self.from = from
        }
    }

    public var isSelfApproved: Bool { selfApproval != nil }

    /// The minutes the answer first gave, before any parent changed them; nil for the rest of the day.
    public var givenMinutes: Int? {
        if let changed { return changed.from }
        return minutes
    }

    /// This approval, changed by `parent` at `at` to last `minutes` (nil: the rest of the day, or window) from when it
    /// was applied, as if it had been given so. Everything else stays, so a self-approval stays marked.
    public func changing(to minutes: Int?, at: Date, by parent: String) -> TimeGrant {
        var grant = self
        grant.minutes = minutes
        grant.changed = Change(at: at, by: parent, from: givenMinutes)
        return grant
    }

    /// Whether `minutes` (nil: the rest of the day, or window) would let more through than this approval's minutes.
    public func isLonger(_ minutes: Int?) -> Bool {
        guard let current = self.minutes else { return false }
        guard let minutes else { return true }
        return minutes > current
    }

    /// Of two copies of the same answer, the one to keep: an ended one, since an end is final, then the one changed
    /// last; `incoming` when they rank the same. A copy from before an end or a change (the kid's phone resending its
    /// self-approval) undoes neither.
    public static func latest(_ current: TimeGrant?, _ incoming: TimeGrant) -> TimeGrant {
        guard let current else { return incoming }
        func rank(_ grant: TimeGrant) -> (Int, Date) {
            (grant.endedAt == nil ? 0 : 1, grant.changed?.at ?? .distantPast)
        }
        return rank(incoming) < rank(current) ? current : incoming
    }

    /// This approval, ended by `parent` at `at`.
    public func ending(at: Date, by parent: String) -> TimeGrant {
        var grant = self
        grant.endedAt = at
        grant.endedBy = parent
        return grant
    }

    public func isEnded(at now: Date) -> Bool { endedAt.map { $0 <= now } ?? false }

    /// Whether the approval may still be letting something through at `now`, so a parent can end or change it:
    /// approved today, not ended, and within its minutes of the clock (`mayStillChange` covers use that runs longer), or for the rest of the
    /// day or window.
    public func mightBeRunning(at now: Date, calendar: Calendar = .current) -> Bool {
        guard approved, reason != .alwaysAllow, endedAt == nil,
              DayKey(at, calendar: calendar) == DayKey(now, calendar: calendar) else { return false }
        guard let minutes else { return true }
        return now < at.addingTimeInterval(Double(minutes) * 60)
    }

    /// Whether a parent may still end or change the approval, so the kid's phone keeps fetching its record: approved
    /// today and not ended. Unlike `mightBeRunning`, not bounded by its minutes of the clock: a change the phone hasn't
    /// fetched yet may have made it longer.
    public func mayStillChange(at now: Date, calendar: Calendar = .current) -> Bool {
        approved && reason != .alwaysAllow && endedAt == nil
            && DayKey(at, calendar: calendar) == DayKey(now, calendar: calendar)
    }

    public init(request: TimeRequest, approved: Bool, minutes: Int?, at: Date, by: String, selfApproval: String? = nil) {
        self.requestID = request.id
        self.kidID = request.kidID
        self.itemID = request.itemID
        self.reason = request.reason
        self.approved = approved
        self.minutes = minutes
        self.at = at
        self.by = by
        self.selfApproval = selfApproval
    }

    /// The kid approves their own request, for the time they asked, with no parent to answer (PLAN.md §15.11).
    public static func selfApproved(_ request: TimeRequest, by kid: String, because reason: String, at: Date) -> TimeGrant {
        TimeGrant(request: request, approved: true, minutes: request.minutes, at: at, by: kid, selfApproval: reason)
    }

    /// The shortest reason a kid can give for approving their own request.
    public static let minimumSelfApprovalReason = 10

    /// The alert `alert` was sent with, when it's the kid's self-approval: the kid's phone writes both at the same moment.
    public static func selfApproved(with alert: AlertRecord, from grants: some Sequence<TimeGrant>) -> TimeGrant? {
        guard alert.ruleID == nil else { return nil }
        return grants.first {
            $0.isSelfApproved && $0.kidID == alert.kidID && $0.itemID == alert.itemID
                && abs($0.at.timeIntervalSince(alert.at)) < 1
        }
    }
}

extension TimeRequest {
    /// Whether the kid may approve this request themself: more time for Downtime, a limit, a break or a category the
    /// policy in effect prohibits. Never for Blocked apps (as with one more minute) or to always allow an app, which
    /// changes the policy.
    public var canSelfApprove: Bool {
        switch reason {
        case .downtime, .limit, .breakTime, .prohibited: true
        case .blocked, .alwaysAllow: false
        }
    }
}

/// A "one more minute" the kid took on a block page (`ExtraMinute`), kept on the kid's phone and synced, so the app's
/// details show it on parents' phones too. `itemID` is what the press named, as in `ExtraMinute`.
public struct ExtraMinuteUse: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var kidID: UUID
    public var itemID: UUID?
    public var reason: BlockReason
    public var at: Date
    public var minutes: Int

    public init(id: UUID = UUID(), kidID: UUID, itemID: UUID?, reason: BlockReason, at: Date, minutes: Int) {
        self.id = id
        self.kidID = kidID
        self.itemID = itemID
        self.reason = reason
        self.at = at
        self.minutes = minutes
    }
}

/// A limit used up on the kid's phone: its plan newly shields what the limit counts (PLAN.md §15.2). Kept on the kid's
/// phone and synced, so the day's timeline shows when on parents' phones too. A grant that raises the limit and is
/// then used up too makes another.
public struct LimitReached: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var kidID: UUID
    public var limitID: UUID
    public var name: String
    /// Today's budget when it ran out: the limit plus grants that raised it.
    public var minutes: Int
    public var at: Date

    public init(id: UUID = UUID(), kidID: UUID, limitID: UUID, name: String, minutes: Int, at: Date) {
        self.id = id
        self.kidID = kidID
        self.limitID = limitID
        self.name = name
        self.minutes = minutes
        self.at = at
    }

    /// The limits `plan` finds used up that `previous` (the plan applied before it, nil on a new day) didn't.
    public static func newlyReached(in plan: EnforcementPlan, previous: EnforcementPlan?, names: [UUID: String],
                                    kidID: UUID, at: Date) -> [LimitReached] {
        plan.exhaustedLimits.subtracting(previous?.exhaustedLimits ?? [])
            .sorted { $0.uuidString < $1.uuidString }
            .map { LimitReached(kidID: kidID, limitID: $0, name: names[$0] ?? "Daily", minutes: plan.budgets[$0] ?? 0, at: at) }
    }
}

extension Policy {
    /// The rules in one line, for a kid's row on a parent's Settings: "1 Downtime · 2 limits · 3 blocked · 2 warnings",
    /// "No rules", or "Not enforced" when the policy is off.
    public var summary: String {
        guard enabled else { return "Not enforced" }
        let parts = [(downtime.count, "Downtime", "Downtime"), (limits.count, "limit", "limits"),
                     (blocked.count, "blocked", "blocked"), (limitWarningPercents.count, "warning", "warnings")]
            .filter { $0.0 > 0 }.map { "\($0.0) \($0.0 == 1 ? $0.1 : $0.2)" }
        return parts.isEmpty ? "No rules" : parts.joined(separator: " · ")
    }
}
