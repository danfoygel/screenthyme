import Foundation

/// How much of a limit is used today, for a kid's card (PLAN.md "The Kids screen").
public struct LimitMeter: Sendable, Hashable {
    public var limitID: UUID
    public var name: String
    public var used: Int
    /// Today's minutes, with any extra time; nil when it's lifted for the rest of today.
    public var budget: Int?
    /// The limit's goal, when it's below today's minutes (PLAN.md "Adaptive goals").
    public var goal: Int?
    public var isUsedUp: Bool

    public init(limitID: UUID = UUID(), name: String, used: Int, budget: Int?, goal: Int? = nil, isUsedUp: Bool? = nil) {
        self.limitID = limitID
        self.name = name
        self.used = used
        self.budget = budget
        self.goal = goal
        self.isUsedUp = isUsedUp ?? budget.map { used >= $0 } ?? false
    }

    /// Minutes left; nil when it's lifted.
    public var left: Int? { isUsedUp ? 0 : budget.map { max(0, $0 - used) } }

    /// The share used, 0 to 1.
    public var fraction: Double { Self.share(used, of: budget) }
    /// Where the goal is on the way to the limit, 0 to 1.
    public var goalFraction: Double? { goal.map { Self.share($0, of: budget) } }
    public var isPastGoal: Bool { goal.map { used > $0 } ?? false }

    private static func share(_ minutes: Int, of budget: Int?) -> Double {
        guard let budget else { return 0 }
        return budget > 0 ? min(1, max(0, Double(minutes) / Double(budget))) : 1
    }

    /// A card's two limits: the one for all apps, and of the others the one with the least left. When there are several
    /// all-apps limits, the one with the least left; a lifted one comes last, and the other limit is never one. `plan` is worked out
    /// from the kid's policy (`EnforcementPlanner.plan`), so its budgets are the adapted ones.
    public static func forCard(policy: Policy, plan: EnforcementPlan) -> (allApps: LimitMeter?, other: LimitMeter?) {
        guard policy.enabled else { return (nil, nil) }
        func least(_ limits: [AppLimit]) -> LimitMeter? {
            limits.compactMap { limit -> LimitMeter? in
                guard limit.enabled, let used = plan.used[limit.id] else { return nil }
                let budget = plan.budgets[limit.id]
                let goal = limit.goal?.minutes
                return LimitMeter(limitID: limit.id, name: limit.name, used: used, budget: budget,
                                  goal: goal.flatMap { goal in budget.map { goal < $0 } == true ? goal : nil },
                                  isUsedUp: plan.exhaustedLimits.contains(limit.id))
            }
            .min { ($0.left ?? .max) < ($1.left ?? .max) }
        }
        let other = least(policy.limits.filter { !$0.allApps })
        return (least(policy.limits.filter(\.allApps)), other?.budget == nil ? nil : other)
    }
}
