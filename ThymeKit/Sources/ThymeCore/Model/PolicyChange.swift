import Foundation

/// One parent's save of a kid's policy, for the change history (PLAN.md §15.7): who, when, and the policy before and
/// after, so the history can say what changed in names as they are now. Saved as `PolicyChange.<id>`; only parents'
/// phones read them.
public struct PolicyChange: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var kidID: UUID
    public var at: Date
    /// The parent's name, as on their grants (`AppModel.senderName`).
    public var by: String
    /// `nil` for the kid's first policy, which was edited from an empty one.
    public var before: Policy?
    public var after: Policy
    /// A save for some days only: when it changes back (its `TemporaryChange` in `after.temporary`, same id).
    public var until: Date?
    /// The rulesets `before` and `after` were saved with, for a save made before schedules replaced them
    /// (`LegacyRuleSets`); nil for one saved without.
    public var beforeRuleSets: LegacyRuleSets?
    public var afterRuleSets: LegacyRuleSets?

    public init(id: UUID = UUID(), kidID: UUID, at: Date, by: String, before: Policy?, after: Policy, until: Date? = nil,
                beforeRuleSets: LegacyRuleSets? = nil, afterRuleSets: LegacyRuleSets? = nil) {
        self.id = id
        self.kidID = kidID
        self.at = at
        self.by = by
        self.before = before
        self.after = after
        self.until = until
        self.beforeRuleSets = beforeRuleSets
        self.afterRuleSets = afterRuleSets
    }

    private enum CodingKeys: String, CodingKey { case id, kidID, at, by, before, after, until, beforeRuleSets, afterRuleSets }

    /// A save made before schedules replaced rulesets has them in its policies: they're kept apart
    /// (`beforeRuleSets`, `afterRuleSets`), and saved under those keys from then on. Never fails for them.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        kidID = try container.decode(UUID.self, forKey: .kidID)
        at = try container.decode(Date.self, forKey: .at)
        by = try container.decode(String.self, forKey: .by)
        before = try container.decodeIfPresent(Policy.self, forKey: .before)
        after = try container.decode(Policy.self, forKey: .after)
        until = try container.decodeIfPresent(Date.self, forKey: .until)
        func kept(_ key: CodingKeys, in policy: CodingKeys) -> LegacyRuleSets? {
            if let saved = try? container.decodeIfPresent(LegacyRuleSets.self, forKey: key) { return saved }
            return (try? container.decodeIfPresent(LegacyRuleSets.InPolicy.self, forKey: policy))?.value
        }
        beforeRuleSets = kept(.beforeRuleSets, in: .before)
        afterRuleSets = kept(.afterRuleSets, in: .after)
    }

    public var edits: [PolicyEdit] {
        PolicyEdit.between(before ?? Policy(kidID: kidID), after, ruleSets: (beforeRuleSets, afterRuleSets))
    }

    /// The policy in force at `date`: the last save before it, or the first save's `before` (nil when the kid had none
    /// yet). `current` when nothing was saved since `date`, or no saves are known. Temporary changes that ended by
    /// `date` are changed back.
    public static func policy(at date: Date, changes: [PolicyChange], current: Policy?) -> Policy? {
        let sorted = changes.sorted { $0.at < $1.at }
        guard let next = sorted.first(where: { $0.at > date }) else { return current?.current(at: date) }
        return (sorted.last { $0.at <= date }?.after ?? next.before)?.current(at: date)
    }
}

/// One difference between two policies. Items stay ids, named when shown.
public enum PolicyEdit: Sendable, Hashable {
    case enforcement(on: Bool)
    case downtimeAdded(DowntimeWindow)
    case downtimeRemoved(DowntimeWindow)
    case downtimeChanged(from: DowntimeWindow, to: DowntimeWindow)
    case limitAdded(AppLimit)
    case limitRemoved(AppLimit)
    case limitChanged(from: AppLimit, to: AppLimit)
    case groupAdded(ItemGroup)
    case groupRemoved(ItemGroup)
    case groupChanged(from: ItemGroup, to: ItemGroup)
    /// Custom categories set up for Apple's (`Policy.withCustomCategories`), or the parents' own added, by name.
    case categoriesAdded([String])
    /// Categories of the parents' own removed, by name.
    case categoriesRemoved([String])
    /// A category's name changed (`Policy.renameCategory`): old and new.
    case categoryRenamed(from: String, to: String)
    /// An app or website moved between custom categories (PLAN.md §15.14): the groups it left and joined, nil for the
    /// one of Apple's own category for it.
    case categoryMove(item: UUID, from: UUID?, to: UUID?)
    case alwaysAllowed(added: Set<UUID>, removed: Set<UUID>)
    case uncounted(added: Set<UUID>, removed: Set<UUID>)
    /// The websites an app opens in its own browser (`InAppSite`), by the app.
    case inAppSites(app: UUID, added: Set<UUID>, removed: Set<UUID>)
    case blocked(added: Set<UUID>, removed: Set<UUID>)
    /// A Content & Privacy setting, with its values as shown ("On", "12+").
    case restriction(name: String, from: String, to: String)
    case websites(list: String, added: [String], removed: [String])
    case breaks(from: BreakRule?, to: BreakRule?)
    case limitWarnings(from: [Int], to: [Int])
    /// Whether the kid may approve their own requests, and the wait first (`SelfApprovalRule`).
    case selfApproval(from: SelfApprovalRule, to: SelfApprovalRule)
    case modeAdded(ScheduleMode)
    case modeRemoved(ScheduleMode)
    case modeChanged(from: ScheduleMode, to: ScheduleMode)
    /// The modes put in another order (their priority), by name.
    case modesReordered([String])
    /// The family policy outside every mode (`Schedule.defaultPolicy`); nil for none.
    case defaultPolicy(from: UUID?, to: UUID?)
    /// A favorite policy applied in place of the schedule, its end changed, or ended (`Schedule.override`).
    case override(from: PolicyOverride?, to: PolicyOverride?)
    /// Policies saved before schedules replaced rulesets (`LegacyRuleSets`): the default rulesets set up, by name.
    case ruleSetsSetUp([String])
    case ruleSetAdded(LegacyRuleSet)
    case ruleSetRemoved(LegacyRuleSet)
    /// A ruleset renamed, or its weekdays changed. Changes to its rules are `inRuleSet`.
    case ruleSetChanged(from: LegacyRuleSet, to: LegacyRuleSet)
    /// A change to one ruleset's Downtime, limits, Blocked, limit warnings or breaks, with the ruleset's name.
    indirect case inRuleSet(String, PolicyEdit)
    /// A parent chose a ruleset for some days; nil: back to each weekday's own.
    case ruleSetChosen(LegacyRuleSetChoice?)

    /// In the order the policy screen shows them. `ruleSets`: what the two were saved with, for policies saved before
    /// schedules replaced rulesets (`PolicyChange.beforeRuleSets`); their rules are compared ruleset by ruleset, as the
    /// policy's own Downtime, limits, warnings, breaks and Blocked are only some of theirs.
    public static func between(_ old: Policy, _ new: Policy,
                               ruleSets: (old: LegacyRuleSets?, new: LegacyRuleSets?) = (nil, nil)) -> [PolicyEdit] {
        var edits: [PolicyEdit] = []
        if old.enabled != new.enabled { edits.append(.enforcement(on: new.enabled)) }
        switch ruleSets {
        case let (oldSets?, newSets?):
            edits += ruleSetChanges(oldSets, newSets)
        case let (nil, newSets?):
            // Rulesets set up from the policy's own rules, which the one in effect on most days kept.
            edits.append(.ruleSetsSetUp(newSets.ruleSets.map(\.name)))
            edits += ruleChanges(old, new)
        default:
            edits += ruleChanges(old, new)
        }
        // The wait doesn't matter while it's off.
        func effective(_ rule: SelfApprovalRule) -> SelfApprovalRule { rule.enabled ? rule : SelfApprovalRule(enabled: false) }
        if effective(old.selfApproval) != effective(new.selfApproval) {
            edits.append(.selfApproval(from: old.selfApproval, to: new.selfApproval))
        }
        edits += changes(old.schedule.modes, new.schedule.modes, added: PolicyEdit.modeAdded,
                         removed: PolicyEdit.modeRemoved, changed: PolicyEdit.modeChanged)
        let kept = Set(old.schedule.modes.map(\.id)).intersection(new.schedule.modes.map(\.id))
        let (oldOrder, newOrder) = (old.schedule.modes.filter { kept.contains($0.id) },
                                    new.schedule.modes.filter { kept.contains($0.id) })
        if oldOrder.map(\.id) != newOrder.map(\.id) { edits.append(.modesReordered(newOrder.map(\.name))) }
        if old.schedule.defaultPolicy != new.schedule.defaultPolicy {
            edits.append(.defaultPolicy(from: old.schedule.defaultPolicy, to: new.schedule.defaultPolicy))
        }
        if old.schedule.override != new.schedule.override {
            edits.append(.override(from: old.schedule.override, to: new.schedule.override))
        }
        edits += changes(old.groups.filter { !$0.isCategory }, new.groups.filter { !$0.isCategory },
                         added: PolicyEdit.groupAdded, removed: PolicyEdit.groupRemoved, changed: PolicyEdit.groupChanged)
        edits += categoryChanges(old.groups.filter(\.isCategory), new.groups.filter(\.isCategory))
        if old.alwaysAllowed != new.alwaysAllowed {
            edits.append(.alwaysAllowed(added: new.alwaysAllowed.subtracting(old.alwaysAllowed),
                                        removed: old.alwaysAllowed.subtracting(new.alwaysAllowed)))
        }
        if old.uncounted != new.uncounted {
            edits.append(.uncounted(added: new.uncounted.subtracting(old.uncounted),
                                    removed: old.uncounted.subtracting(new.uncounted)))
        }
        let (oldSites, newSites) = (Self.sitesByApp(old), Self.sitesByApp(new))
        for app in Set(oldSites.keys).union(newSites.keys).sorted() {
            let (from, to) = (oldSites[app] ?? [], newSites[app] ?? [])
            if from != to { edits.append(.inAppSites(app: app, added: to.subtracting(from), removed: from.subtracting(to))) }
        }
        for setting in Restrictions.settings {
            let (from, to) = (setting.value(old.restrictions), setting.value(new.restrictions))
            if from != to { edits.append(.restriction(name: setting.name, from: from, to: to)) }
        }
        let (oldLists, newLists) = (old.restrictions.webFilter.lists, new.restrictions.webFilter.lists)
        for list in WebFilter.listNames {
            let (from, to) = (oldLists[list] ?? [], newLists[list] ?? [])
            let added = to.filter { !from.contains($0) }, removed = from.filter { !to.contains($0) }
            if !added.isEmpty || !removed.isEmpty { edits.append(.websites(list: list, added: added, removed: removed)) }
        }
        return edits
    }

    private static func sitesByApp(_ policy: Policy) -> [UUID: Set<UUID>] {
        policy.inAppSites.reduce(into: [:]) { $0[$1.app, default: []].formUnion($1.sites) }
    }

    /// The choice of a ruleset for some days, rulesets added, removed, renamed or moved to other days, and each one's
    /// rules.
    private static func ruleSetChanges(_ old: LegacyRuleSets, _ new: LegacyRuleSets) -> [PolicyEdit] {
        var edits: [PolicyEdit] = []
        if old.choice != new.choice { edits.append(.ruleSetChosen(new.choice)) }
        edits += changes(old.ruleSets, new.ruleSets, added: PolicyEdit.ruleSetAdded, removed: PolicyEdit.ruleSetRemoved,
                         changed: { $0.name == $1.name && $0.weekdays == $1.weekdays ? nil : .ruleSetChanged(from: $0, to: $1) })
        func rules(_ set: LegacyRuleSet) -> Policy {
            Policy(kidID: UUID(), downtime: set.downtime, limits: set.limits, blocked: set.blocked, breaks: set.breaks,
                   limitWarningPercents: set.limitWarningPercents)
        }
        let oldByID = Dictionary(old.ruleSets.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for set in new.ruleSets {
            // An added ruleset's rules are its edits too, as they were shown when it was added.
            let previous = oldByID[set.id] ?? LegacyRuleSet(id: set.id, name: set.name)
            edits += ruleChanges(rules(previous), rules(set)).map { .inRuleSet(set.name, $0) }
        }
        return edits
    }

    /// Downtime, limits, Blocked, limit warnings and breaks.
    private static func ruleChanges(_ old: Policy, _ new: Policy) -> [PolicyEdit] {
        var edits = changes(old.downtime, new.downtime, added: PolicyEdit.downtimeAdded,
                            removed: PolicyEdit.downtimeRemoved, changed: PolicyEdit.downtimeChanged)
        edits += changes(old.limits, new.limits, added: PolicyEdit.limitAdded, removed: PolicyEdit.limitRemoved,
                         changed: PolicyEdit.limitChanged)
        if old.blocked != new.blocked {
            edits.append(.blocked(added: new.blocked.subtracting(old.blocked), removed: old.blocked.subtracting(new.blocked)))
        }
        if Set(old.limitWarningPercents) != Set(new.limitWarningPercents) {
            edits.append(.limitWarnings(from: old.limitWarningPercents, to: new.limitWarningPercents))
        }
        let (oldBreaks, newBreaks) = (old.breaks ?? BreakRule(enabled: false), new.breaks ?? BreakRule(enabled: false))
        if (oldBreaks.enabled ? oldBreaks : nil) != (newBreaks.enabled ? newBreaks : nil) {
            edits.append(.breaks(from: oldBreaks, to: newBreaks))
        }
        return edits
    }

    /// Custom categories added, and each app or website that changed category. Apple's category items joining one
    /// (scanned ones matched later) aren't edits of the parents'.
    private static func categoryChanges(_ old: [ItemGroup], _ new: [ItemGroup]) -> [PolicyEdit] {
        let oldIDs = Set(old.map(\.id)), newIDs = Set(new.map(\.id))
        let added = new.filter { !oldIDs.contains($0.id) }.map(\.name).sorted()
        let removed = old.filter { !newIDs.contains($0.id) }.map(\.name).sorted()
        let oldByID = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let renames = new.compactMap { group -> PolicyEdit? in
            guard let was = oldByID[group.id], was.name != group.name else { return nil }
            return .categoryRenamed(from: was.name, to: group.name)
        }
        func homes(_ groups: [ItemGroup]) -> [UUID: UUID] {
            var homes: [UUID: UUID] = [:]
            for group in groups { for item in group.moved { homes[item] = group.id } }
            return homes
        }
        let (before, after) = (homes(old), homes(new))
        let moves = Set(before.keys).union(after.keys).filter { before[$0] != after[$0] }
            .sorted { $0.uuidString < $1.uuidString }
            .map { PolicyEdit.categoryMove(item: $0, from: before[$0], to: after[$0]) }
        return (added.isEmpty ? [] : [.categoriesAdded(added)]) + (removed.isEmpty ? [] : [.categoriesRemoved(removed)])
            + renames + moves
    }

    private static func changes<T: Identifiable & Equatable>(
        _ old: [T], _ new: [T], added: (T) -> PolicyEdit, removed: (T) -> PolicyEdit, changed: (T, T) -> PolicyEdit?
    ) -> [PolicyEdit] {
        let oldByID = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let newIDs = Set(new.map(\.id))
        return old.filter { !newIDs.contains($0.id) }.map(removed) + new.compactMap { value in
            guard let previous = oldByID[value.id] else { return added(value) }
            return previous == value ? nil : changed(previous, value)
        }
    }

    /// One line for the history, then lines of detail. `name` names an item (app, website or category) or a group.
    public func describe(calendar: Calendar = .current, name: (UUID) -> String) -> (title: String, details: [String]) {
        func names(_ ids: Set<UUID>) -> String { ids.map(name).sorted().joined(separator: ", ") }
        func listChange(_ added: Set<UUID>, _ removed: Set<UUID>) -> [String] {
            (added.isEmpty ? [] : ["Added \(names(added))"]) + (removed.isEmpty ? [] : ["Removed \(names(removed))"])
        }
        switch self {
        case let .enforcement(on):
            return (on ? "Turned enforcement on" : "Turned enforcement off", [])
        case let .downtimeAdded(window):
            return ("Added Downtime \u{201C}\(window.name)\u{201D}",
                    [window.schedule(calendar: calendar)] + (window.isWholePhone ? [] : ["Only \(names(window.items))"]))
        case let .downtimeRemoved(window):
            return ("Removed Downtime \u{201C}\(window.name)\u{201D}", [window.schedule(calendar: calendar)])
        case let .downtimeChanged(old, new):
            var details: [String] = []
            if old.name != new.name { details.append("Renamed from \u{201C}\(old.name)\u{201D}") }
            let (from, to) = (old.schedule(calendar: calendar), new.schedule(calendar: calendar))
            if from != to { details.append("\(from) → \(to)") }
            if old.isWholePhone != new.isWholePhone {
                details.append(new.isWholePhone ? "Now the whole phone" : "Now only \(names(new.items))")
            } else {
                details += listChange(new.items.subtracting(old.items), old.items.subtracting(new.items))
            }
            return ("Changed Downtime \u{201C}\(new.name)\u{201D}", details)
        case let .limitAdded(limit):
            var details = ["\(Self.minutes(limit.minutes)) a day" + (limit.enabled ? "" : ", off")]
            details += limit.weekdayMinutes.sorted { $0.key < $1.key }.map {
                "\(calendar.weekdaySymbols[$0.key - 1]): \(Self.minutes($0.value))"
            }
            if let goal = limit.goal { details.append("Goal " + Self.describe(goal)) }
            details.append(names(limit.items))
            return ("Added limit \u{201C}\(limit.name)\u{201D}", details)
        case let .limitRemoved(limit):
            return ("Removed limit \u{201C}\(limit.name)\u{201D}", ["\(Self.minutes(limit.minutes)) a day, \(names(limit.items))"])
        case let .limitChanged(old, new):
            var details: [String] = []
            if old.name != new.name { details.append("Renamed from \u{201C}\(old.name)\u{201D}") }
            if old.enabled != new.enabled { details.append(new.enabled ? "Turned on" : "Turned off") }
            if old.minutes != new.minutes { details.append("\(Self.minutes(old.minutes)) → \(Self.minutes(new.minutes)) a day") }
            for weekday in 1...7 where old.weekdayMinutes[weekday] != new.weekdayMinutes[weekday] {
                let (from, to) = (old.weekdayMinutes[weekday].map(Self.minutes) ?? "same",
                                  new.weekdayMinutes[weekday].map(Self.minutes) ?? "same")
                details.append("\(calendar.weekdaySymbols[weekday - 1]): \(from) → \(to)")
            }
            switch (old.goal, new.goal) {
            case let (nil, goal?): details.append("Added goal " + Self.describe(goal))
            case (_?, nil): details.append("Removed its goal")
            case let (from?, to?) where from != to:
                details.append(from.id != to.id ? "Started over with goal " + Self.describe(to)
                               : "Goal \(Self.describe(from)) → \(Self.describe(to))")
            default: break
            }
            details += listChange(new.items.subtracting(old.items), old.items.subtracting(new.items))
            return ("Changed limit \u{201C}\(new.name)\u{201D}", details)
        case let .groupAdded(group):
            return ("Added list \u{201C}\(group.name)\u{201D}", group.items.isEmpty ? [] : [names(group.items)])
        case let .groupRemoved(group):
            return ("Removed list \u{201C}\(group.name)\u{201D}", group.items.isEmpty ? [] : [names(group.items)])
        case let .groupChanged(old, new):
            var details: [String] = []
            if old.name != new.name { details.append("Renamed from \u{201C}\(old.name)\u{201D}") }
            details += listChange(new.items.subtracting(old.items), old.items.subtracting(new.items))
            return ("Changed list \u{201C}\(new.name)\u{201D}", details)
        case let .categoriesAdded(names):
            return (names.count == 1 ? "Added category \u{201C}\(names[0])\u{201D}" : "Set up categories",
                    names.count == 1 ? [] : [names.joined(separator: ", ")])
        case let .categoriesRemoved(names):
            return (names.count == 1 ? "Removed category \u{201C}\(names[0])\u{201D}" : "Removed categories",
                    names.count == 1 ? [] : [names.joined(separator: ", ")])
        case let .categoryRenamed(old, new):
            return ("Renamed category \u{201C}\(old)\u{201D} to \u{201C}\(new)\u{201D}", [])
        case let .categoryMove(item, from, to):
            let home = "Apple's category"
            return ("Moved \(name(item)) to \(to.map(name) ?? home)", ["From \(from.map(name) ?? home)"])
        case let .breaks(old, new):
            func rule(_ rule: BreakRule?) -> String {
                guard let rule, rule.enabled else { return "Off" }
                return "\(Self.minutes(rule.breakMinutes)) after \(Self.minutes(rule.useMinutes)) of use"
            }
            guard let new, new.enabled else { return ("Turned breaks off", ["Was \(rule(old))"]) }
            return (old?.enabled == true ? "Changed breaks" : "Turned breaks on",
                    [rule(new)] + (old?.enabled == true ? ["Was \(rule(old))"] : []))
        case let .selfApproval(old, new):
            func rule(_ rule: SelfApprovalRule) -> String {
                guard rule.enabled else { return "Off" }
                return rule.waitMinutes > 0 ? "After \(Self.minutes(rule.waitMinutes)) with no answer" : "At once"
            }
            guard new.enabled else { return ("Turned self-approval off", ["Was \(rule(old))"]) }
            return (old.enabled ? "Changed self-approval" : "Turned self-approval on",
                    [rule(new)] + (old.enabled ? ["Was \(rule(old))"] : []))
        case let .limitWarnings(old, new):
            func warnings(_ percents: [Int]) -> String {
                percents.isEmpty ? "None" : percents.sorted().map { "\($0)%" }.joined(separator: ", ")
            }
            return ("Changed limit warnings", [warnings(new)] + (old.isEmpty ? [] : ["Was \(warnings(old))"]))
        case let .alwaysAllowed(added, removed):
            return ("Changed Always Allowed", listChange(added, removed))
        case let .uncounted(added, removed):
            return ("Changed Uncounted", listChange(added, removed))
        case let .blocked(added, removed):
            return ("Changed Blocked", listChange(added, removed))
        case let .inAppSites(app, added, removed):
            return ("Changed websites inside \(name(app))", listChange(added, removed))
        case let .restriction(name, from, to):
            return ("\(name): \(to)", ["Was \(from)"])
        case let .websites(list, added, removed):
            return ("Changed \(list)", (added.isEmpty ? [] : ["Added \(added.joined(separator: ", "))"])
                + (removed.isEmpty ? [] : ["Removed \(removed.joined(separator: ", "))"]))
        case let .modeAdded(mode):
            return ("Added scheduled policy \u{201C}\(mode.name)\u{201D}", Self.modeDetails(mode, calendar: calendar, name: name))
        case let .modeRemoved(mode):
            return ("Removed scheduled policy \u{201C}\(mode.name)\u{201D}", [mode.timesText(calendar: calendar)])
        case let .modeChanged(old, new):
            var details: [String] = []
            if old.name != new.name { details.append("Renamed from \u{201C}\(old.name)\u{201D}") }
            let (from, to) = (old.timesText(calendar: calendar), new.timesText(calendar: calendar))
            if from != to { details.append("\(from) → \(to)") }
            if old.geofence != new.geofence {
                let (from, to) = (old.geofence.map { $0.text(name: name($0.place)) } ?? "anywhere",
                                  new.geofence.map { $0.text(name: name($0.place)) } ?? "anywhere")
                details.append("\(from.capitalizedFirst) → \(to)")
            }
            if old.policy != new.policy {
                details.append("Policy: \(old.policy.map(name) ?? "none") → \(new.policy.map(name) ?? "none")")
            }
            return ("Changed scheduled policy \u{201C}\(new.name)\u{201D}", details)
        case let .modesReordered(names):
            return ("Reordered scheduled policies", [names.joined(separator: ", ")])
        case let .defaultPolicy(from, to):
            return ("Changed the default policy", ["\(from.map(name) ?? "None") → \(to.map(name) ?? "none")"])
        case let .override(from, to):
            return Self.describeOverride(from: from, to: to, calendar: calendar, name: name)
        case let .ruleSetsSetUp(names):
            return ("Set up rulesets", [names.joined(separator: ", ")])
        case let .ruleSetAdded(set):
            return ("Added ruleset \u{201C}\(set.name)\u{201D}", [set.days(calendar: calendar)])
        case let .ruleSetRemoved(set):
            return ("Removed ruleset \u{201C}\(set.name)\u{201D}", [set.days(calendar: calendar)])
        case let .ruleSetChanged(old, new):
            var details: [String] = []
            if old.name != new.name { details.append("Renamed from \u{201C}\(old.name)\u{201D}") }
            if old.weekdays != new.weekdays { details.append("\(old.days(calendar: calendar)) → \(new.days(calendar: calendar))") }
            return ("Changed ruleset \u{201C}\(new.name)\u{201D}", details)
        case let .inRuleSet(ruleSet, edit):
            let inner = edit.describe(calendar: calendar, name: name)
            return ("\(ruleSet): \(inner.title)", inner.details)
        case let .ruleSetChosen(choice):
            guard let choice else { return ("Back to each day's own ruleset", []) }
            return ("Switched to \u{201C}\(choice.name)\u{201D}", [choice.span(calendar: calendar)])
        }
    }

    /// "Applied “Homework” in place of the schedule", "Changed when “Homework” ends" or "Ended “Homework”".
    private static func describeOverride(from: PolicyOverride?, to: PolicyOverride?, calendar: Calendar,
                                         name: (UUID) -> String) -> (title: String, details: [String]) {
        func until(_ override: PolicyOverride) -> String {
            override.untilText(now: override.start, calendar: calendar).capitalizedFirst
        }
        switch (from, to) {
        // The same policy again while it was still on; after it ended (it stays in the schedule), applied anew.
        case let (from?, to?) where from.policy == to.policy && from.isInEffect(at: to.start):
            return ("Changed when \u{201C}\(name(to.policy))\u{201D} ends", ["\(until(from)) → \(to.untilText(now: to.start, calendar: calendar))"])
        case let (_, to?):
            return ("Applied \u{201C}\(name(to.policy))\u{201D} in place of the schedule",
                    [until(to)] + (from.flatMap { $0.isInEffect(at: to.start) ? ["Instead of \u{201C}\(name($0.policy))\u{201D}"] : nil } ?? []))
        case let (from?, nil):
            return ("Ended \u{201C}\(name(from.policy))\u{201D}", ["Back to the schedule"])
        case (nil, nil):
            return ("Changed nothing", [])
        }
    }

    private static func modeDetails(_ mode: ScheduleMode, calendar: Calendar, name: (UUID) -> String) -> [String] {
        [mode.timesText(calendar: calendar)] + (mode.geofence.map { [$0.text(name: name($0.place)).capitalizedFirst] } ?? [])
            + (mode.policy.map { ["Policy: \(name($0))"] } ?? [])
    }

    /// "30 min (−10 min when missed, +5 min when met)".
    static func describe(_ goal: LimitGoal) -> String {
        "\(minutes(goal.minutes)) (−\(minutes(goal.failDecrement)) when missed, +\(minutes(goal.successIncrement)) when met)"
    }

    static func minutes(_ minutes: Int) -> String {
        minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
    }
}

extension DowntimeWindow {
    /// "21:30–7:00, every day" or "8:00–15:00, Mon Tue Wed".
    public func schedule(calendar: Calendar = .current) -> String {
        let days = weekdays.isEmpty || weekdays.count == 7 ? "every day"
            : weekdays.sorted().map { calendar.shortWeekdaySymbols[$0 - 1] }.joined(separator: " ")
        return "\(RuleCondition.clock(startMinute))–\(RuleCondition.clock(endMinute)), \(days)"
    }
}

extension Restrictions {
    /// Apple's rating values (see `Restrictions`) and their names.
    public static let appRatings = [(100, "4+"), (200, "9+"), (300, "12+"), (600, "17+")]
    public static let movieRatings = [(100, "G"), (200, "PG"), (300, "PG-13"), (400, "R")]
    public static let tvRatings = [(100, "TV-Y"), (200, "TV-Y7"), (300, "TV-G"), (400, "TV-PG"), (500, "TV-14")]

    /// Each setting as the Content & Privacy screen names it, with its value as shown. The web filter's lists are
    /// compared apart (`WebFilter.lists`).
    static var settings: [(name: String, value: (Restrictions) -> String)] {
        func toggle(_ name: String, _ keyPath: KeyPath<Restrictions, Bool>) -> (name: String, value: (Restrictions) -> String) {
            (name, { $0[keyPath: keyPath] ? "On" : "Off" })
        }
        func rating(_ name: String, _ keyPath: KeyPath<Restrictions, Int?>, _ names: [(Int, String)])
            -> (name: String, value: (Restrictions) -> String) {
            (name, { restrictions in
                restrictions[keyPath: keyPath].map { value in names.first { $0.0 == value }?.1 ?? "\(value)" } ?? "All"
            })
        }
        return [
            toggle("Block installing apps", \.denyAppInstallation),
            toggle("Block deleting apps", \.denyAppRemoval),
            toggle("Block in-app purchases", \.denyInAppPurchases),
            toggle("Always require password", \.requirePasswordForPurchases),
            rating("Apps up to", \.maximumAppRating, appRatings),
            toggle("Block explicit music, podcasts and books", \.denyExplicitContent),
            rating("Movies up to", \.maximumMovieRating, movieRatings),
            rating("TV shows up to", \.maximumTVShowRating, tvRatings),
            toggle("Block sexual content in books", \.denyBookstoreErotica),
            toggle("Block Apple Music", \.denyMusicService),
            ("Websites", { $0.webFilter.modeTitle }),
            toggle("Block Safari AutoFill", \.denySafariAutoFill),
            toggle("Block Siri", \.denySiri),
            toggle("Block multiplayer games", \.denyMultiplayerGaming),
            toggle("Block adding Game Center friends", \.denyAddingFriends),
            toggle("Lock accounts", \.lockAccounts),
            toggle("Lock passcode", \.lockPasscode),
            toggle("Lock cellular data per app", \.lockAppCellularData),
            toggle("Lock cellular plan", \.lockCellularPlan),
            toggle("Lock eSIM", \.lockESIM),
            toggle("Require automatic date and time", \.requireAutomaticDateAndTime),
        ]
    }
}

extension WebFilter {
    public var modeTitle: String {
        switch self {
        case .unrestricted: "Unrestricted"
        case .limitAdult: "Limit adult websites"
        case .allowedOnly: "Allowed websites only"
        }
    }

    static let listNames = ["websites always allowed", "websites never allowed", "allowed websites"]

    /// Domain lists by name, in `listNames`.
    var lists: [String: [String]] {
        switch self {
        case .unrestricted: [:]
        case let .limitAdult(allowed, blocked): [Self.listNames[0]: allowed, Self.listNames[1]: blocked]
        case let .allowedOnly(allowed): [Self.listNames[2]: allowed]
        }
    }
}

extension String {
    /// "at Home" → "At Home".
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
