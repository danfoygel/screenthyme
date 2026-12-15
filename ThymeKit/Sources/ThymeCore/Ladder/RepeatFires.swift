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

    /// Repeat wakes in a row, with no new minute between, that make a note (`onlyRepeats`): at most one a minute, so
    /// about this many minutes of them. A total stuck above iOS's count would look like this.
    public static let onlyRepeatsNote = 10

    /// Classifies a fire of use at `minute` (ours), counts it when it's a repeat, and notes a wake that will do its
    /// work as of now. A wake records its minute in `totalMinute` only after sampling (up to 3 s), so a minute already
    /// classified new counts as seen too: repeats that arrive meanwhile, of it or of older minutes, are skipped. A new
    /// day's first fire is new.
    public mutating func classifyFire(minute: Int, at date: Date, calendar: Calendar = .current) -> FireVerdict {
        let today = DayKey(date, calendar: calendar)
        if day != today { self = MonitorDayState(day: today) }
        guard minute <= max(totalMinute, classifiedMinute ?? 0) else {
            classifiedMinute = minute
            lastWakeAt = date
            repeatWakesSinceNew = nil
            return .new
        }
        repeatFires = (repeatFires ?? 0) + 1
        if let lastWakeAt, date.timeIntervalSince(lastWakeAt) < Self.repeatWakeEvery, date >= lastWakeAt {
            return .repeatSkipped
        }
        lastWakeAt = date
        repeatWakesSinceNew = (repeatWakesSinceNew ?? 0) + 1
        return .repeatWithWake
    }

    /// True once a day, when repeat wakes have gone on `onlyRepeatsNote` times with no new minute: for a note in the
    /// journal, since a total stuck above iOS's count would stop the phone recording use.
    public mutating func onlyRepeats() -> Bool {
        guard onlyRepeatsNoted != true, (repeatWakesSinceNew ?? 0) >= Self.onlyRepeatsNote else { return false }
        onlyRepeatsNoted = true
        return true
    }
}
