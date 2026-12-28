import Foundation

/// A stretch of a day and what applied then, for the Policy band of a kid's page (PLAN.md "A kid's page").
public struct PolicyStretch: Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        /// No scheduled policy, override or Downtime.
        case standard
        /// A scheduled policy, and the family policy it uses.
        case scheduled(mode: UUID, policy: UUID?)
        /// A policy a parent applied.
        case override(policy: UUID)
        /// The whole phone's Downtime.
        case downtime
    }

    public var kind: Kind
    public var name: String
    public var interval: DateInterval

    public init(kind: Kind, name: String, interval: DateInterval) {
        self.kind = kind
        self.name = name
        self.interval = interval
    }
}

extension Schedule {
    /// What applied through `day`, in order and without gaps: up to `now` what did (`applications`, for every slot that
    /// has started), after it what's scheduled. Where the phone will be isn't known, so a scheduled policy yet to start
    /// is drawn as if it will be there, as `UpNext` has it.
    /// - Parameters:
    ///   - overrides: which override the policy held when, in order (`FamilyData.heldOverrides`).
    ///   - downtime: the policy's windows; those for only some apps are left out.
    public func band(day: DateInterval, applications: [ScheduledMode: SlotApplication], overrides: [HeldOverride],
                     policies: [UUID: FamilyPolicy], downtime: [DowntimeWindow], now: Date,
                     calendar: Calendar = .current) -> [PolicyStretch] {
        var band = [PolicyStretch(kind: .standard, name: Self.defaultModeName, interval: day)]
        // Later ones cover earlier ones, so the schedule's top mode goes last.
        let slots = slots(on: day.start, calendar: calendar)
        for mode in modes.reversed() {
            for slot in slots where slot.mode.id == mode.id {
                for interval in Self.applied(slot, applications[slot], now: now) {
                    band.paint(.scheduled(mode: mode.id, policy: mode.policy), mode.name, interval)
                }
            }
        }
        for (index, held) in overrides.enumerated() {
            guard let override = held.override, let policy = policies[override.policy], !policy.isDeleted else { continue }
            let until = index + 1 < overrides.count ? overrides[index + 1].from : day.end
            let start = max(held.from, override.start), end = min(until, override.end ?? until)
            if end > start {
                band.paint(.override(policy: policy.id), policy.name, DateInterval(start: start, end: end))
            }
        }
        let yesterday = calendar.date(byAdding: .day, value: -1, to: day.start)!
        for window in downtime.reversed() where window.isWholePhone {
            let time = ModeTime(startMinute: window.startMinute, endMinute: window.endMinute, weekdays: window.weekdays)
            for start in [yesterday, day.start] {
                if let interval = time.occurrence(startingOn: start, calendar: calendar) {
                    band.paint(.downtime, window.name, interval)
                }
            }
        }
        return band.merged()
    }

    private static func applied(_ slot: ScheduledMode, _ application: SlotApplication?, now: Date) -> [DateInterval] {
        guard slot.start < now, let application else { return [DateInterval(start: slot.start, end: slot.end)] }
        var intervals = application.applied
        // Going on: the rest of it too, unless the phone is somewhere it doesn't apply.
        if slot.end > now, slot.mode.geofence == nil || intervals.last?.end == application.until {
            intervals.append(DateInterval(start: min(now, application.until), end: slot.end))
        }
        return intervals
    }
}

extension [PolicyStretch] {
    /// Puts a stretch over what's there, within the band's ends.
    fileprivate mutating func paint(_ kind: PolicyStretch.Kind, _ name: String, _ interval: DateInterval) {
        guard let first, let last else { return }
        let start = Swift.max(interval.start, first.interval.start), end = Swift.min(interval.end, last.interval.end)
        guard end > start else { return }
        var result: [PolicyStretch] = []
        for old in self {
            if old.interval.start < start {
                result.append(PolicyStretch(kind: old.kind, name: old.name, interval:
                    DateInterval(start: old.interval.start, end: Swift.min(old.interval.end, start))))
            }
            if old.interval.end > end {
                result.append(PolicyStretch(kind: old.kind, name: old.name, interval:
                    DateInterval(start: Swift.max(old.interval.start, end), end: old.interval.end)))
            }
        }
        result.append(PolicyStretch(kind: kind, name: name, interval: DateInterval(start: start, end: end)))
        self = result.sorted { $0.interval.start < $1.interval.start }
    }

    /// Neighbours that are the same as one.
    fileprivate func merged() -> [PolicyStretch] {
        reduce(into: []) { result, next in
            if let last = result.last, last.kind == next.kind, last.name == next.name {
                result[result.count - 1].interval = DateInterval(start: last.interval.start, end: next.interval.end)
            } else {
                result.append(next)
            }
        }
    }
}
