import Foundation

/// A parent's save made for some days only (PLAN.md §15.10): the policy before and after it, and when it changes back.
/// Kept in the policy it changed (`Policy.temporary`), so the kid's phone changes back by itself, offline too, at its
/// first wake after `until`, which is a midnight (the wake alarm restarts then). Only what the save changed goes back,
/// and only where no later save changed it again (`Policy.reverting`).
public struct TemporaryChange: Codable, Sendable, Hashable, Identifiable {
    /// The `PolicyChange` that made it.
    public var id: UUID
    public var until: Date
    /// Both without temporary changes of their own.
    public var before: Policy
    public var after: Policy

    public init(id: UUID, until: Date, before: Policy, after: Policy) {
        self.id = id
        self.until = until
        self.before = before
        self.after = after
        self.before.temporary = []
        self.after.temporary = []
    }

    /// The midnight that ends a change for `days` days: 1 is the rest of today.
    public static func until(days: Int, from now: Date, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .day, value: max(days, 1), to: calendar.startOfDay(for: now))!
    }
}

/// One temporary change changing back, with the policy just before and after.
public struct PolicyRevertStep: Sendable, Hashable {
    public var change: TemporaryChange
    public var before: Policy
    public var after: Policy

    public var edits: [PolicyEdit] { PolicyEdit.between(before, after) }
}

extension Policy {
    /// The policy in force at `date`: the temporary changes that ended by then changed back, and dropped.
    public func current(at date: Date, calendar: Calendar = .current) -> Policy {
        temporary.contains(where: { $0.until <= date }) ? reverts(through: date).last!.after : self
    }

    /// Each temporary change that ends by `date`, in the order they change back: earliest end first, and of those
    /// ending together the one saved last first, so stacked changes unwind.
    public func reverts(through date: Date) -> [PolicyRevertStep] {
        let due = temporary.enumerated().filter { $0.element.until <= date }
            .sorted { ($0.element.until, -$0.offset) < ($1.element.until, -$1.offset) }.map(\.element)
        var policy = self
        return due.map { change in
            let before = policy
            policy = policy.reverting(change)
            policy.temporary.removeAll { $0.id == change.id }
            return PolicyRevertStep(change: change, before: before, after: policy)
        }
    }

    /// Drops temporary changes that would change nothing back: everything they changed was changed again since.
    public mutating func dropSpentTemporaryChanges() {
        let spent = Set(reverts(through: .distantFuture).filter(\.edits.isEmpty).map(\.change.id))
        temporary.removeAll { spent.contains($0.id) }
    }

    /// The policy with `change` undone where it still holds: what it added goes, what it removed comes back and what it
    /// changed goes back, field by field. What a later save changed again stays. `temporary` is left as it is.
    public func reverting(_ change: TemporaryChange) -> Policy {
        replaying(from: change.after, to: change.before, onlyWhereUnchanged: true)
    }

    /// The edit from `from` to `to`, made again on this policy field by field: what it added comes, what it removed
    /// goes and what it changed takes its new value. With `onlyWhereUnchanged`, only where this policy still has
    /// `from`'s value (a revert: a later save wins); without, wherever the edit changed it (a merge: the edit wins).
    /// `temporary` is left as it is.
    func replaying(from: Policy, to: Policy, onlyWhereUnchanged: Bool) -> Policy {
        let (old, new, only) = (from, to, onlyWhereUnchanged)
        var policy = self
        replayValue(&policy, \.enabled, old, new, only)
        policy.downtime = replayElements(downtime, old.downtime, new.downtime, only, fields: replayWindow)
        policy.limits = replayElements(limits, old.limits, new.limits, only, fields: replayLimit)
        replaySet(&policy.blocked, old.blocked, new.blocked)
        policy.groups = replayElements(groups, old.groups, new.groups, only) { group, old, new, only in
            replayValue(&group, \.name, old, new, only)
            replayValue(&group, \.isOwn, old, new, only)
            replaySet(&group.items, old.items, new.items)
            replaySet(&group.moved, old.moved, new.moved)
        }
        replaySet(&policy.alwaysAllowed, old.alwaysAllowed, new.alwaysAllowed)
        // What Always Allowed no longer holds can't come back as Uncounted.
        replaySet(&policy.uncounted, old.uncounted, new.uncounted)
        policy.uncounted.formIntersection(policy.alwaysAllowed)
        policy.inAppSites = replayElements(inAppSites, old.inAppSites, new.inAppSites, only) { entry, old, new, only in
            replayValue(&entry, \.app, old, new, only)
            replaySet(&entry.sites, old.sites, new.sites)
        }
        replayValue(&policy, \.breaks, old, new, only)
        replayValue(&policy, \.limitWarningPercents, old, new, only)
        replayValue(&policy, \.selfApproval, old, new, only)
        for field in Restrictions.fields { field(&policy.restrictions, old.restrictions, new.restrictions, only) }
        policy.schedule.modes = replayElements(schedule.modes, old.schedule.modes, new.schedule.modes, only) {
            mode, old, new, only in
            replayValue(&mode, \.name, old, new, only)
            replayValue(&mode, \.times, old, new, only)
            replayValue(&mode, \.geofence, old, new, only)
            replayValue(&mode, \.policy, old, new, only)
        }
        replayValue(&policy, \.schedule.defaultPolicy, old, new, only)
        replayValue(&policy, \.schedule.override, old, new, only)
        // The order is the modes' priority: a reorder replays too, unless (reverting) the order was changed again since.
        let (oldIDs, newIDs) = (old.schedule.modes.map(\.id), new.schedule.modes.map(\.id))
        let kept = Set(oldIDs).intersection(newIDs)
        if oldIDs.filter(kept.contains) != newIDs.filter(kept.contains),
           !only || schedule.modes.map(\.id).filter(kept.contains) == oldIDs.filter(kept.contains) {
            let rank = Dictionary(newIDs.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
            var ranked = policy.schedule.modes.filter { rank[$0.id] != nil }.sorted { rank[$0.id]! < rank[$1.id]! }[...]
            // Modes `new` doesn't have keep their places; the ranked ones fill the others, in `new`'s order.
            policy.schedule.modes = policy.schedule.modes.map { rank[$0.id] == nil ? $0 : ranked.popFirst() ?? $0 }
        }
        return policy
    }
}

extension Restrictions {
    /// Each setting, replayed from `old` to `new` (`replayValue`).
    static var fields: [(inout Restrictions, Restrictions, Restrictions, Bool) -> Void] {
        func field<V: Equatable>(_ keyPath: WritableKeyPath<Restrictions, V>)
            -> (inout Restrictions, Restrictions, Restrictions, Bool) -> Void {
            { value, old, new, only in replayValue(&value, keyPath, old, new, only) }
        }
        return [
            field(\.denyAppInstallation), field(\.denyAppRemoval), field(\.denyInAppPurchases),
            field(\.requirePasswordForPurchases), field(\.maximumAppRating), field(\.denyExplicitContent),
            field(\.maximumMovieRating), field(\.maximumTVShowRating), field(\.denyBookstoreErotica),
            field(\.denyMusicService), field(\.webFilter), field(\.denySiri), field(\.denyMultiplayerGaming),
            field(\.denyAddingFriends), field(\.lockAccounts), field(\.lockPasscode), field(\.lockAppCellularData),
            field(\.lockCellularPlan), field(\.lockESIM), field(\.requireAutomaticDateAndTime),
            field(\.denySafariAutoFill),
        ]
    }
}

private func replayWindow(_ window: inout DowntimeWindow, _ old: DowntimeWindow, _ new: DowntimeWindow, _ only: Bool) {
    replayValue(&window, \.name, old, new, only)
    replayValue(&window, \.startMinute, old, new, only)
    replayValue(&window, \.endMinute, old, new, only)
    replayValue(&window, \.weekdays, old, new, only)
    replaySet(&window.items, old.items, new.items)
}

private func replayLimit(_ limit: inout AppLimit, _ old: AppLimit, _ new: AppLimit, _ only: Bool) {
    replayValue(&limit, \.name, old, new, only)
    replayValue(&limit, \.allApps, old, new, only)
    replayValue(&limit, \.minutes, old, new, only)
    replayValue(&limit, \.weekdayMinutes, old, new, only)
    replayValue(&limit, \.enabled, old, new, only)
    replayValue(&limit, \.goal, old, new, only)
    replaySet(&limit.items, old.items, new.items)
}

/// The edit's new value where it changed one; with `onlyWhereUnchanged`, only where `value` still has the old one.
private func replayValue<T, V: Equatable>(_ value: inout T, _ keyPath: WritableKeyPath<T, V>, _ old: T, _ new: T,
                                          _ onlyWhereUnchanged: Bool) {
    guard old[keyPath: keyPath] != new[keyPath: keyPath],
          !onlyWhereUnchanged || value[keyPath: keyPath] == old[keyPath: keyPath] else { return }
    value[keyPath: keyPath] = new[keyPath: keyPath]
}

/// Members the edit removed go (if still there); members it added come.
private func replaySet<E>(_ set: inout Set<E>, _ old: Set<E>, _ new: Set<E>) {
    set.subtract(old.subtracting(new))
    set.formUnion(new.subtracting(old))
}

/// Windows, limits, rulesets, groups or apps with their own websites by id: one the edit removed goes (with `onlyWhereUnchanged`, unless changed
/// since), one it added comes where it was unless already there, and one it changed is replayed field by field
/// (`fields`). One deleted since stays deleted; one added since stays.
private func replayElements<T: Identifiable & Equatable>(_ current: [T], _ old: [T], _ new: [T], _ onlyWhereUnchanged: Bool,
                                                       fields: (inout T, T, T, Bool) -> Void) -> [T] {
    let oldByID = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    let newByID = Dictionary(new.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    var result: [T] = current.compactMap { value in
        guard let previous = oldByID[value.id] else { return value }
        guard let changed = newByID[value.id] else { return onlyWhereUnchanged && value != previous ? value : nil }
        var value = value
        fields(&value, previous, changed, onlyWhereUnchanged)
        return value
    }
    for (index, value) in new.enumerated() where oldByID[value.id] == nil && !result.contains(where: { $0.id == value.id }) {
        result.insert(value, at: min(index, result.count))
    }
    return result
}

/// A temporary save's change back, in a kid's change history: past, or still to come.
public struct PolicyRevert: Sendable, Hashable, Identifiable {
    /// The temporary save.
    public var change: PolicyChange
    public var at: Date
    public var edits: [PolicyEdit]

    public var id: UUID { Replay.stableUUID("policy-revert", change.id.uuidString) }

    /// Each temporary save's change back, worked out from the policy saved last before it ends (`current` for one
    /// still to come), as the kid's phone does it. None for one that a later save left nothing to change back.
    public static func all(changes: [PolicyChange], current: Policy?) -> [PolicyRevert] {
        let sorted = changes.sorted { $0.at < $1.at }
        return sorted.compactMap { change in
            guard let until = change.until else { return nil }
            let saved = current.flatMap { $0.updatedAt < until ? $0 : nil } ?? sorted.last(where: { $0.at < until })?.after
            guard let step = saved?.reverts(through: until).first(where: { $0.change.id == change.id }) else { return nil }
            let edits = step.edits
            return edits.isEmpty ? nil : PolicyRevert(change: change, at: until, edits: edits)
        }
    }
}
