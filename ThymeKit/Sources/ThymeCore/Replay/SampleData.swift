import Foundation

/// Made-up records for a test kid, for screens the replayed day leaves empty (`-addTestGrants`, `-addTestCategories`,
/// `-addTestPolicyChanges`, `-addTestProhibited`, launched on a parent's phone in test mode): requests for more time
/// and their answers, Apple's category items, change history, and a Default policy that prohibits Games. Every id is stable (`Replay.stableUUID`), so adding them again
/// replaces them instead of adding more. The apps are the synthetic day's (`SyntheticScenario.apps`), by their ids.
public enum SampleData {
    /// What the parents' answers are signed with: no family's real names.
    public static let parents = ("Mom", "Dad")

    /// The family's places for the Simulator, which can't fetch Wife360's (`-addTestPlaces`): the synthetic school day's
    /// home and school (`SyntheticScenario.placeEvents`); its stop on the way back stays a spot no place covers.
    public static let places: [Place] = [
        Place(id: Replay.stableUUID("sample-data", "place", "Home"), name: "Home", latitude: 37.76950, longitude: -122.48300,
              radius: 150),
        Place(id: Replay.stableUUID("sample-data", "place", "School"), name: "School", latitude: 37.76990,
              longitude: -122.46610, radius: 200),
    ]

    /// The id of a sample record: the same on every launch, apart for each kid.
    public static func id(_ kind: String, _ name: String, kid: UUID) -> UUID {
        Replay.stableUUID("sample-data", kind, kid.uuidString, name)
    }

    /// The synthetic day's app with bundle ID `bundle`, as the kid's item id.
    static func app(_ bundle: String, kid: UUID) -> UUID {
        TrackedItem.id(kid: kid, kind: .app, identifier: bundle)
    }

    static func roblox(_ kid: UUID) -> UUID { app("com.roblox.robloxmobile", kid: kid) }
    static func minecraft(_ kid: UUID) -> UUID { app("com.mojang.minecraftpe", kid: kid) }
    static func youtube(_ kid: UUID) -> UUID { app("com.google.ios.youtube", kid: kid) }
    static func tiktok(_ kid: UUID) -> UUID { app("com.zhiliaoapp.musically", kid: kid) }
    static func classroom(_ kid: UUID) -> UUID { app("com.google.classroom", kid: kid) }

    // MARK: Requests for more time

    /// Requests for more time and their answers, all today: one waiting, a parent's approval running, a self-approval
    /// running, one a parent changed, one a parent ended early, one declined and one approved earlier today whose
    /// minutes have passed. They're for the policy's first limit; a policy with none gets a "Games" limit
    /// (`policy`, to be saved with them).
    public struct MoreTime: Sendable {
        public var policy: Policy
        public var requests: [TimeRequest]
        public var grants: [TimeGrant]
    }

    public static func moreTime(kid: Kid, policy: Policy, now: Date, calendar: Calendar = .current) -> MoreTime {
        var policy = policy
        policy.kidID = kid.id
        if policy.limits.isEmpty {
            policy.limits.append(AppLimit(id: id("limit", "games", kid: kid.id), name: "Games",
                                          items: [roblox(kid.id), minecraft(kid.id)], minutes: 60))
            policy.updatedAt = now
        }
        let limit = BlockReason.limit(policy.limits[0].id)
        let dayStart = calendar.startOfDay(for: now)
        // Minutes before now, never before today began: a sample's answer must be today's to be running.
        func ago(_ minutes: Int) -> Date { max(dayStart, now.addingTimeInterval(Double(-minutes * 60))) }
        func request(_ name: String, _ item: UUID?, minutes: Int?, at: Date, note: String? = nil) -> TimeRequest {
            TimeRequest(id: id("request", name, kid: kid.id), kidID: kid.id, itemID: item, reason: limit,
                        minutes: minutes, at: at, note: note)
        }
        let (mom, dad) = parents

        let waiting = request("waiting", roblox(kid.id), minutes: 30, at: ago(3), note: "Can I finish this round?")

        let runningRequest = request("running", minecraft(kid.id), minutes: 20, at: ago(6))
        let running = TimeGrant(request: runningRequest, approved: true, minutes: 20, at: ago(5), by: mom)

        let selfRequest = request("self", nil, minutes: 15, at: ago(9))
        let selfApproved = TimeGrant.selfApproved(selfRequest, by: kid.displayName,
                                                  because: "Finishing a video for homework", at: ago(9))

        let changedRequest = request("changed", roblox(kid.id), minutes: 30, at: ago(16))
        let changed = TimeGrant(request: changedRequest, approved: true, minutes: 30, at: ago(15), by: mom)
            .changing(to: 45, at: ago(2), by: dad)

        let endedRequest = request("ended", minecraft(kid.id), minutes: 60, at: ago(41))
        let ended = TimeGrant(request: endedRequest, approved: true, minutes: 60, at: ago(40), by: dad)
            .ending(at: ago(20), by: mom)

        let declinedRequest = request("declined", roblox(kid.id), minutes: nil, at: ago(91))
        let declined = TimeGrant(request: declinedRequest, approved: false, minutes: nil, at: ago(90), by: dad)

        let passedRequest = request("passed", minecraft(kid.id), minutes: 15, at: ago(121))
        let passed = TimeGrant(request: passedRequest, approved: true, minutes: 15, at: ago(120), by: mom)

        return MoreTime(policy: policy,
                        requests: [waiting, runningRequest, selfRequest, changedRequest, endedRequest, declinedRequest,
                                   passedRequest],
                        grants: [running, selfApproved, changed, ended, declined, passed])
    }

    // MARK: Adaptive goals

    /// A 30-minute goal on the policy's first limit (a "Games" limit of 1 hour when it has none), and the two weeks
    /// before today judged, some met and some missed, one day without data (`-addTestGoals`).
    public static func goals(kid: Kid, policy: Policy, now: Date, calendar: Calendar = .current)
        -> (policy: Policy, days: [LimitGoalDay]) {
        var policy = policy
        policy.kidID = kid.id
        if policy.limits.isEmpty {
            policy.limits.append(AppLimit(id: id("limit", "games", kid: kid.id), name: "Games",
                                          items: [roblox(kid.id), minecraft(kid.id)], minutes: 60))
        }
        let goalID = id("goal", "first", kid: kid.id)
        if policy.limits[0].goal?.id != goalID {
            policy.limits[0].goal = LimitGoal(id: goalID, minutes: 30)
            policy.updatedAt = now
        }
        var state = LimitGoalState()
        var days: [LimitGoalDay] = []
        let used: [Int?] = [22, 48, 55, 41, 28, 30, nil, 45, 38, 25, 19, 27, 40, 24]
        for (index, minutes) in used.enumerated() {
            let day = DayKey(now, calendar: calendar).adding(days: index - used.count, calendar: calendar)
            days += state.judgeDays(before: day, kidID: kid.id)
            guard let minutes else { continue }
            state.observe(policy, used: [policy.limits[0].id: minutes], now: day.start(in: calendar), calendar: calendar)
        }
        days += state.judgeDays(before: DayKey(now, calendar: calendar), kidID: kid.id)
        return (policy, days)
    }

    // MARK: Apple's categories

    /// Apple's category items for the categories of the kid's apps and websites (the synthetic day's when it has none),
    /// as only a kid's phone imports them, and the policy with a custom category for each
    /// (`Policy.withCustomCategories`, PLAN.md §15.14).
    public struct Categories: Sendable {
        public var items: [TrackedItem]
        public var policy: Policy
    }

    public static func categories(kid: Kid, items: [UUID: TrackedItem], policy: Policy, now: Date) -> Categories {
        let own = items.values.filter { $0.kidID == kid.id && $0.kind != .category }
        var names = Set(own.compactMap(\.category))
        if names.isEmpty { names = Set(SyntheticScenario.apps.map(\.2)) }
        let categoryItems = names.sorted().map {
            TrackedItem(kidID: kid.id, kind: .category, identifier: $0, name: $0, firstSeen: now)
        }
        var all = items
        for item in categoryItems { all[item.id] = all[item.id] ?? item }
        var policy = policy
        policy.kidID = kid.id
        let updated = policy.withCustomCategories(items: all)
        if updated != policy {
            policy = updated
            policy.updatedAt = now
        }
        return Categories(items: categoryItems, policy: policy)
    }

    // MARK: Prohibited categories

    /// A family policy, "School (sample)", that prohibits Games, made the kid's Default policy: with Apple's category
    /// items (`categories`), the kid's games show as not allowed now. Its id is the same for every kid: family policies
    /// are the family's.
    public static func prohibited(kid: Kid, policy: Policy, now: Date) -> (policy: Policy, familyPolicy: FamilyPolicy) {
        let school = FamilyPolicy(id: Replay.stableUUID("sample-data", "family-policy", "school"), name: "School (sample)",
                                  settings: ["Games": .prohibited], updatedAt: now)
        var policy = policy
        policy.kidID = kid.id
        if policy.schedule.defaultPolicy != school.id {
            policy.schedule.defaultPolicy = school.id
            policy.updatedAt = now
        }
        return (policy, school)
    }

    // MARK: Overrides

    /// Two favorite family policies, "Homework (sample)" (prohibiting Games and Social, 50% of each hour) and "Lockdown
    /// (sample)" (prohibiting Games, Social and Entertainment), each with a color, with Homework applied to the kid for the next 2 hours by
    /// a parent (PLAN.md "Overrides"). Ids are the same for every kid: family policies are the family's.
    public static func override(kid: Kid, policy: Policy, now: Date) -> (policy: Policy, familyPolicies: [FamilyPolicy]) {
        let homework = FamilyPolicy(id: Replay.stableUUID("sample-data", "family-policy", "homework"),
                                    name: "Homework (sample)", settings: ["Games": .prohibited, "Social": .prohibited],
                                    utilization: Utilization(percent: 50), isFavorite: true, color: .purple, updatedAt: now)
        let lockdown = FamilyPolicy(id: Replay.stableUUID("sample-data", "family-policy", "lockdown"),
                                    name: "Lockdown (sample)",
                                    settings: ["Games": .prohibited, "Social": .prohibited, "Entertainment": .prohibited],
                                    isFavorite: true, color: .red, updatedAt: now)
        var policy = policy
        policy.kidID = kid.id
        if policy.schedule.override(at: now)?.policy != homework.id {
            policy.schedule.override = PolicyOverride(policy: homework.id, name: homework.name, start: now,
                                                      end: now.addingTimeInterval(2 * 3600), by: parents.0)
            policy.updatedAt = now
        }
        return (policy, [homework, lockdown])
    }

    // MARK: Change history

    /// A few saves of the kid's policy in the last four minutes, by both parents: the first policy, a limit changed and
    /// an app blocked, one saved before schedules replaced rulesets that changed only its Weekend ruleset
    /// (`LegacyRuleSets`), and Always Allowed and a Content & Privacy setting changed. The newest saves, so they're at
    /// the end of Change history, where it opens, after the screen tour's own and any sample answers (`moreTime`).
    public static func policyChanges(kid: Kid, now: Date) -> [PolicyChange] {
        let (mom, dad) = parents
        func ago(_ minutes: Int) -> Date { now.addingTimeInterval(Double(-minutes * 60)) }
        let bedtime = DowntimeWindow(id: id("downtime", "bedtime", kid: kid.id), name: "Bedtime",
                                     startMinute: 21 * 60, endMinute: 7 * 60)
        let games = AppLimit(id: id("limit", "games", kid: kid.id), name: "Games",
                             items: [roblox(kid.id), minecraft(kid.id)], minutes: 60)
        let first = Policy(kidID: kid.id, updatedAt: ago(4), downtime: [bedtime], limits: [games])

        var second = first
        second.updatedAt = ago(3)
        second.limits[0].minutes = 45
        second.blocked = [tiktok(kid.id)]

        // Saved with rulesets: the Weekend ruleset's limit turned off, the Weekday one (the policy's own) unchanged.
        let weekday = LegacyRuleSet(id: id("ruleset", "weekday", kid: kid.id), name: "Weekday", weekdays: [2, 3, 4, 5, 6],
                                    downtime: [bedtime], limits: second.limits, blocked: second.blocked)
        var weekend = LegacyRuleSet(id: id("ruleset", "weekend", kid: kid.id), name: "Weekend", weekdays: [1, 7],
                                    limits: [AppLimit(id: id("limit", "weekend", kid: kid.id), name: "Weekend games",
                                                      items: [roblox(kid.id), minecraft(kid.id)], minutes: 120)],
                                    blocked: second.blocked)
        let beforeSets = LegacyRuleSets(ruleSets: [weekday, weekend])
        weekend.limits[0].enabled = false
        let afterSets = LegacyRuleSets(ruleSets: [weekday, weekend])
        var third = second
        third.updatedAt = ago(2)

        var fourth = third
        fourth.updatedAt = ago(1)
        fourth.alwaysAllowed = [classroom(kid.id)]
        fourth.restrictions.denyInAppPurchases = true

        return [
            PolicyChange(id: id("change", "first", kid: kid.id), kidID: kid.id, at: first.updatedAt, by: mom,
                         before: nil, after: first),
            PolicyChange(id: id("change", "limit", kid: kid.id), kidID: kid.id, at: second.updatedAt, by: dad,
                         before: first, after: second),
            PolicyChange(id: id("change", "ruleset", kid: kid.id), kidID: kid.id, at: third.updatedAt, by: mom,
                         before: second, after: third, beforeRuleSets: beforeSets, afterRuleSets: afterSets),
            PolicyChange(id: id("change", "allowed", kid: kid.id), kidID: kid.id, at: fourth.updatedAt, by: dad,
                         before: third, after: fourth),
        ]
    }
}
