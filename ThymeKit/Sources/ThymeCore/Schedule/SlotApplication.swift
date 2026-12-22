import Foundation

/// Whether one of a day's scheduled times of a mode (a slot, `Schedule.slots`) actually applied: when the kid was in
/// it, and if never, why. Parents see it on a kid's day page, beside each slot with a geofence. Worked out as the kid's
/// phone works out the mode in effect (`Schedule.now`), at every moment of the slot up to now, with where the phone was
/// then as `KnownLocation.latest` would have said (its stays, each still counting for `KnownLocation.recent` after it
/// ends). The stays are built with what's known now, so a crossing iOS reported late counts where it happened.
public struct SlotApplication: Sendable, Hashable {
    public enum Verdict: Sendable, Hashable {
        /// The slot hasn't begun.
        case notStarted
        /// In effect for all of it (so far).
        case applied
        /// In effect for some of it: `applied` says when.
        case partly
        /// Never in effect (so far), mostly for this reason.
        case didNotApply(Reason)
        /// Never in effect (so far), and where the phone was wasn't known at any moment of it: no geofence could hold
        /// it.
        case locationUnknown
    }

    public enum Reason: Sendable, Hashable {
        /// The phone was somewhere else than the mode's geofence.
        case elsewhere
        /// A mode above it in the schedule was in effect.
        case outranked(ScheduleMode)
        /// A parent's override was in effect, in place of the schedule.
        case overridden(PolicyOverride)
    }

    public var verdict: Verdict
    /// When it was in effect, in order, within the slot and up to now.
    public var applied: [DateInterval]
    /// The slot hasn't ended: the verdict is so far.
    public var isOngoing: Bool
    /// What it covers ends here: the slot's end, or now while it's going on.
    public var until: Date

    public init(verdict: Verdict, applied: [DateInterval] = [], isOngoing: Bool = false, until: Date) {
        self.verdict = verdict
        self.applied = applied
        self.isOngoing = isOngoing
        self.until = until
    }

    /// Less than this in effect, or out of it, is a crossing's seconds, not a part of the slot: a fence entered a few
    /// seconds after the slot began still counts as all of it.
    public static let tolerance: TimeInterval = 60
}

/// The override (`Schedule.override`) a kid's policy held from `from` on, until the next one: from its saves, since a
/// later save that ends or replaces an override leaves no trace of it in the policy.
public struct HeldOverride: Sendable, Hashable {
    public var from: Date
    public var override: PolicyOverride?

    public init(from: Date, override: PolicyOverride?) {
        self.from = from
        self.override = override
    }
}

extension Schedule {
    /// Whether `slot` (one of `slots(on:)`) applied, up to `now`, from the kid's geofence crossings and visits
    /// (`events`, from `LocationDay.lookbackDays` before the slot's day through its end) and the family's places and
    /// policies. `overrides`, in order, says which override the policy held when (from its history); without it, or
    /// before its first, the schedule's own `override`.
    public func application(of slot: ScheduledMode, events: [PlaceEvent], places: [Place],
                            policies: [UUID: FamilyPolicy], overrides: [HeldOverride] = [], now: Date,
                            calendar: Calendar = .current) -> SlotApplication {
        let end = min(slot.end, now)
        let isOngoing = now < slot.end
        guard end > slot.start else { return SlotApplication(verdict: .notStarted, isOngoing: isOngoing, until: end) }
        let locations = LocationHistory(events: events, places: places, now: end)

        // The moments anything can change: a stay's start, end and end of grace, a mode's start or end, an override's.
        var points: Set<Date> = [slot.start, end]
        for stay in locations.stays { points.formUnion([stay.start, stay.end, stay.end + KnownLocation.recent]) }
        var day = calendar.startOfDay(for: slot.start)
        while day < end {
            for other in slots(on: day, calendar: calendar) { points.formUnion([other.start, other.end]) }
            day = calendar.date(byAdding: .day, value: 1, to: day)!
        }
        for held in [HeldOverride(from: .distantPast, override: override)] + overrides {
            points.insert(held.from)
            if let override = held.override { points.formUnion([override.start, override.end].compactMap { $0 }) }
        }
        let sorted = points.filter { $0 >= slot.start && $0 <= end }.sorted()

        // Each piece between two moments is one state throughout: its middle says which.
        var pieces: [(interval: DateInterval, state: SlotMoment)] = []
        for (from, to) in zip(sorted, sorted.dropFirst()) {
            let state = moment(of: slot, at: from + to.timeIntervalSince(from) / 2, locations: locations, places: places,
                               policies: policies, overrides: overrides, calendar: calendar)
            if let last = pieces.last, last.state == state, last.interval.end == from {
                pieces[pieces.count - 1].interval = DateInterval(start: last.interval.start, end: to)
            } else {
                pieces.append((DateInterval(start: from, end: to), state))
            }
        }

        let applied = pieces.filter { $0.state == .inEffect }.map(\.interval)
        let appliedTime = applied.map(\.duration).reduce(0, +)
        let total = end.timeIntervalSince(slot.start)
        if appliedTime > 0, total - appliedTime < SlotApplication.tolerance {
            return SlotApplication(verdict: .applied, applied: applied, isOngoing: isOngoing, until: end)
        }
        if appliedTime >= SlotApplication.tolerance {
            return SlotApplication(verdict: .partly, applied: applied, isOngoing: isOngoing, until: end)
        }
        // Never in effect: the reason with the most time, where the phone's whereabouts were known.
        var reasons: [SlotApplication.Reason: TimeInterval] = [:]
        for piece in pieces {
            let reason: SlotApplication.Reason? = switch piece.state {
            case .elsewhere: .elsewhere
            case let .outranked(mode): .outranked(mode)
            case let .overridden(override): .overridden(override)
            case .inEffect, .unknown: nil
            }
            if let reason { reasons[reason, default: 0] += piece.interval.duration }
        }
        guard let reason = reasons.max(by: { $0.value < $1.value })?.key else {
            return SlotApplication(verdict: .locationUnknown, isOngoing: isOngoing, until: end)
        }
        return SlotApplication(verdict: .didNotApply(reason), isOngoing: isOngoing, until: end)
    }

    /// Where `slot`'s mode stood at `date`, as `now` worked it out then.
    private func moment(of slot: ScheduledMode, at date: Date, locations: LocationHistory, places: [Place],
                        policies: [UUID: FamilyPolicy], overrides: [HeldOverride], calendar: Calendar) -> SlotMoment {
        var schedule = self
        schedule.override = overrides.last(where: { $0.from <= date }).map(\.override) ?? override
        // An override counts only from when it was applied: before that the schedule ran.
        if let held = schedule.override, held.start > date { schedule.override = nil }
        let now = schedule.now(at: date, location: locations.location(at: date), places: places, policies: policies,
                               calendar: calendar)
        if let override = now.override { return .overridden(override) }
        if now.inEffect?.mode.id == slot.mode.id { return .inEffect }
        if let elsewhere = now.elsewhere.first(where: { $0.scheduled.mode.id == slot.mode.id }) {
            return elsewhere.locationUnknown ? .unknown : .elsewhere
        }
        if let other = now.inEffect { return .outranked(other.mode) }
        // Not scheduled then: only a slot's own edges, never a piece's middle.
        return .elsewhere
    }
}

/// Where a slot's mode stood at one moment.
private enum SlotMoment: Hashable {
    case inEffect
    case elsewhere
    case unknown
    case outranked(ScheduleMode)
    case overridden(PolicyOverride)
}

/// Where the phone was at each moment, as `KnownLocation.latest` would have said at that moment: the stay going on
/// then, or one that ended no more than `KnownLocation.recent` before.
private struct LocationHistory {
    let stays: [PlaceStay]
    private let visits: [PlaceEvent]
    private let places: [Place]
    private let now: Date

    init(events: [PlaceEvent], places: [Place], now: Date) {
        stays = PlaceStays.build(events, places: places, now: now)
        visits = PlaceStays.visits(events)
        self.places = places
        self.now = now
    }

    func location(at date: Date) -> KnownLocation? {
        guard let stay = stays.last(where: { $0.start <= date }),
              date < stay.end || date.timeIntervalSince(stay.end) <= KnownLocation.recent else { return nil }
        return KnownLocation(stay: stay, at: min(date, stay.end), visits: visits, places: places, now: now)
    }
}
