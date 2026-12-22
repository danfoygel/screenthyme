import Foundation
import ThymeCore

/// Kids' modes on parents' phones (PLAN.md "Schedule and modes"): which one each kid is in now, by the clock and where
/// the kid's phone is.
extension AppModel {
    /// Where the kid's phone is now, from its geofence crossings and visits of the last week; nil while it's on the move
    /// or said nothing.
    func knownLocation(kid: UUID, now: Date = Date()) -> KnownLocation? {
        let today = DayKey(now)
        let events = data.placeEvents(kid: kid, from: today.adding(days: -LocationDay.lookbackDays), through: today)
        return KnownLocation.latest(events: events, places: data.places, now: now)
    }

    /// The mode the kid is in now, by the schedule in force (or a parent's override); nil for a kid with no modes and
    /// no override.
    func modeNow(kid: UUID, now: Date = Date()) -> ModeNow? {
        let schedule = data.policy(for: kid, now: now).schedule
        let policies = data.familyPolicies.all
        guard !schedule.modes.isEmpty || schedule.override(at: now, policies: policies) != nil else { return nil }
        return schedule.now(at: now, location: knownLocation(kid: kid, now: now), places: data.places, policies: policies)
    }

    /// Whether each of `slots` (a day's, from `schedule`) applied, up to now, by where the kid's phone was
    /// (`Schedule.application`).
    func applications(of slots: [ScheduledMode], schedule: Schedule, kid: UUID,
                      now: Date = Date()) -> [ScheduledMode: SlotApplication] {
        let started = slots.filter { $0.start < now }
        guard let first = started.map(\.start).min(), let last = started.map({ min($0.end, now) }).max() else { return [:] }
        let events = data.placeEvents(kid: kid, from: DayKey(first).adding(days: -LocationDay.lookbackDays),
                                      through: DayKey(last))
        let policies = data.familyPolicies.all
        let overrides = data.heldOverrides(kid: kid, from: first, through: last)
        var result: [ScheduledMode: SlotApplication] = [:]
        for slot in started {
            result[slot] = schedule.application(of: slot, events: events, places: data.places, policies: policies,
                                                overrides: overrides, now: now)
        }
        return result
    }

    /// A family policy's name, for a mode; a deleted one says so.
    func familyPolicyName(_ id: UUID) -> String {
        guard let policy = data.familyPolicies.all[id] else { return "A removed policy" }
        return policy.isDeleted ? "\(policy.name) (deleted)" : policy.name
    }

    /// Where a kid's schedule uses a family policy: its Default (`mode` nil) or one of its modes.
    struct FamilyPolicyUse: Identifiable {
        let kid: Kid
        let mode: ScheduleMode?
        var id: String { "\(kid.id)/\(mode?.id.uuidString ?? "default")" }
        var name: String { mode?.name ?? Schedule.defaultModeName }
    }

    /// The kids' schedules that use a family policy: kids by name, each kid's Default first, then its modes in their
    /// order.
    func uses(of policy: UUID) -> [FamilyPolicyUse] {
        data.kids.values
            .sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
            .flatMap { kid in
                let schedule = data.policy(for: kid.id).schedule
                return (schedule.defaultPolicy == policy ? [FamilyPolicyUse(kid: kid, mode: nil)] : [])
                    + schedule.modes.filter { $0.policy == policy }.map { FamilyPolicyUse(kid: kid, mode: $0) }
            }
    }

    /// A family place's name, for a mode's geofence.
    func placeName(_ id: UUID) -> String {
        data.places.first { $0.id == id }?.name ?? "a removed place"
    }
}

extension FamilyData {
    /// The override the kid's policy held from `first` on, and after each save until `last`: a save that ended or
    /// replaced one leaves the policy with no trace of it.
    func heldOverrides(kid: UUID, from first: Date, through last: Date) -> [HeldOverride] {
        // Saves and temporary changes changing back (answers to requests change no override, so add nothing).
        let saves = Set(policyHistory(for: kid).map(\.at)).filter { $0 > first && $0 <= last }.sorted()
        return ([first] + saves).map { HeldOverride(from: $0, override: storedPolicy(for: kid, at: $0)?.schedule.override) }
    }

    /// The family policy in effect for a kid at `now`, worked out from what has synced as the kid's phone works it out
    /// (`Enforcer.modeNow`): the mode's (or Default's) by the schedule and where the phone was. Nil for none, or while
    /// the kid's policy is off.
    func policyInEffect(kid: UUID, policy: Policy, now: Date = Date()) -> PolicyInEffect? {
        guard policy.enabled else { return nil }
        let schedule = policy.schedule
        var location: KnownLocation?
        if schedule.modes.contains(where: { $0.geofence != nil }) {
            let today = DayKey(now)
            let events = placeEvents(kid: kid, from: today.adding(days: -LocationDay.lookbackDays), through: today)
            location = KnownLocation.latest(events: events, places: places, now: now)
        }
        let mode = schedule.now(at: now, location: location, places: places, policies: familyPolicies.all)
        guard let family = mode.familyPolicy(policies: familyPolicies.all) else { return nil }
        return PolicyInEffect(policy: family, mode: mode.name, until: schedule.nextChange(after: now, now: mode))
    }
}
