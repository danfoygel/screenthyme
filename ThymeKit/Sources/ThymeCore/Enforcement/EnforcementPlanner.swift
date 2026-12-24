import Foundation

/// A grant the kid's phone has applied, with what it needs to know when the grant runs out.
public struct AppliedGrant: Codable, Sendable, Hashable {
    public var grant: TimeGrant
    public var appliedAt: Date
    /// For grants that name an item: the item's use today when applied (the grant counts use after it). For a limit
    /// grant that names nothing: the limit's use when applied, which its minutes start from if the limit was past.
    public var baselineSeconds: Double
    /// For grants that name an app: its own websites' use today when applied (`AppWebsites`). The grant lets them
    /// through too, so their use after it counts against its minutes. Nil for a grant applied by an older build, whose
    /// minutes count the app's use only.
    public var sitesBaselineSeconds: Double?
    /// For Downtime grants: the start of the window occurrence the grant belongs to.
    public var windowStart: Date?
    /// For grants on a prohibited category: when the schedule next changed the policy in effect, as of the grant's
    /// arrival. The grant ends then, with the mode it was given in, even when a later stretch has the same policy.
    public var modeUntil: Date?

    public init(grant: TimeGrant, appliedAt: Date, baselineSeconds: Double = 0, sitesBaselineSeconds: Double? = nil,
                windowStart: Date? = nil, modeUntil: Date? = nil) {
        self.grant = grant
        self.appliedAt = appliedAt
        self.baselineSeconds = baselineSeconds
        self.sitesBaselineSeconds = sitesBaselineSeconds
        self.windowStart = windowStart
        self.modeUntil = modeUntil
    }

    /// What a newer copy of the grant changed on the kid's phone.
    public enum Update: Sendable, Hashable {
        case ended, changed
    }

    /// Takes a parent's newer copy of this grant (PLAN.md §15.12): an end, which is final, or a change of its minutes,
    /// which count from when and from what use it was applied, as if it had been given so. An end keeps the minutes
    /// this phone had: what it let through until then. Nil when the copy brings nothing new.
    public mutating func update(from copy: TimeGrant) -> Update? {
        guard copy.requestID == grant.requestID, grant.endedAt == nil else { return nil }
        if let ended = copy.endedAt {
            grant = grant.ending(at: ended, by: copy.endedBy ?? "A parent")
            return .ended
        }
        guard let change = copy.changed, change.at > grant.changed?.at ?? .distantPast else { return nil }
        grant.minutes = copy.minutes
        grant.changed = change
        return .changed
    }
}

/// "One more minute" from a block page (PLAN.md §15.5): the kid lets a blocked app through for a few minutes of the
/// clock (1 by default, up to 5, set on the kid's phone), without asking. `itemID` is what the press named: the app, or
/// for a category shield the category (a limit) or nothing (Downtime, which then pauses for the whole phone).
public struct ExtraMinute: Codable, Sendable, Hashable {
    public var itemID: UUID?
    public var reason: BlockReason
    public var at: Date
    public var until: Date

    /// How many minutes the kid may choose.
    public static let allowedMinutes = 1...5

    /// A stored setting brought into `allowedMinutes`; nil (never set) is 1.
    public static func minutes(_ setting: Int?) -> Int {
        min(max(setting ?? 1, allowedMinutes.lowerBound), allowedMinutes.upperBound)
    }

    public init(itemID: UUID?, reason: BlockReason, at: Date, minutes: Int = 1) {
        self.itemID = itemID
        self.reason = reason
        self.at = at
        self.until = at.addingTimeInterval(Double(Self.minutes(minutes)) * 60)
    }

    public func isActive(at now: Date) -> Bool {
        at <= now && now < until
    }
}

/// What the kid's phone remembers about enforcement today. Reset at each new day.
public struct EnforcementDayState: Codable, Sendable, Hashable {
    public var day: DayKey
    /// Limit id → the budget (minutes) at which its threshold event fired today.
    public var limitFires: [UUID: Int] = [:]
    public var grants: [AppliedGrant] = []
    public var extraMinutes: [ExtraMinute] = []
    /// Breaks: the use in the utilization's rolling window and the break that's on (PLAN.md "Utilization"). Carried
    /// into the next day.
    public var breaks = BreakTracker()
    /// Limit id → the last warning its use set off today (`LimitWarning`).
    public var limitWarnings: [UUID: LimitWarning.Sent] = [:]

    public init(day: DayKey) {
        self.day = day
    }

    /// Files written before a field existed still load.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        day = try container.decode(DayKey.self, forKey: .day)
        limitFires = try container.decodeIfPresent([UUID: Int].self, forKey: .limitFires) ?? [:]
        grants = try container.decodeIfPresent([AppliedGrant].self, forKey: .grants) ?? []
        extraMinutes = try container.decodeIfPresent([ExtraMinute].self, forKey: .extraMinutes) ?? []
        breaks = try container.decodeIfPresent(BreakTracker.self, forKey: .breaks) ?? BreakTracker()
        limitWarnings = try container.decodeIfPresent([UUID: LimitWarning.Sent].self, forKey: .limitWarnings) ?? [:]
    }

    /// One more minute is once a day per app, or with no app (a Downtime or all-apps limit shield, which names only a
    /// category) once per Downtime window or limit. A break's count starts again with each break.
    /// Never for apps that aren't allowed at all.
    /// - Parameter windowStart: for Downtime, the start of the window's occurrence that's on. One for the same window
    ///   counts from there, not from midnight: one taken before midnight (kept by `current`) still counts, and one from
    ///   the morning end of the night before doesn't, so each occurrence gives exactly one.
    public func canTakeExtraMinute(itemID: UUID?, reason: BlockReason, windowStart: Date? = nil,
                                   calendar: Calendar = .current) -> Bool {
        // Never for Blocked apps, nor for a category the policy in effect prohibits: those ask.
        if case .prohibited = reason { return false }
        guard reason != .blocked else { return false }
        let dayStart = day.start(in: calendar)
        let since = reason == .breakTime ? breaks.breakStart ?? .distantPast : .distantPast
        return !extraMinutes.contains { taken in
            let from = taken.reason == reason ? windowStart ?? dayStart : dayStart
            guard taken.at >= from else { return false }
            guard taken.reason != .breakTime || taken.at >= since else { return false }
            return if let itemID { taken.itemID == itemID } else { taken.itemID == nil && taken.reason == reason }
        }
    }

    /// The state for `day`: `stored` when it's that day's, else a new day's. A new day keeps the day before's one more
    /// minute for Downtime (a window can run past midnight: `canTakeExtraMinute`, and one still running stays on), and
    /// the breaks' window and break, which don't start over at midnight.
    public static func current(_ stored: EnforcementDayState?, day: DayKey, calendar: Calendar = .current)
        -> EnforcementDayState {
        if let stored, stored.day == day { return stored }
        var state = EnforcementDayState(day: day)
        if let stored {
            state.breaks = stored.breaks
            state.breaks.startDay(at: day.start(in: calendar))
        }
        if let stored, stored.day == day.adding(days: -1, calendar: calendar) {
            state.extraMinutes = stored.extraMinutes.filter { minute in
                guard case .downtime = minute.reason else { return false }
                return DayKey(minute.at, calendar: calendar) == stored.day
            }
        }
        return state
    }
}

/// What should be blocked now (PLAN.md §15.2). The Enforcer turns it into ManagedSettings stores.
public struct EnforcementPlan: Codable, Sendable, Hashable {
    public struct Downtime: Codable, Sendable, Hashable {
        public var windowID: UUID
        public var name: String
        public var interval: DateInterval
    }

    /// A Downtime window for some apps that's on now (PLAN.md §15.8).
    public struct ScopedDowntime: Codable, Sendable, Hashable {
        public var windowID: UUID
        public var name: String
        public var interval: DateInterval
        /// Shielded: the window's apps, websites and categories, minus Always Allowed and what grants and one more
        /// minute let through (categories stay categories).
        public var items: Set<UUID>
        /// Let through the window's categories: Always Allowed plus grants and one more minute.
        public var exceptions: Set<UUID>
    }

    /// The whole-phone Downtime window that's on.
    public var downtime: Downtime?
    /// Items usable during Downtime: Always Allowed plus Downtime grants.
    public var downtimeExceptions: Set<UUID> = []
    /// Every Downtime window for some apps that's on, unless paused or all let through.
    public var scopedDowntime: [ScopedDowntime] = []
    /// Limit id → today's budget in minutes (limit plus grants that name no app); nil budget means unlimited today.
    public var budgets: [UUID: Int] = [:]
    /// Limit id → minutes used today.
    public var used: [UUID: Int] = [:]
    public var exhaustedLimits: Set<UUID> = []
    /// Items of exhausted limits, minus Always Allowed and what grants let through (categories stay categories).
    public var limitedItems: Set<UUID> = []
    /// An all-apps limit is exhausted: everything but Always Allowed is shielded.
    public var allAppsLimited = false
    /// Exhausted limit id → the apps (or categories) a parent's grant lets through it, while the grant has time left.
    public var limitPasses: [UUID: Set<UUID>] = [:]
    /// Passes every exhausted limit that counts them lets through: left out of limits' category and all-apps shields.
    public var limitExceptions: Set<UUID> = []
    /// Always blocked items, minus blocked-item grants.
    public var blockedItems: Set<UUID> = []
    /// Always Allowed items, also exempt from exhausted limits.
    public var alwaysAllowed: Set<UUID> = []
    /// When the first running "one more minute" ends: the kid's phone re-applies the plan then.
    public var extraMinuteEnds: Date?
    /// The mandatory break that's on (PLAN.md §15.13), unless a grant or one more minute lifts it: like whole-phone
    /// Downtime, everything but `breakExceptions` is shielded. The kid's phone re-applies the plan at its end.
    public var breakTime: DateInterval?
    /// Items usable during the break: Always Allowed plus break grants and one more minute.
    public var breakExceptions: Set<UUID> = []

    /// The categories the family policy in effect prohibits (PLAN.md "Family policies"), while it's in effect.
    public struct Prohibited: Codable, Sendable, Hashable {
        /// The family policy's id.
        public var policyID: UUID
        /// The mode it's in effect for (`ModeNow.name`): "Swimming", or "Default".
        public var mode: String
        /// When the schedule may next change the policy in effect (`Schedule.nextChange`); nil for never.
        public var until: Date?
        /// Shielded: the categories' items (custom categories', with their moved-in apps), minus Always Allowed and
        /// what grants let through (categories stay categories).
        public var items: Set<UUID>
        /// Let through the categories: Always Allowed plus grants.
        public var exceptions: Set<UUID>

        public init(policyID: UUID, mode: String, until: Date?, items: Set<UUID>, exceptions: Set<UUID>) {
            self.policyID = policyID
            self.mode = mode
            self.until = until
            self.items = items
            self.exceptions = exceptions
        }
    }

    /// What the family policy in effect prohibits, unless empty or a grant naming nothing lifts it all.
    public var prohibited: Prohibited?

    public init() {}

    /// Plans saved before a field existed still load.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        downtime = try container.decodeIfPresent(Downtime.self, forKey: .downtime)
        downtimeExceptions = try container.decodeIfPresent(Set<UUID>.self, forKey: .downtimeExceptions) ?? []
        scopedDowntime = try container.decodeIfPresent([ScopedDowntime].self, forKey: .scopedDowntime) ?? []
        budgets = try container.decodeIfPresent([UUID: Int].self, forKey: .budgets) ?? [:]
        used = try container.decodeIfPresent([UUID: Int].self, forKey: .used) ?? [:]
        exhaustedLimits = try container.decodeIfPresent(Set<UUID>.self, forKey: .exhaustedLimits) ?? []
        limitedItems = try container.decodeIfPresent(Set<UUID>.self, forKey: .limitedItems) ?? []
        allAppsLimited = try container.decodeIfPresent(Bool.self, forKey: .allAppsLimited) ?? false
        limitPasses = try container.decodeIfPresent([UUID: Set<UUID>].self, forKey: .limitPasses) ?? [:]
        limitExceptions = try container.decodeIfPresent(Set<UUID>.self, forKey: .limitExceptions) ?? []
        blockedItems = try container.decodeIfPresent(Set<UUID>.self, forKey: .blockedItems) ?? []
        alwaysAllowed = try container.decodeIfPresent(Set<UUID>.self, forKey: .alwaysAllowed) ?? []
        extraMinuteEnds = try container.decodeIfPresent(Date.self, forKey: .extraMinuteEnds)
        breakTime = try container.decodeIfPresent(DateInterval.self, forKey: .breakTime)
        breakExceptions = try container.decodeIfPresent(Set<UUID>.self, forKey: .breakExceptions) ?? []
        prohibited = try container.decodeIfPresent(Prohibited.self, forKey: .prohibited)
    }

    /// The name and occurrence of Downtime window `id`, if it's on.
    public func downtime(_ id: UUID) -> (name: String, interval: DateInterval)? {
        if let downtime, downtime.windowID == id { return (downtime.name, downtime.interval) }
        return scopedDowntime.first { $0.windowID == id }.map { ($0.name, $0.interval) }
    }

    /// Something is blocked by Downtime now.
    public var hasDowntime: Bool { downtime != nil || !scopedDowntime.isEmpty }
}

/// The family policy that applies now by the kid's schedule (PLAN.md "Schedule and modes"), for the planner.
public struct PolicyInEffect: Sendable, Hashable {
    public var policy: FamilyPolicy
    /// The mode it's in effect for (`ModeNow.name`).
    public var mode: String
    /// When the schedule may next change the policy in effect (`Schedule.nextChange`); nil for never.
    public var until: Date?

    public init(policy: FamilyPolicy, mode: String, until: Date?) {
        self.policy = policy
        self.mode = mode
        self.until = until
    }
}

public enum EnforcementPlanner {
    /// - Parameters:
    ///   - usage: seconds used today per app or website item (Apple's data).
    ///   - endingWindows: Downtime windows whose final interval just ended (DeviceActivity can call a moment early).
    ///   - exempt: apps whose use all-apps limits don't count: those never blocked (ScreenThyme itself, Phone), and
    ///     those whose use is Safari's on their website (`WebMirror`).
    ///   - inEffect: the family policy that applies now by the kid's schedule (`ModeNow.familyPolicy`), the mode's
    ///     name and when the schedule may next change it; its prohibited categories are shielded.
    public static func plan(policy: Policy, items: [UUID: TrackedItem], usage: [UUID: Double], state: EnforcementDayState,
                            now: Date, endingWindows: Set<UUID> = [], exempt: Set<UUID> = [],
                            inEffect: PolicyInEffect? = nil, calendar: Calendar = .current) -> EnforcementPlan {
        var plan = EnforcementPlan()
        guard policy.enabled else { return plan }
        let prohibitedItems = inEffect.map { policy.prohibitedItems($0.policy.prohibited, items: items) } ?? []
        let policy = policy.resolved(items: items)
        // Apps moved to another custom category count with that one (PLAN.md §15.14).
        let apple = items
        let items = CustomCategories(policy: policy, items: items).categorizing(items)
        let today = DayKey(now, calendar: calendar)
        let grants = state.day == today ? state.grants.filter(\.grant.approved) : []
        let limitFires = state.day == today ? state.limitFires : [:]
        let extraMinutes = state.day == today ? state.extraMinutes.filter { $0.isActive(at: now) } : []
        plan.extraMinuteEnds = extraMinutes.map(\.until).min()
        plan.alwaysAllowed = policy.alwaysAllowed
        // What a pass lets through: the item, and an app's own websites. iOS shields an app whose website a shield names
        // by its token, with its own "Restricted" page (`AppWebsites`).
        func withOwnSites(_ passed: Set<UUID>) -> Set<UUID> {
            passed.union(AppWebsites.sites(of: passed, items: items))
        }

        // Downtime for the whole phone: the first window that's on.
        for window in policy.downtime where window.isWholePhone && !endingWindows.contains(window.id) {
            guard let interval = window.daily.occurrence(containing: now, calendar: calendar) else { continue }
            plan.downtime = .init(windowID: window.id, name: window.name, interval: interval)
            break
        }
        plan.downtimeExceptions = policy.alwaysAllowed
        if let downtime = plan.downtime {
            for applied in grants {
                guard case let .downtime(windowID) = applied.grant.reason, windowID == downtime.windowID,
                      applied.windowStart == downtime.interval.start, isLeft(applied, usage: usage, now: now, items: items) else { continue }
                if let item = applied.grant.itemID {
                    plan.downtimeExceptions.insert(item)
                } else {
                    // A request from a Downtime block page is for the whole phone: Downtime pauses.
                    plan.downtime = nil
                    break
                }
            }
        }
        if let downtime = plan.downtime {
            for minute in extraMinutes where minute.reason == .downtime(downtime.windowID) {
                if let item = minute.itemID { plan.downtimeExceptions.insert(item) } else { plan.downtime = nil }
            }
        }

        // Downtime for some apps: every window that's on. Its shields name the app (or the category), so a grant or one
        // more minute lets that through; one with no item pauses the window.
        for window in policy.downtime where !endingWindows.contains(window.id) {
            guard let targets = policy.downtimeItems(window),
                  let interval = window.daily.occurrence(containing: now, calendar: calendar) else { continue }
            let reason = BlockReason.downtime(window.id)
            var scoped = EnforcementPlan.ScopedDowntime(windowID: window.id, name: window.name, interval: interval,
                                                        items: targets.subtracting(policy.alwaysAllowed),
                                                        exceptions: policy.alwaysAllowed)
            let passes = grants.filter { $0.grant.reason == reason && $0.windowStart == interval.start
                && isLeft($0, usage: usage, now: now, items: items) }.map(\.grant.itemID)
                + extraMinutes.filter { $0.reason == reason }.map(\.itemID)
            guard !passes.contains(nil) else { continue }
            let passed = withOwnSites(Set(passes.compactMap { $0 }))
            scoped.items.subtract(passed)
            scoped.exceptions.formUnion(passed)
            if !scoped.items.isEmpty { plan.scopedDowntime.append(scoped) }
        }

        // Limits. A grant that names an app (or a category) lets only that through the limit, with the app's own websites
        // (`AppWebsites`), for its minutes of use; one that names nothing (an all-apps limit's category shield) raises the
        // limit for everything it counts.
        let weekday = calendar.component(.weekday, from: now)
        for limit in policy.limits where limit.enabled {
            let used = Int(usedSeconds(limit, items: items, usage: usage, alwaysAllowed: policy.alwaysAllowed,
                                       exempt: exempt) / 60)
            plan.used[limit.id] = used
            guard let budget = Self.budget(for: limit.id, minutes: limit.minutes(on: weekday), grants: grants)
            else { continue }  // the rest of today
            plan.budgets[limit.id] = budget
            // iOS's event counts a category's Always Allowed and moved-out apps too; then only our own count ends the limit.
            let fired = limitFires[limit.id] == budget && !eventMiscounts(limit, policy: policy, items: apple)
            if used >= budget || fired {
                plan.exhaustedLimits.insert(limit.id)
                let passes = withOwnSites(Set(grants.filter {
                    $0.grant.reason == .limit(limit.id) && isLeft($0, usage: usage, now: now, items: items)
                }.compactMap(\.grant.itemID)))
                if !passes.isEmpty { plan.limitPasses[limit.id] = passes }
                if limit.allApps {
                    plan.allAppsLimited = true
                } else {
                    plan.limitedItems.formUnion(limit.items.subtracting(policy.alwaysAllowed).subtracting(passes))
                }
            }
        }
        // What every used-up limit that counts it lets through: categories and "all apps" shields leave these out.
        let exhausted = policy.limits.filter { plan.exhaustedLimits.contains($0.id) }
        for (limitID, passes) in plan.limitPasses {
            for item in passes where exhausted.allSatisfy({ other in
                other.id == limitID || plan.limitPasses[other.id]?.contains(item) == true
                    || !Self.counts(other, item: item, items: items, alwaysAllowed: policy.alwaysAllowed)
            }) {
                plan.limitExceptions.insert(item)
            }
        }
        // One more minute lets the pressed item through every exhausted limit; the limit stays used up. An all-apps
        // limit's shield names only a category, so its minute is for the whole phone.
        for minute in extraMinutes {
            guard case let .limit(limitID) = minute.reason, plan.exhaustedLimits.contains(limitID) else { continue }
            if policy.limits.contains(where: { $0.id == limitID && $0.allApps }) {
                plan.allAppsLimited = false
            } else if let item = minute.itemID {
                plan.limitedItems.subtract(withOwnSites([item]))
            } else if let limit = policy.limits.first(where: { $0.id == limitID }) {
                plan.limitedItems.subtract(limit.items)
            }
        }

        // A break, while a utilization is in effect: a grant or one more minute that names an app lets it through;
        // one that names nothing (the shield names only a category) lifts the break while it has time left.
        if policy.enabled, state.breaks.rule != nil, state.day == today, let start = state.breaks.breakStart,
           let until = state.breaks.breakUntil, start <= now, now < until {
            plan.breakTime = DateInterval(start: start, end: until)
            plan.breakExceptions = policy.alwaysAllowed
            let passes = grants.filter { $0.grant.reason == .breakTime && $0.appliedAt >= start
                && isLeft($0, usage: usage, now: now, items: items) }.map(\.grant.itemID)
                + extraMinutes.filter { $0.reason == .breakTime && $0.at >= start }.map(\.itemID)
            if passes.contains(nil) {
                plan.breakTime = nil
                plan.breakExceptions = []
            } else {
                plan.breakExceptions.formUnion(passes.compactMap { $0 })
            }
        }

        // The categories the family policy in effect prohibits. Only asking gets past them (no one more minute): a grant
        // that names an app or a category lets that through; one that names nothing lifts them all. A grant ends with the
        // mode it was given in.
        if let inEffect, !prohibitedItems.isEmpty {
            var prohibited = EnforcementPlan.Prohibited(policyID: inEffect.policy.id, mode: inEffect.mode,
                                                        until: inEffect.until,
                                                        items: prohibitedItems.subtracting(policy.alwaysAllowed),
                                                        exceptions: policy.alwaysAllowed)
            let passes = grants.filter { applied in
                applied.grant.reason == .prohibited(inEffect.policy.id) && applied.modeUntil.map { now < $0 } != false
                    && isLeft(applied, usage: usage, now: now, items: items)
            }.map(\.grant.itemID)
            if !passes.contains(nil) {
                let passed = withOwnSites(Set(passes.compactMap { $0 }))
                prohibited.items.subtract(passed)
                prohibited.exceptions.formUnion(passed)
                if !prohibited.items.isEmpty { plan.prohibited = prohibited }
            }
        }

        // Blocked items.
        plan.blockedItems = policy.blocked
        for applied in grants {
            guard applied.grant.reason == .blocked, let item = applied.grant.itemID else { continue }
            if isLeft(applied, usage: usage, now: now, items: items) { plan.blockedItems.subtract(withOwnSites([item])) }
        }

        // Websites an app opens in its own browser go through the "everything but" and category shields wherever the
        // app does (`InAppSites`). Only as exceptions: Blocked, a limit or a Downtime window naming the site itself
        // still shields it by its token, in every app and browser (a pass for the app whose own site it is lifts that,
        // `AppWebsites`).
        func sites(_ ids: Set<UUID>) -> Set<UUID> { InAppSites.sites(for: ids, entries: policy.inAppSites, items: items) }
        plan.downtimeExceptions.formUnion(sites(plan.downtimeExceptions))
        plan.breakExceptions.formUnion(sites(plan.breakExceptions))
        if let prohibited = plan.prohibited {
            let named = prohibited.items
            plan.prohibited?.exceptions.formUnion(sites(prohibited.exceptions).filter { site in
                !named.contains(site) && items[site]?.match.map(named.contains) != true
            })
        }
        // The Enforcer lets Always Allowed through every limit itself; its apps' sites go with the grants' here.
        plan.limitExceptions.formUnion(sites(plan.limitExceptions.union(plan.alwaysAllowed)))
        // Not the sites a window names itself (Apple's item or a scanned one): it shields them, and the block page and
        // details screens skip a window whose exceptions hold what they explain.
        for index in plan.scopedDowntime.indices {
            let named = plan.scopedDowntime[index].items
            plan.scopedDowntime[index].exceptions.formUnion(sites(plan.scopedDowntime[index].exceptions).filter { site in
                !named.contains(site) && items[site]?.match.map(named.contains) != true
                    && !named.contains { items[$0]?.match == site }
            })
        }
        return plan
    }

    /// Takes in a wake for breaks (`BreakTracker`): today's use as all-apps limits count it, so Always Allowed and
    /// `exempt` apps don't count, under `utilization`, the one in effect (the family policy's that applies now,
    /// `ModeNow.utilization`). Returns true when a break starts. Call it before `plan`.
    @discardableResult
    /// `ruleEnds`: when the schedule may next change the policy in effect (`Schedule.nextChange`); a break ends by then.
    public static func trackBreaks(policy: Policy, utilization: Utilization?, ruleEnds: Date? = nil,
                                   items: [UUID: TrackedItem], usage: [UUID: Double], state: inout EnforcementDayState,
                                   now: Date, exempt: Set<UUID> = []) -> Bool {
        let rule = policy.enabled ? utilization : nil
        let policy = policy.resolved(items: items)
        let items = CustomCategories(policy: policy, items: items).categorizing(items)
        let counted = totalSeconds(items: items, usage: usage, excluding: policy.alwaysAllowed.union(exempt))
        return state.breaks.observe(counted: counted, at: now, rule: rule, ruleEnds: ruleEnds)
    }

    /// Whether `limit` counts `item` (an app, website or category, or a scanned one through its match): it's in the
    /// limit, in a category the limit holds, or the limit is for all apps. Always Allowed items count toward none.
    static func counts(_ limit: AppLimit, item: UUID, items: [UUID: TrackedItem], alwaysAllowed: Set<UUID>) -> Bool {
        let ids = Set([item, items[item]?.match].compactMap { $0 })
        guard ids.isDisjoint(with: alwaysAllowed) else { return false }
        if limit.allApps || !limit.items.isDisjoint(with: ids) { return true }
        let categories = categoryNames(limit.items, items: items)
        let own = ids.compactMap { items[$0] }.compactMap { $0.kind == .category ? $0.identifier : $0.category }
        return own.contains(where: categories.contains)
    }

    /// Whether iOS's threshold event for `limit` would count what the limit doesn't: an Always Allowed app in one of its
    /// categories (`eventCountsAlwaysAllowed`), one it names itself (`namesAlwaysAllowed`), one Apple puts there that was
    /// moved to another custom category, or one in the Hidden category that it names (itself, or through Hidden), whose
    /// time counts nowhere. Such a limit gets no event, and the wakes end it from our own count. `policy` resolved;
    /// `items` as Apple has them.
    public static func eventMiscounts(_ limit: AppLimit, policy: Policy, items: [UUID: TrackedItem]) -> Bool {
        guard !limit.allApps else { return false }
        let custom = CustomCategories(policy: policy, items: items)
        return namesAlwaysAllowed(limit, items: items, alwaysAllowed: policy.alwaysAllowed)
            || eventCountsAlwaysAllowed(limit, items: items, alwaysAllowed: policy.alwaysAllowed)
            || !custom.movedOut(of: categoryNames(limit.items, items: items), items: items).isEmpty
            || limit.items.contains { id in items[id].map { $0.kind != .category && custom.isHidden($0) } == true }
    }

    /// Whether `limit` names an Always Allowed item (or its match) itself. An event registered before the item was made
    /// Always Allowed keeps counting it, and its fire stays on record, so such a limit gets no event either.
    static func namesAlwaysAllowed(_ limit: AppLimit, items: [UUID: TrackedItem], alwaysAllowed: Set<UUID>) -> Bool {
        let named = limit.items.union(limit.items.compactMap { items[$0]?.match })
        return alwaysAllowed.contains { id in
            named.contains(id) || items[id]?.match.map(named.contains) == true
        }
    }

    /// Whether iOS's threshold event for `limit` would count an Always Allowed app or website: one (or its match) in a
    /// category the limit holds. An event can't leave anything out of a category, so such a limit has none: the wake
    /// alarm's wakes (every minute of use) end it from our own count, which leaves Always Allowed out. Unmatched
    /// scanned apps have no known category and can't be seen here.
    public static func eventCountsAlwaysAllowed(_ limit: AppLimit, items: [UUID: TrackedItem],
                                                alwaysAllowed: Set<UUID>) -> Bool {
        guard !limit.allApps else { return false }
        let categories = categoryNames(limit.items, items: items)
        guard !categories.isEmpty else { return false }
        return alwaysAllowed.contains { id in
            [id, items[id]?.match].compactMap { $0 }.compactMap { items[$0] }
                .contains { $0.kind != .category && $0.category.map(categories.contains) == true }
        }
    }

    /// Minutes parents' approved `grants` add to limit `limitID`; nil when one gave the rest of the day. Only grants
    /// that name nothing raise the limit: one for an app lets that app through instead.
    public static func extraMinutes(for limitID: UUID, grants: some Sequence<TimeGrant>) -> Int? {
        var total = 0
        for grant in grants where raises(limitID, grant) {
            guard let minutes = addedMinutes(grant) else { return nil }
            total += minutes
        }
        return total
    }

    /// The part of `extraMinutes` the kid gave themselves (self-approved grants), counting only what the kid first
    /// gave: time a parent added by changing a self-approval isn't the kid's, and one a parent shortened or ended
    /// early counts at what's left of it. Nil when the kid gave themselves the rest of the day and it still stands.
    public static func selfApprovedMinutes(for limitID: UUID, grants: some Sequence<TimeGrant>) -> Int? {
        var total = 0
        for grant in grants where grant.isSelfApproved && raises(limitID, grant) {
            switch (addedMinutes(grant), grant.givenMinutes) {
            case let (added?, given?): total += min(added, given)
            case let (added?, nil): total += added
            case let (nil, given?): total += given
            case (nil, nil): return nil
            }
        }
        return total
    }

    /// Today's budget for limit `limitID` of `minutes`, with what parents' applied grants that name nothing add; nil
    /// when one gave the rest of the day. Each grant's minutes count from the limit's use when it was applied, if that
    /// was past the budget so far: time given after the limit ran out is time from then, not from the limit.
    public static func budget(for limitID: UUID, minutes: Int, grants: some Sequence<AppliedGrant>) -> Int? {
        var budget = minutes
        for applied in grants.filter({ raises(limitID, $0.grant) }).sorted(by: { $0.appliedAt < $1.appliedAt }) {
            guard let added = addedMinutes(applied.grant) else { return nil }
            budget = max(budget, Int(applied.baselineSeconds / 60)) + added
        }
        return budget
    }

    /// A parent's approval that raises limit `limitID`: it names no app.
    static func raises(_ limitID: UUID, _ grant: TimeGrant) -> Bool {
        grant.approved && grant.reason == .limit(limitID) && grant.itemID == nil
    }

    /// The minutes a limit grant adds; nil for the rest of the day. One ended early adds only the minutes of the clock
    /// it ran, at most its own: no more use than that can have come from it.
    static func addedMinutes(_ grant: TimeGrant) -> Int? {
        if let ended = grant.endedAt {
            let ran = max(0, Int((ended.timeIntervalSince(grant.at) / 60).rounded(.up)))
            return min(grant.minutes ?? ran, ran)
        }
        return grant.minutes
    }

    /// Seconds `limit` counts: its apps, websites and categories, or for all apps everything but `exempt`; Always
    /// Allowed counts toward none. `limit` is from a resolved policy.
    public static func usedSeconds(_ limit: AppLimit, items: [UUID: TrackedItem], usage: [UUID: Double],
                                   alwaysAllowed: Set<UUID>, exempt: Set<UUID> = []) -> Double {
        limit.allApps
            ? totalSeconds(items: items, usage: usage, excluding: alwaysAllowed.union(exempt))
            : seconds(of: limit.items, items: items, usage: usage, excluding: alwaysAllowed)
    }

    /// The baseline a grant gets when applied (`AppliedGrant.baselineSeconds`): the use of the item it names, or for a
    /// limit grant that names nothing, the limit's use.
    public static func baseline(for grant: TimeGrant, policy: Policy, items: [UUID: TrackedItem], usage: [UUID: Double],
                                exempt: Set<UUID> = []) -> Double {
        if let item = grant.itemID { return usage[item] ?? 0 }
        guard case let .limit(limitID) = grant.reason else { return 0 }
        let policy = policy.resolved(items: items)
        let items = CustomCategories(policy: policy, items: items).categorizing(items)
        guard let limit = policy.limits.first(where: { $0.id == limitID }) else { return 0 }
        return usedSeconds(limit, items: items, usage: usage, alwaysAllowed: policy.alwaysAllowed, exempt: exempt)
    }

    /// Seconds used by `targets`: apps and websites directly, categories through their apps and websites, each once.
    /// `excluded` apps and categories don't count, directly or through a scanned item matched to them, and neither does
    /// the Hidden category (`items` categorized, `CustomCategories.isHidden`), even named itself.
    public static func seconds(of targets: Set<UUID>, items: [UUID: TrackedItem], usage: [UUID: Double],
                               excluding excluded: Set<UUID> = []) -> Double {
        let categories = categoryNames(targets, items: items)
        let excludedIDs = excluded.union(excluded.compactMap { items[$0]?.match })
        let excludedCategories = categoryNames(excluded, items: items)
        var counted = Set<UUID>()
        for (id, _) in usage {
            guard let item = items[id], !excludedIDs.contains(id), !CustomCategories.isHidden(item),
                  item.category.map(excludedCategories.contains) != true else { continue }
            // A matched scanned item repeats its match's use: count it as the match, so it counts once.
            let own = item.isScanned ? item.match ?? id : id
            if targets.contains(id) || item.category.map(categories.contains) == true { counted.insert(own) }
        }
        return counted.reduce(0) { $0 + (usage[$1] ?? 0) }
    }

    /// The category names `ids` stand for, which apps and websites name in `TrackedItem.category`: a scanned category's
    /// is its match's, from Apple's data (`TokenMatching`).
    public static func categoryNames(_ ids: some Sequence<UUID>, items: [UUID: TrackedItem]) -> Set<String> {
        Set(ids.compactMap { items[$0] }.filter { $0.kind == .category }.map { item in
            item.match.flatMap { items[$0] }?.identifier ?? item.identifier
        })
    }

    /// Seconds of all use, for all-apps limits: Apple's per-app numbers except `excluded` apps (directly, through a
    /// scanned item matched to them, or through their category), minus excluded websites, which also count toward
    /// Safari. Scanned items only repeat their match's use, and websites aren't added, so nothing counts twice. Apps in
    /// the Hidden category (`items` categorized) don't count unless `countingHidden`; hidden websites aren't taken off
    /// their browser's time, as nearly all of theirs is inside other apps (ads), which Apple counts as those apps'.
    public static func totalSeconds(items: [UUID: TrackedItem], usage: [UUID: Double], excluding excluded: Set<UUID> = [],
                                    countingHidden: Bool = false) -> Double {
        let excludedIDs = excluded.union(excluded.compactMap { items[$0]?.match })
        let excludedCategories = categoryNames(excluded, items: items)
        var apps = 0.0
        var excludedSites = 0.0
        for (id, seconds) in usage {
            guard let item = items[id], !item.isScanned else { continue }
            let isExcluded = excludedIDs.contains(id) || item.category.map(excludedCategories.contains) == true
                || (!countingHidden && item.kind == .app && CustomCategories.isHidden(item))
            switch item.kind {
            case .app where !isExcluded: apps += seconds
            case .domain where isExcluded: excludedSites += seconds
            default: break
            }
        }
        return max(0, apps - excludedSites)
    }

    /// Seconds of the Hidden category's apps (`items` categorized) that all-apps totals would otherwise count: what
    /// leaves the day's total and the phone's in-use time (`DayTotal`). Not `excluded` ones (Safari's on their website).
    public static func hiddenSeconds(items: [UUID: TrackedItem], usage: [UUID: Double], excluding excluded: Set<UUID> = [])
        -> Double {
        totalSeconds(items: items, usage: usage, excluding: excluded, countingHidden: true)
            - totalSeconds(items: items, usage: usage, excluding: excluded)
    }

    /// A grant still has time left: minutes of the item's use, or of the clock for the whole phone or a scanned item,
    /// whose use Apple's data doesn't report (always, for a grant until the window or day ends), unless a parent ended it.
    /// `items` (categorized or not) for an app grant's own websites, whose use counts with the app's
    /// (`AppliedGrant.sitesBaselineSeconds`).
    static func isLeft(_ applied: AppliedGrant, usage: [UUID: Double], now: Date,
                       items: [UUID: TrackedItem] = [:]) -> Bool {
        guard !applied.grant.isEnded(at: now) else { return false }
        guard let minutes = applied.grant.minutes else { return true }
        guard let item = applied.grant.itemID, let used = usage[item] else {
            return now < applied.appliedAt.addingTimeInterval(Double(minutes) * 60)
        }
        var since = used - applied.baselineSeconds
        if let sitesBaseline = applied.sitesBaselineSeconds {
            since += AppWebsites.seconds(of: item, items: items, usage: usage) - sitesBaseline
        }
        return since < Double(minutes) * 60
    }

    /// A grant's `AppliedGrant.sitesBaselineSeconds`: its app's own websites' use in `usage`. Nil for one that names
    /// nothing.
    public static func sitesBaseline(for grant: TimeGrant, items: [UUID: TrackedItem], usage: [UUID: Double]) -> Double? {
        grant.itemID.map { AppWebsites.seconds(of: $0, items: items, usage: usage) }
    }
}
