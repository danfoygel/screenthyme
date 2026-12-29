import Foundation
import Testing
@testable import ThymeCore

/// What a kid's card on the Kids screen shows. `at(0, 0)` is Saturday 14 November 2026, in UTC.
struct KidCardTests {
    let game = UUID(), video = UUID(), browser = UUID(), site = UUID()

    func block(_ item: UUID, _ start: Date, _ end: Date, seconds: Double? = nil) -> UsageBlock {
        UsageBlock(itemID: item, start: start, end: end, seconds: seconds ?? end.timeIntervalSince(start))
    }

    // MARK: Rows

    @Test func aCardWithFewAppsAndLimitsShowsThemAllWhateverTheRoom() {
        #expect(CardRows.choices(apps: 3, limits: 1) == [CardRows(apps: 3, limits: 1)])
        #expect(CardRows.choices(apps: 0, limits: 0) == [CardRows(apps: 0, limits: 0)])
    }

    @Test func aCardAddsARowAtATimeWithTheRoomItHas() {
        #expect(CardRows.choices(apps: 5, limits: 4) == [
            CardRows(apps: 5, limits: 4),
            CardRows(apps: 4, limits: 4, moreApps: 1),
            CardRows(apps: 4, limits: 3, moreApps: 1, moreLimits: 1),
            CardRows(apps: 3, limits: 3, moreApps: 2, moreLimits: 1),
            CardRows(apps: 3, limits: 3),
        ])
    }

    @Test func aCardShowsAtMostSixAppsAndCountsTheRest() {
        #expect(CardRows.choices(apps: 9, limits: 1).first == CardRows(apps: 6, limits: 1, moreApps: 3))
        #expect(CardRows.choices(apps: 1, limits: 9).first == CardRows(apps: 1, limits: 9))
    }

    // MARK: Last hour

    @Test func theLastHourCountsTheShareOfEachBlockInIt() {
        let window = DateInterval(start: at(15, 0), end: at(16, 0))
        let use = RecentUse(blocks: [block(game, at(14, 50), at(15, 10)), block(video, at(15, 20), at(15, 45)),
                                     block(game, at(15, 50), at(15, 55)), block(video, at(12, 0), at(13, 0))], window: window)
        #expect(use.items == [.init(id: video, minutes: 25), .init(id: game, minutes: 15)])
        #expect(use.minutes == 40)
    }

    @Test func theLastHourReachesPastMidnight() {
        let window = DateInterval(start: at(23, 20), end: at(24, 20))
        let use = RecentUse(blocks: [block(game, at(23, 30), at(23, 40)), block(game, at(24, 5), at(24, 10))], window: window)
        #expect(use.items == [.init(id: game, minutes: 15)])
    }

    @Test func aBrowsersTimeOnASiteIsTheSites() {
        var safari = block(browser, at(15, 0), at(15, 20))
        safari.siteSeconds = [site: 15 * 60]
        let use = RecentUse(blocks: [safari, block(site, at(15, 0), at(15, 15))],
                            window: DateInterval(start: at(15, 0), end: at(16, 0)))
        #expect(use.items == [.init(id: site, minutes: 15), .init(id: browser, minutes: 5)])
        #expect(use.minutes == 20)
    }

    @Test func theLastHourLeavesOutHiddenAppsAndMomentsAndNeverPassesAnHour() {
        let window = DateInterval(start: at(15, 0), end: at(16, 0))
        let hidden = RecentUse(blocks: [block(game, at(15, 0), at(15, 30)), block(video, at(15, 0), at(15, 0), seconds: 20)],
                               window: window) { $0 != game }
        #expect(hidden.items.isEmpty)
        #expect(hidden.minutes == 0)
        let both = RecentUse(blocks: [block(game, at(15, 0), at(16, 0)), block(video, at(15, 0), at(16, 0))], window: window)
        #expect(both.minutes == 60)
    }

    @Test func theCardShowsTheLastHourWhenItHasUse() {
        let use = RecentUse.forCard(blocks: [block(game, at(9, 0), at(10, 0)), block(video, at(15, 30), at(15, 40))],
                                    lastUsed: at(15, 40), dayStart: at(0, 0), now: at(16, 0))
        #expect(!use.isToday)
        #expect(use.items == [.init(id: video, minutes: 10)])
    }

    @Test func theCardShowsTodayWhenThePhoneWasntUsedInTheLastHour() {
        let blocks = [block(video, at(-1, 0), at(-1, 30)), block(game, at(9, 0), at(10, 0)),
                      block(video, at(12, 0), at(12, 20)), block(browser, at(13, 30), at(13, 30), seconds: 20)]
        for lastUsed in [at(13, 30), nil] {
            let use = RecentUse.forCard(blocks: blocks, lastUsed: lastUsed, dayStart: at(0, 0), now: at(16, 0))
            #expect(use.isToday)
            #expect(use.items == [.init(id: game, minutes: 60), .init(id: video, minutes: 20)])
        }
    }

    @Test func aFewSecondsOfUseStaysOnTheLastHour() {
        let blocks = [block(game, at(9, 0), at(10, 0)), block(video, at(15, 29), at(15, 30), seconds: 8)]
        let use = RecentUse.forCard(blocks: blocks, lastUsed: at(15, 30), dayStart: at(0, 0), now: at(16, 0))
        #expect(!use.isToday)
        #expect(use.items == [.init(id: video, minutes: 0)])
        #expect(use.minutes == 0)
        #expect(!use.isUnknown)
    }

    @Test func useThatNoAppClaimedStaysOnTheLastHour() {
        let use = RecentUse.forCard(blocks: [block(game, at(9, 0), at(10, 0))], lastUsed: at(15, 30),
                                    dayStart: at(0, 0), now: at(16, 0))
        #expect(!use.isToday)
        #expect(use.items.isEmpty)
        #expect(use.isUnknown)
    }

    @Test func brieflyUsedAppsAreLeftOutBesideLongerOnes() {
        let blocks = [block(game, at(15, 0), at(15, 10)), block(video, at(15, 29), at(15, 30), seconds: 8)]
        let use = RecentUse.forCard(blocks: blocks, lastUsed: at(15, 30), dayStart: at(0, 0), now: at(16, 0))
        #expect(use.items == [.init(id: game, minutes: 10)])
    }

    // MARK: Limits

    func meters(_ limits: [AppLimit], used: [Int], budgets: [Int?]) -> (allApps: LimitMeter?, others: [LimitMeter]) {
        var policy = Policy(kidID: UUID())
        policy.limits = limits
        var plan = EnforcementPlan()
        for (limit, (used, budget)) in zip(limits, zip(used, budgets)) {
            plan.used[limit.id] = used
            plan.budgets[limit.id] = budget
            if let budget, used >= budget { plan.exhaustedLimits.insert(limit.id) }
        }
        return LimitMeter.forCard(policy: policy, plan: plan)
    }

    @Test func aCardShowsTheAllAppsLimitAndTheOthersLeastLeftFirst() {
        let all = AppLimit(name: "All apps", items: [], allApps: true, minutes: 180, goal: LimitGoal(minutes: 150))
        let games = AppLimit(name: "Games", items: [game], minutes: 60)
        let shows = AppLimit(name: "Shows", items: [video], minutes: 90)
        let music = AppLimit(name: "Music", items: [browser], minutes: 30)
        let (main, others) = meters([games, all, shows, music], used: [10, 112, 70, 0], budgets: [60, 180, 90, 30])
        #expect(main?.name == "All apps")
        #expect(main?.left == 68)
        #expect(main?.goal == 150)
        #expect(main?.isPastGoal == false)
        #expect(others.map(\.name) == ["Shows", "Music", "Games"])
        #expect(others.map(\.left) == [20, 30, 50])
    }

    @Test func limitsWithTheSameTimeLeftKeepThePolicysOrder() {
        let limits = (1...6).map { AppLimit(name: "\($0)", items: [game], minutes: 60) }
        let others = meters(limits, used: [60, 10, 70, 10, 60, 10], budgets: Array(repeating: 60, count: 6)).others
        #expect(others.map(\.name) == ["1", "3", "5", "2", "4", "6"])
    }

    @Test func aCardLeavesOutLimitsThatAreOffOrLiftedToday() {
        let games = AppLimit(name: "Games", items: [game], minutes: 60, enabled: false)
        let shows = AppLimit(name: "Shows", items: [video], minutes: 60)
        let music = AppLimit(name: "Music", items: [browser], minutes: 60)
        #expect(meters([games, shows, music], used: [50, 50, 10], budgets: [60, nil, 60]).others.map(\.name) == ["Music"])
    }

    @Test func aGoalShowsOnlyBelowTodaysMinutes() {
        let all = AppLimit(name: "All apps", items: [], allApps: true, minutes: 120, goal: LimitGoal(minutes: 90))
        #expect(meters([all], used: [100], budgets: [120]).allApps?.isPastGoal == true)
        // Adapted all the way down to the goal.
        #expect(meters([all], used: [10], budgets: [90]).allApps?.goal == nil)
    }

    @Test func aLimitLiftedForTodayHasNothingLeftToCount() {
        let all = AppLimit(name: "All apps", items: [], allApps: true, minutes: 120)
        let games = AppLimit(name: "Games", items: [game], minutes: 60)
        let (main, others) = meters([all, games], used: [130, 70], budgets: [nil, nil])
        #expect(main?.budget == nil)
        #expect(main?.left == nil)
        #expect(main?.isUsedUp == false)
        #expect(others.isEmpty)
    }

    @Test func aUsedUpLimitComesFirstAndRulesOffShowNone() {
        let games = AppLimit(name: "Games", items: [game], minutes: 60)
        let shows = AppLimit(name: "Shows", items: [video], minutes: 60)
        let (main, others) = meters([games, shows], used: [59, 60], budgets: [60, 60])
        #expect(main == nil)
        #expect(others.map(\.name) == ["Shows", "Games"])
        #expect(others.map(\.isUsedUp) == [true, false])
        var off = Policy(kidID: UUID())
        off.enabled = false
        off.limits = [games]
        #expect(LimitMeter.forCard(policy: off, plan: EnforcementPlan()).others.isEmpty)
    }

    // MARK: Up next

    /// Bedtime 21:00–07:00 every day, Skiing Sat 9–15, Swimming Sat 14–16 (below it).
    func policy() -> Policy {
        var policy = Policy(kidID: UUID())
        policy.enabled = true
        policy.downtime = [DowntimeWindow(name: "Bedtime", startMinute: 21 * 60, endMinute: 7 * 60)]
        policy.schedule = Schedule(modes: [
            ScheduleMode(name: "Skiing", times: [ModeTime(startMinute: 9 * 60, endMinute: 15 * 60, weekdays: [7])]),
            ScheduleMode(name: "Swimming", times: [ModeTime(startMinute: 14 * 60, endMinute: 16 * 60, weekdays: [7])]),
        ])
        return policy
    }

    func next(_ policy: Policy, _ date: Date) -> UpNext? {
        let now = policy.schedule.now(at: date, location: nil, places: [], calendar: utc)
        return UpNext.next(policy: policy, now: now, at: date, calendar: utc)
    }

    @Test func theNextChangeIsTheSoonestDowntimeOrPolicy() {
        #expect(next(policy(), at(8, 0)) == UpNext(kind: .policyStarts, name: "Skiing", at: at(9, 0)))
        #expect(next(policy(), at(17, 0)) == UpNext(kind: .downtimeStarts, name: "Bedtime", at: at(21, 0)))
        #expect(next(policy(), at(22, 0)) == UpNext(kind: .downtimeEnds, name: "Bedtime", at: at(31, 0)))
        #expect(next(policy(), at(6, 0)) == UpNext(kind: .downtimeEnds, name: "Bedtime", at: at(7, 0)))
    }

    @Test func aPolicyBelowTheOneOnTakesOverWhenThatEnds() {
        #expect(next(policy(), at(10, 0)) == UpNext(kind: .policyStarts, name: "Swimming", at: at(15, 0)))
        #expect(next(policy(), at(14, 30)) == UpNext(kind: .policyStarts, name: "Swimming", at: at(15, 0)))
        // Over before the one above it is: it never takes effect.
        var covered = policy()
        covered.schedule.modes[1].times[0].endMinute = 15 * 60
        #expect(next(covered, at(10, 0))?.name == "Bedtime")
        // Above the one that's on: at its own start.
        var above = policy()
        above.schedule.modes.swapAt(0, 1)
        #expect(next(above, at(10, 0)) == UpNext(kind: .policyStarts, name: "Swimming", at: at(14, 0)))
    }

    @Test func aPolicyCoveredByAnOverrideIsNextWhenItEnds() {
        var overridden = policy()
        overridden.schedule.override = PolicyOverride(policy: UUID(), name: "Homework", start: at(7, 30), end: nil, by: "A parent")
        #expect(next(overridden, at(8, 0))?.name == "Bedtime")
        overridden.schedule.override?.end = at(8, 30)
        #expect(next(overridden, at(8, 0)) == UpNext(kind: .policyStarts, name: "Skiing", at: at(9, 0)))
        overridden.schedule.override?.end = at(10, 0)
        #expect(next(overridden, at(8, 0)) == UpNext(kind: .policyStarts, name: "Skiing", at: at(10, 0)))
    }

    @Test func aPolicyForAPlaceThePhoneIsntAtDoesntTakeOver() {
        var elsewhere = policy()
        elsewhere.schedule.modes[0].geofence = ModeGeofence(place: UUID())
        // Skiing is on but the phone isn't there, so Swimming starts at its own time.
        #expect(next(elsewhere, at(10, 0)) == UpNext(kind: .policyStarts, name: "Swimming", at: at(14, 0)))
    }

    @Test func downtimeForSomeAppsIsntNext() {
        var some = policy()
        some.schedule = Schedule()
        some.downtime.append(DowntimeWindow(name: "Homework", startMinute: 16 * 60, endMinute: 18 * 60, items: [UUID()]))
        #expect(next(some, at(15, 0))?.name == "Bedtime")
        #expect(next(some, at(17, 0))?.name == "Bedtime")
    }

    @Test func nothingIsNextWithRulesOffOrNothingWithinADay() {
        var off = policy()
        off.enabled = false
        #expect(next(off, at(8, 0)) == nil)
        var weekly = policy()
        weekly.downtime = []
        #expect(next(weekly, at(17, 0)) == nil)
    }

    // MARK: Warnings

    @Test func aWaitingChangeWarnsOnceAndQuietIssuesDont() {
        let since = at(15, 0)
        let late = HealthIssue.changeNotReceived(since: since, grant: nil)
        let waiting = [PolicyDelivery.Waiting(since: since, grant: nil)]
        #expect(HealthEvaluator.cardWarnings([], waiting: waiting) == [late])
        #expect(HealthEvaluator.cardWarnings([.lowPowerMode, .outdatedBuild, late], waiting: waiting) == [late, .outdatedBuild])
        #expect(HealthEvaluator.cardWarnings([.lowPowerMode, .backlog(60)], waiting: []).isEmpty)
    }
}
