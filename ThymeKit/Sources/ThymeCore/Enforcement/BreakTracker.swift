import Foundation

/// Breaks on the kid's phone (PLAN.md "Utilization"): follows the counted use, wake by wake, as stretches of the clock,
/// and starts a break once the rolling window of the utilization in effect holds its budget. The break lasts until the
/// window, sliding on with no more use, holds less than the budget: 15 minutes after 45 minutes of use in a row at 75% of
/// an hour, 5 minutes after 30 minutes, a 10-minute rest and 15 more. Wakes come with use (the wake alarm) and with the
/// break's end (`brk.end`), so all of a wake's new use is put just before it. Kept across midnight: the window doesn't
/// start over with the day.
public struct BreakTracker: Codable, Sendable, Hashable {
    /// `seconds` of counted use, spread evenly from `start` to `end`: more than the clock's length when Apple's numbers
    /// came late.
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
    /// breaks). Returns true when a break starts.
    @discardableResult
    public mutating func observe(counted: Double, at now: Date, rule: Utilization?) -> Bool {
        self.rule = rule?.isLimited == true ? rule : nil
        uses.removeAll { $0.end <= now.addingTimeInterval(-Self.kept) }
        guard let last = lastAt else {
            // The first wake: today's use so far happened who knows when.
            lastSeconds = counted
            lastAt = now
            return false
        }
        let grown = counted - lastSeconds
        // Apple's count can restart lower (a new grant): go on from there.
        guard grown >= 0 else {
            lastSeconds = counted
            lastAt = now
            return false
        }
        // Less than a second: Apple's numbers rounding, not use. It's taken in with the next wake's.
        guard grown > 1, now > last else { return false }
        lastSeconds = counted
        lastAt = now
        // Use during a break (Always Allowed apart, it's what a grant let through) doesn't count against the window;
        // only what came after it does.
        guard !isOnBreak(at: now) else { return false }
        var start = max(last, now.addingTimeInterval(-grown)), seconds = grown
        if let until = breakUntil, until > start {
            let after = now.timeIntervalSince(until)
            guard after > 0 else { return false }
            (start, seconds) = (until, min(grown, after))
        }
        uses.append(Use(start: start, end: now, seconds: seconds))
        guard let rule = self.rule else { return false }
        let end = breakEnd(at: now, rule: rule)
        guard end.timeIntervalSince(now) >= Self.shortest else { return false }
        breakStart = now
        breakUntil = end
        return true
    }

    /// A new day: Apple's count starts again from 0 at `dayStart`, so the day's first wake puts its use after it.
    public mutating func startDay(at dayStart: Date) {
        lastSeconds = 0
        lastAt = lastAt.map { max($0, dayStart) }
    }
}
