import Foundation
import Testing
@testable import ThymeCore

struct LimitGoalTests {
    let kid = testKid.id
    let app = TrackedItem(kidID: testKid.id, kind: .app, identifier: "com.example.photos", name: "Photos", firstSeen: at(0, 0))

    /// 60 minutes, goal 30, −15 when missed, +10 when met.
    func policy(weekdays: [Int: Int] = [:]) -> Policy {
        Policy(kidID: kid, limits: [AppLimit(name: "Photos", items: [app.id], minutes: 60, weekdayMinutes: weekdays,
                                             goal: LimitGoal(minutes: 30, failDecrement: 15, successIncrement: 10))])
    }

    /// Runs the days from `testDay` (a Saturday), one per entry of `used`; nil is a day without data.
    func run(_ policy: Policy, _ used: [Int?], state: inout LimitGoalState) -> [LimitGoalDay] {
        var days: [LimitGoalDay] = []
        for (index, minutes) in used.enumerated() {
            let day = testDay.adding(days: index, calendar: utc)
            days += state.judgeDays(before: day, kidID: kid)
            if let minutes {
                state.observe(policy, used: [policy.limits[0].id: minutes], now: day.start(in: utc), calendar: utc)
            }
        }
        return days + state.judgeDays(before: testDay.adding(days: used.count, calendar: utc), kidID: kid)
    }

    @Test func missedDaysLowerTheLimitToTheGoalAndMetDaysRaiseItBack() {
        var state = LimitGoalState()
        let days = run(policy(), [31, 50, 45, 30, 0, 5, 12], state: &state)
        #expect(days.map(\.isMet) == [false, false, false, true, true, true, true])
        #expect(days.map(\.adaptedMinutes) == [60, 45, 30, 30, 40, 50, 60])
        #expect(days.map(\.nextMinutes) == [45, 30, 30, 40, 50, 60, 60])
        #expect(state.reduction(for: policy().limits[0]) == 0)  // another goal
    }

    @Test func aDayWithoutDataChangesNothingAndIsNotJudged() {
        let policy = policy()
        var state = LimitGoalState()
        let days = run(policy, [40, nil, nil, 40], state: &state)
        #expect(days.map(\.day) == [testDay, testDay.adding(days: 3, calendar: utc)])
        #expect(days.map(\.nextMinutes) == [45, 30])
        #expect(state.judgeDays(before: testDay.adding(days: 9, calendar: utc), kidID: kid).isEmpty)
    }

    @Test func theDaysLastCountIsJudgedOnce() {
        let policy = policy()
        let id = policy.limits[0].id
        var state = LimitGoalState()
        state.observe(policy, used: [id: 10], now: at(9, 0), calendar: utc)
        state.observe(policy, used: [id: 40], now: at(20, 0), calendar: utc)
        #expect(state.judgeDays(before: testDay, kidID: kid).isEmpty)
        let next = testDay.adding(days: 1, calendar: utc)
        #expect(state.judgeDays(before: next, kidID: kid).map(\.usedMinutes) == [40])
        // The clock set back a day.
        state.observe(policy, used: [id: 50], now: at(21, 0), calendar: utc)
        #expect(state.judgeDays(before: next, kidID: kid).isEmpty)
        #expect(state.reduction(for: policy.limits[0]) == 15)
    }

    @Test func aLimitOffOrWithoutItsGoalIsNotJudged() {
        for change: (inout Policy) -> Void in [{ $0.enabled = false }, { $0.limits[0].enabled = false },
                                               { $0.limits[0].goal = nil }, { $0.limits = [] }] {
            let policy = policy()
            var off = policy
            change(&off)
            var state = LimitGoalState()
            state.observe(policy, used: [policy.limits[0].id: 40], now: at(9, 0), calendar: utc)
            // The Enforcer observes only then: also once the policy's last goal is gone.
            #expect(state.isConcerned(by: off))
            state.observe(off, used: [policy.limits[0].id: 40], now: at(10, 0), calendar: utc)
            #expect(state.isConcerned(by: off) == off.limits.contains { $0.goal != nil })
            #expect(state.judgeDays(before: testDay.adding(days: 1, calendar: utc), kidID: kid).isEmpty)
        }
    }

    @Test func theSameCutComesOffEveryWeekday() {
        // Saturday 2 h, Sunday 20 min (under the goal).
        let policy = policy(weekdays: [7: 120, 1: 20])
        var state = LimitGoalState()
        _ = run(policy, [100], state: &state)
        let limit = policy.adapted { state.reduction(for: $0) }.limits[0]
        #expect(limit.minutes(on: 2) == 45 && limit.minutes(on: 7) == 105 && limit.minutes(on: 1) == 20)
        #expect(policy.limits[0].largestReduction == 90)
    }

    @Test func editingTheLimitKeepsItsPlaceAndANewGoalStartsOver() {
        var policy = policy()
        var state = LimitGoalState()
        let days = run(policy, [40, 40], state: &state)
        // Limit lowered to 40: at most 10 can come off, so a met day takes effect at once.
        policy.limits[0].minutes = 40
        state.observe(policy, used: [policy.limits[0].id: 0], now: at(48, 0), calendar: utc)
        let next = state.judgeDays(before: testDay.adding(days: 3, calendar: utc), kidID: kid)
        #expect(next.map(\.adaptedMinutes) == [30] && next.map(\.nextMinutes) == [40])

        var restarted = policy.limits[0]
        #expect(days.reduction(for: restarted, on: testDay.adding(days: 2, calendar: utc)) == 30)
        restarted.goal = LimitGoal(minutes: 30)
        #expect(state.reduction(for: restarted) == 0)
        #expect(days.reduction(for: restarted, on: testDay.adding(days: 2, calendar: utc)) == 0)
    }

    @Test func parentsPhonesWorkOutTheKidPhonesLimitForAnyDay() {
        let policy = policy()
        let limit = policy.limits[0]
        var state = LimitGoalState()
        let days = run(policy, [40, 50, 10], state: &state)
        func adapted(_ offset: Int) -> Int {
            limit.adapted(60, reduction: days.reduction(for: limit, on: testDay.adding(days: offset, calendar: utc)))
        }
        #expect([0, 1, 2, 3, 8].map(adapted) == [60, 45, 30, 40, 40])
        #expect(days.reduction(for: limit, on: testDay.adding(days: 3, calendar: utc)) == state.reduction(for: limit))
        #expect(days.history(of: limit.id).map(\.usedMinutes) == [10, 50, 40])
        #expect(days.history(of: UUID()).isEmpty)
    }

    @Test func thePlanEnforcesTheAdaptedLimit() {
        let policy = policy()
        func plan(_ reduction: Int) -> EnforcementPlan {
            EnforcementPlanner.plan(policy: policy.adapted { _ in reduction }, items: [app.id: app],
                                    usage: [app.id: 46 * 60], state: EnforcementDayState(day: testDay), now: at(12, 0),
                                    calendar: utc)
        }
        #expect(plan(0).exhaustedLimits.isEmpty)
        #expect(plan(15).exhaustedLimits == [policy.limits[0].id])
        #expect(plan(15).budgets[policy.limits[0].id] == 45)
    }

    @Test func storesAndOldPoliciesDecode() throws {
        let policy = policy()
        #expect(try JSONDecoder.thyme.decode(Policy.self, from: JSONEncoder.thyme.encode(policy)).limits == policy.limits)
        let json = #"{"id":"\#(UUID())","name":"Social","items":[],"minutes":30}"#
        #expect(try JSONDecoder.thyme.decode(AppLimit.self, from: Data(json.utf8)).goal == nil)
        var state = LimitGoalState()
        let days = run(policy, [40, 20], state: &state)
        #expect(try JSONDecoder.thyme.decode(LimitGoalState.self, from: JSONEncoder.thyme.encode(state)) == state)
        #expect(try JSONDecoder.thyme.decode([LimitGoalDay].self, from: JSONEncoder.thyme.encode(days)) == days)
    }

    @Test func changeHistorySaysWhatChanged() {
        let old = policy()
        func details(_ change: (inout AppLimit) -> Void) -> [String] {
            var new = old
            change(&new.limits[0])
            return PolicyEdit.between(old, new).flatMap { $0.describe { _ in "Photos" }.details }
        }
        #expect(details { $0.goal = nil } == ["Removed its goal"])
        #expect(details { $0.goal?.minutes = 20 }
            == ["Goal 30 min (−15 min when missed, +10 min when met) → 20 min (−15 min when missed, +10 min when met)"])
        #expect(details { $0.goal = LimitGoal(minutes: 30) }
            == ["Started over with goal 30 min (−10 min when missed, +5 min when met)"])
    }

    @Test func sampleGoalsHaveBothResults() {
        let sample = SampleData.goals(kid: testKid, policy: Policy(kidID: kid), now: at(12, 0), calendar: utc)
        #expect(sample.days.count == 13 && Set(sample.days.map(\.isMet)) == [true, false])
        #expect(sample.days.reduction(for: sample.policy.limits[0], on: testDay) > 0)
        let again = SampleData.goals(kid: testKid, policy: sample.policy, now: at(13, 0), calendar: utc)
        #expect(again.policy == sample.policy && again.days == sample.days)
    }
}
