import Foundation

/// What a wake-alarm fire of use is worth (PLAN.md §16, "iOS repeating minutes already passed"). iOS can deliver a
/// threshold it already delivered today again and again, every second or two, with no new registration: 90% of some
/// kids' fires were repeats. A repeat says nothing about use (the reconstruction skips minutes already seen), so it isn't
/// journaled or uploaded, and the wake's work (Apple's data, rules, shields, upload) runs for it at most once a minute.
/// A repeat that runs the wake still counts as use for rules, as every fire did before.
public enum FireVerdict: Sendable, Equatable {
    /// A minute not seen today: journal it and do the wake's work.
    case new
    /// A repeat, but the last wake's work was a while ago: do it, without journaling the fire.
    case repeatWithWake
    /// A repeat soon after a wake: nothing to do.
    case repeatSkipped
}

extension MonitorDayState {
    /// A repeat runs the wake's work only when the last wake was at least this long ago: about one wake a minute, as
    /// use itself gives, in case iOS restarted its count below ours and every fire looks like a repeat for a while.
    public static let repeatWakeEvery: TimeInterval = 60

    /// Classifies a fire of use at `minute` (ours), counts it when it's a repeat, and notes a wake that will do its
    /// work as of now: repeats that arrive while it samples (up to 3 s) are skipped. A new day's first fire is new.
    public mutating func classifyFire(minute: Int, at date: Date, calendar: Calendar = .current) -> FireVerdict {
        let today = DayKey(date, calendar: calendar)
        if day != today { self = MonitorDayState(day: today) }
        guard minute <= totalMinute else {
            lastWakeAt = date
            return .new
        }
        repeatFires = (repeatFires ?? 0) + 1
        if let lastWakeAt, date.timeIntervalSince(lastWakeAt) < Self.repeatWakeEvery, date >= lastWakeAt {
            return .repeatSkipped
        }
        lastWakeAt = date
        return .repeatWithWake
    }
}
