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

    /// The mode the kid is in now, by the schedule in force; nil for a kid with no modes.
    func modeNow(kid: UUID, now: Date = Date()) -> ModeNow? {
        let schedule = data.policy(for: kid, now: now).schedule
        guard !schedule.modes.isEmpty else { return nil }
        return schedule.now(at: now, location: knownLocation(kid: kid, now: now), places: data.places)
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
