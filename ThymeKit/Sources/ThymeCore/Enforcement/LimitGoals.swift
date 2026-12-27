import Foundation

/// A limit's optional goal, below the limit (PLAN.md "Adaptive goals"). Each day the limit's use passes the goal, the
/// limit goes down by `failDecrement`, never below the goal; each day it doesn't, the limit goes back up by
/// `successIncrement`, never above the limit parents set.
public struct LimitGoal: Codable, Sendable, Hashable, Identifiable {
    /// Which goal the days judged belong to: turning a goal off and on makes a new one, which starts from the full
    /// limit. Editing its minutes, or a temporary change that takes it away for some days, keeps it.
    public var id: UUID
    public var minutes: Int
    public var failDecrement: Int
    public var successIncrement: Int

    public init(id: UUID = UUID(), minutes: Int, failDecrement: Int = 10, successIncrement: Int = 5) {
        self.id = id
        self.minutes = minutes
        self.failDecrement = failDecrement
        self.successIncrement = successIncrement
    }

    /// The goal a limit starts with when a parent turns one on: half of it, in steps of 5.
    public static func suggested(for limit: AppLimit) -> LimitGoal {
        LimitGoal(minutes: max(5, limit.largestMinutes / 2 / 5 * 5))
    }
}

extension AppLimit {
    /// The most minutes any weekday gives.
    public var largestMinutes: Int { (1...7).map(minutes(on:)).max() ?? minutes }

    /// The most a goal can take off the limit: what brings the longest weekday down to it.
    public var largestReduction: Int { goal.map { max(0, largestMinutes - $0.minutes) } ?? 0 }

    /// `minutes` (what the limit gives on some day) with `reduction` taken off, never below the goal. A day whose own
    /// minutes are at the goal or under stays as it is.
    public func adapted(_ minutes: Int, reduction: Int) -> Int {
        guard let goal else { return minutes }
        return Self.adapted(minutes, goal: goal.minutes, reduction: reduction)
    }

    /// A goal the limit was lowered to, or under, moves below it, by a step of 5.
    public mutating func keepGoalBelowLimit() {
        guard var goal else { return }
        goal.minutes = Swift.max(5, Swift.min(goal.minutes, largestMinutes - 5))
        self.goal = goal
    }

    static func adapted(_ minutes: Int, goal: Int, reduction: Int) -> Int {
        minutes <= goal ? minutes : max(goal, minutes - max(0, reduction))
    }

    /// The limit as enforced with `reduction` taken off each day's minutes.
    public func adapted(reduction: Int) -> AppLimit {
        var limit = self
        limit.minutes = adapted(minutes, reduction: reduction)
        limit.weekdayMinutes = weekdayMinutes.mapValues { adapted($0, reduction: reduction) }
        return limit
    }
}

extension Policy {
    /// The policy with each limit that has a goal adapted (`AppLimit.adapted`): what's enforced, and what a plan is made
    /// from. Never save it: the limits parents set would be lost.
    public func adapted(reduction: (AppLimit) -> Int) -> Policy {
        guard limits.contains(where: { $0.goal != nil }) else { return self }
        var policy = self
        policy.limits = limits.map { $0.goal == nil ? $0 : $0.adapted(reduction: reduction($0)) }
        return policy
    }
}

/// One day of a limit's goal, judged by the kid's phone once the day was over, and synced: the goal's history, and what
/// parents' phones work out the adapted limit from.
public struct LimitGoalDay: Codable, Sendable, Hashable, Identifiable {
    /// The same however often the day is judged.
    public var id: UUID
    public var kidID: UUID
    public var limitID: UUID
    public var goalID: UUID
    public var day: DayKey
    /// The limit parents set, for that weekday, and the goal, as they were at the day's last count.
    public var limitMinutes: Int
    public var goalMinutes: Int
    public var usedMinutes: Int
    /// What the goal took off the limit that day, and takes off it from the next day on.
    public var reductionBefore: Int
    public var reductionAfter: Int

    public init(kidID: UUID, limitID: UUID, goalID: UUID, day: DayKey, limitMinutes: Int, goalMinutes: Int,
                usedMinutes: Int, reductionBefore: Int, reductionAfter: Int) {
        id = Replay.stableUUID("limit-goal-day", kidID.uuidString, limitID.uuidString, day.description)
        self.kidID = kidID
        self.limitID = limitID
        self.goalID = goalID
        self.day = day
        self.limitMinutes = limitMinutes
        self.goalMinutes = goalMinutes
        self.usedMinutes = usedMinutes
        self.reductionBefore = reductionBefore
        self.reductionAfter = reductionAfter
    }

    /// Using exactly the goal meets it.
    public var isMet: Bool { usedMinutes <= goalMinutes }

    /// The limit in effect that day, before any extra time.
    public var adaptedMinutes: Int { AppLimit.adapted(limitMinutes, goal: goalMinutes, reduction: reductionBefore) }

    /// The limit after the day, for a day with the same minutes.
    public var nextMinutes: Int { AppLimit.adapted(limitMinutes, goal: goalMinutes, reduction: reductionAfter) }
}

extension Sequence<LimitGoalDay> {
    /// What `limit`'s goal takes off it on `day`: what the last day judged before it left. Nothing for a goal with no
    /// day judged yet.
    public func reduction(for limit: AppLimit, on day: DayKey) -> Int {
        guard let goal = limit.goal else { return 0 }
        return filter { $0.goalID == goal.id && $0.limitID == limit.id && $0.day < day }
            .max { $0.day < $1.day }?.reductionAfter ?? 0
    }

    /// A limit's days, newest first, those of goals it had before too.
    public func history(of limitID: UUID) -> [LimitGoalDay] {
        filter { $0.limitID == limitID }.sorted { $0.day > $1.day }
    }
}

/// What the kid's phone remembers of its limits' goals (App Group `limit-goals.json`): how much each takes off its
/// limit, and the use so far on the day that isn't judged yet.
public struct LimitGoalState: Codable, Sendable, Hashable {
    struct OpenDay: Codable, Sendable, Hashable {
        var day: DayKey
        var limitID: UUID
        var limitMinutes: Int
        var goal: LimitGoal
        var largestReduction: Int
        var usedMinutes: Int
    }

    struct Entry: Codable, Sendable, Hashable {
        var reduction = 0
        var open: OpenDay?
        var lastJudged: DayKey?
    }

    /// By goal id.
    var goals: [UUID: Entry] = [:]

    public init() {}

    public func reduction(for limit: AppLimit) -> Int {
        limit.goal.flatMap { goals[$0.id] }?.reduction ?? 0
    }

    /// Judges the days before `today` that are still open, each once. Call it before the day's first plan. A day the
    /// phone never counted (off, or without Apple's data) has none, so it changes nothing.
    public mutating func judgeDays(before today: DayKey, kidID: UUID) -> [LimitGoalDay] {
        var judged: [LimitGoalDay] = []
        for (id, entry) in goals {
            guard let open = entry.open, open.day < today else { continue }
            // Parents may have lowered the limit or raised the goal since the reduction grew.
            let before = Swift.min(entry.reduction, open.largestReduction)
            let isMet = open.usedMinutes <= open.goal.minutes
            let after = isMet ? Swift.max(before - Swift.max(0, open.goal.successIncrement), 0)
                : Swift.min(before + Swift.max(0, open.goal.failDecrement), open.largestReduction)
            judged.append(LimitGoalDay(kidID: kidID, limitID: open.limitID, goalID: id, day: open.day,
                                       limitMinutes: open.limitMinutes, goalMinutes: open.goal.minutes,
                                       usedMinutes: open.usedMinutes, reductionBefore: before, reductionAfter: after))
            goals[id] = Entry(reduction: after, open: nil, lastJudged: open.day)
        }
        return judged.sorted { ($0.day, $0.id.uuidString) < ($1.day, $1.id.uuidString) }
    }

    /// Whether `observe` has anything to do: a limit has a goal, or a day is still open, which a goal turned off since
    /// (even the policy's last) must close.
    public func isConcerned(by policy: Policy) -> Bool {
        policy.limits.contains { $0.goal != nil } || goals.values.contains { $0.open != nil }
    }

    /// Takes in today's use so far (`EnforcementPlan.used`), only when Apple's data for today is in: without it every
    /// count is 0, which would pass for a goal met. `policy` as parents set it, not adapted. A limit turned off or
    /// without its goal by the day's last count isn't judged that day.
    public mutating func observe(_ policy: Policy, used: [UUID: Int], now: Date, calendar: Calendar = .current) {
        let today = DayKey(now, calendar: calendar)
        let weekday = calendar.component(.weekday, from: now)
        var seen = Set<UUID>()
        for limit in policy.enabled ? policy.limits : [] where limit.enabled {
            guard let goal = limit.goal, let used = used[limit.id] else { continue }
            seen.insert(goal.id)
            var entry = goals[goal.id] ?? Entry()
            // A clock set back must not judge a day twice.
            guard entry.lastJudged.map({ $0 < today }) ?? true, entry.open.map({ $0.day <= today }) ?? true else { continue }
            entry.open = OpenDay(day: today, limitID: limit.id, limitMinutes: limit.minutes(on: weekday), goal: goal,
                                 largestReduction: limit.largestReduction, usedMinutes: used)
            goals[goal.id] = entry
        }
        for id in goals.keys where !seen.contains(id) && goals[id]?.open?.day == today { goals[id]?.open = nil }
    }
}
