import Foundation

/// Breaks on the kid's phone (PLAN.md "Utilization"): follows the counted use, wake by wake, as stretches of the clock,
/// and starts a break once the rolling window of the utilization in effect holds its budget. The break lasts until the
/// window, sliding on with no more use, holds less than the budget: 15 minutes after 45 minutes of use in a row at 75% of
/// an hour, 5 minutes after 30 minutes, a 10-minute rest and 15 more. Wakes come with use (the wake alarm) and with the
/// break's end (`brk.end`), so all of a wake's new use is put just before it. Kept across midnight: the window doesn't
/// start over with the day. A break ends by the schedule's next change at the latest, and at once when the rule changes.
public struct BreakTracker: Codable, Sendable, Hashable {
    /// `seconds` of counted use, spread evenly from `start` to `end` (never more than the clock's length, `takeIn`).
    public struct Use: Codable, Sendable, Hashable {
        public var start: Date
        public var end: Date
        public var seconds: Double

        public init(start: Date, end: Date, seconds: Double) {
            self.start = start
            self.end = end
            self.seconds = seconds
        }

        /// The part of it between `from` and `to`.
        func seconds(from: Date, to: Date) -> Double {
            let length = end.timeIntervalSince(start)
            guard length > 0 else { return start >= from && start < to ? seconds : 0 }
            let overlap = min(end, to).timeIntervalSince(max(start, from))
            return overlap > 0 ? seconds * overlap / length : 0
        }
    }

    /// The use within the longest window, oldest first.
    public var uses: [Use] = []
    /// The counted use (seconds today) at the last wake that took it in.
    public var lastSeconds: Double = 0
    /// That wake; nil before the first.
    public var lastAt: Date?
    /// The break that's on or last was: its start and end.
    public var breakStart: Date?
    public var breakUntil: Date?
    /// The utilization in effect at the last wake; nil for none. A break shields only while there is one.
    public var rule: Utilization?

    /// Use older than the longest window can't matter.
    static let kept: TimeInterval = Double(Utilization.windows.max() ?? 240) * 60
    /// A break shorter than this isn't started: the window holds about its budget while use goes on as older use
    /// slides out of it, and Apple's numbers move by seconds.
    public static let shortest: TimeInterval = 60

    public init() {}

    /// The longest break `rule` gives: its window less its budget (15 minutes at 75% of an hour). With no more use than
    /// the clock's (`takeIn`) the window's arithmetic never asks for more; this keeps it so.
    public static func longest(_ rule: Utilization) -> TimeInterval {
        Double(rule.windowMinutes) * 60 - rule.budgetSeconds
    }

    /// Files written before a field existed (or by the stretch tracker this replaced) still load.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        uses = try container.decodeIfPresent([Use].self, forKey: .uses) ?? []
        lastSeconds = try container.decodeIfPresent(Double.self, forKey: .lastSeconds) ?? 0
        lastAt = try container.decodeIfPresent(Date.self, forKey: .lastAt)
        breakStart = try container.decodeIfPresent(Date.self, forKey: .breakStart)
        breakUntil = try container.decodeIfPresent(Date.self, forKey: .breakUntil)
        rule = try container.decodeIfPresent(Utilization.self, forKey: .rule)
    }

    /// A break is on at `now`.
    public func isOnBreak(at now: Date) -> Bool {
        breakUntil.map { now < $0 } ?? false
    }

    /// Seconds of use in the `windowMinutes` up to `now`.
    public func used(at now: Date, windowMinutes: Int) -> Double {
        let from = now.addingTimeInterval(-Double(windowMinutes) * 60)
        return uses.reduce(0) { $0 + $1.seconds(from: from, to: now) }
    }

    /// When a break starting at `now` ends under `rule`: once the window, sliding on with no more use, starts to let go
    /// of use while holding no more than the budget, so use can go on from there as older use leaves it. `now` when the
    /// window isn't full.
    public func breakEnd(at now: Date, rule: Utilization) -> Date {
        let window = Double(rule.windowMinutes) * 60
        let used = used(at: now, windowMinutes: rule.windowMinutes)
        // Half a second: Apple's numbers rounding.
        guard used >= rule.budgetSeconds - 0.5 else { return now }
        var excess = max(0, used - rule.budgetSeconds)
        let from = now.addingTimeInterval(-window)
        for use in uses where use.end > from {
            let start = max(use.start, from), end = min(use.end, now)
            let amount = use.seconds(from: start, to: end)
            guard amount > 0 else { continue }
            if amount > excess {
                // The window's start passes the excess of this one, at its rate; rests before it pass for nothing.
                let passed = end.timeIntervalSince(start) * excess / amount
                return start.addingTimeInterval(passed + window)
            }
            excess -= amount
        }
        return now
    }

    /// Takes in a wake: `counted` is today's use as breaks count it, `rule` the utilization in effect (nil or 100%: no
    /// breaks), and `ruleEnds` the first moment another may be (the schedule's next change, `Schedule.nextChange`): a
    /// break started now ends by then at the latest, since nothing may wake the phone to lift it while it shields
    /// everything. Wakes with no new use start a break too when the window is full: the one after a break cut short
    /// that way, or after a stricter rule came. Returns true when a break starts.
    @discardableResult
    public mutating func observe(counted: Double, at now: Date, rule: Utilization?, ruleEnds: Date? = nil) -> Bool {
        let rule = rule?.isLimited == true ? rule : nil
        // A break under another rule (another mode, a parent's change) ends now; the window decides afresh below.
        if rule != self.rule, isOnBreak(at: now) { breakUntil = now }
        self.rule = rule
        uses.removeAll { $0.end <= now.addingTimeInterval(-Self.kept) }
        guard let last = lastAt else {
            // The first wake: today's use so far happened who knows when.
            lastSeconds = counted
            lastAt = now
            return false
        }
        let grown = counted - lastSeconds
        // Apple's count can restart lower (a new grant): go on from there.
        if grown < 0 {
            lastSeconds = counted
            lastAt = now
        } else if grown > 1, now > last {
            // Less than a second is Apple's numbers rounding, not use: it's taken in with the next wake's.
            lastSeconds = counted
            lastAt = now
            takeIn(grown, from: last, to: now)
        }
        let started = breakStart
        startBreakIfDue(at: now, ruleEnds: ruleEnds)
        return breakStart != started
    }

    /// Adds `grown` seconds of use between the wakes at `last` and `now`, at most the clock time between them: more is
    /// Apple's numbers coming late for use whose time is unknown, and packed into a short span it would keep the window
    /// full long after (breaks chained one after another). It's left out, in the kid's favour. Use during a break
    /// (Always Allowed apart, it's what a grant let through) doesn't count against the window; only what came after it
    /// does.
    private mutating func takeIn(_ grown: Double, from last: Date, to now: Date) {
        guard !isOnBreak(at: now) else { return }
        var start = max(last, now.addingTimeInterval(-grown))
        if let until = breakUntil, until > start { start = until }
        let seconds = min(grown, now.timeIntervalSince(start))
        guard seconds > 0 else { return }
        uses.append(Use(start: start, end: now, seconds: seconds))
    }

    /// Starts a break when the window holds the rule's budget, to its end or `ruleEnds`, whichever comes first; none
    /// shorter than `shortest`, and none longer than the rule's rest (`longest`).
    private mutating func startBreakIfDue(at now: Date, ruleEnds: Date?) {
        guard let rule, !isOnBreak(at: now) else { return }
        let end = min(breakEnd(at: now, rule: rule), ruleEnds ?? .distantFuture,
                      now.addingTimeInterval(Self.longest(rule)))
        guard end.timeIntervalSince(now) >= Self.shortest else { return }
        breakStart = now
        breakUntil = end
    }

    /// A new day: Apple's count starts again from 0 at `dayStart`, so the day's first wake puts its use after it.
    public mutating func startDay(at dayStart: Date) {
        lastSeconds = 0
        lastAt = lastAt.map { max($0, dayStart) }
    }
}
