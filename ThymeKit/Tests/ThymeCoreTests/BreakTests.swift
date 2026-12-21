import Foundation
import Testing
@testable import ThymeCore

/// Breaks from a family policy's utilization (PLAN.md "Utilization").
struct BreakTests {
    let kid = testKid.id
    let instagram = TrackedItem(kidID: testKid.id, kind: .app, identifier: "com.burbn.instagram", category: "Social",
                                firstSeen: dayStart)
    let messages = TrackedItem(kidID: testKid.id, kind: .app, identifier: "com.apple.MobileSMS", category: "Social",
                               firstSeen: dayStart)
    var items: [UUID: TrackedItem] { Dictionary(uniqueKeysWithValues: [instagram, messages].map { ($0.id, $0) }) }
    var policy: Policy { Policy(kidID: kid, alwaysAllowed: [messages.id]) }
    /// 75% of any hour.
    let rule = Utilization(percent: 75, windowMinutes: 60)

    /// Wakes a minute apart through each stretch of `app`'s use, as the wake alarm gives them: `(start, minutes)` from
    /// noon, after a wake at noon with no use. Returns the state and when each break started.
    func use(_ stretches: [(start: Int, minutes: Int)], app: UUID? = nil, rule: Utilization? = nil,
             state: EnforcementDayState? = nil, usage: [UUID: Double] = [:]) -> (state: EnforcementDayState, breaks: [Date]) {
        let rule = rule ?? self.rule
        var state = state ?? EnforcementDayState(day: testDay)
        var usage = usage
        var breaks: [Date] = []
        if state.breaks.lastAt == nil {
            EnforcementPlanner.trackBreaks(policy: policy, utilization: rule, items: items, usage: usage, state: &state,
                                           now: at(12, 0))
        }
        for stretch in stretches {
            for minute in 1...stretch.minutes {
                usage[app ?? instagram.id, default: 0] += 60
                let now = at(12, stretch.start + minute)
                if EnforcementPlanner.trackBreaks(policy: policy, utilization: rule, items: items, usage: usage,
                                                  state: &state, now: now) {
                    breaks.append(now)
                }
            }
        }
        return (state, breaks)
    }

    func plan(_ state: EnforcementDayState, at date: Date, policy: Policy? = nil) -> EnforcementPlan {
        EnforcementPlanner.plan(policy: policy ?? self.policy, items: items, usage: [:], state: state, now: date,
                                calendar: utc)
    }

    @Test func fortyFiveMinutesInARowMeanAFifteenMinuteBreak() {
        let (state, breaks) = use([(0, 45)])
        #expect(breaks == [at(12, 45)])
        #expect(state.breaks.breakUntil == at(13, 0))
        let during = plan(state, at: at(12, 50))
        #expect(during.breakTime == DateInterval(start: at(12, 45), end: at(13, 0)))
        #expect(during.breakExceptions == [messages.id])
        #expect(plan(state, at: at(13, 0)).breakTime == nil)
    }

    @Test func aShortRestShortensTheBreak() {
        // 30 minutes, a 10-minute rest, 15 more: the hour up to 12:55 holds 45, and 15 minutes of it pass by 13:00.
        let (state, breaks) = use([(0, 30), (40, 15)])
        #expect(breaks == [at(12, 55)])
        #expect(state.breaks.breakUntil == at(13, 0))
    }

    @Test func useGoesOnAsOldUseLeavesTheWindow() {
        // After the break, use can go on while the hour's oldest use leaves it; the rest that followed it in the hour
        // before means the next break, as long as that rest.
        let (state, breaks) = use([(0, 45), (60, 60)])
        #expect(breaks == [at(12, 45), at(13, 45)])
        #expect(state.breaks.breakUntil == at(14, 0))
        // 30, 10 off, 15, the 5-minute break, then 30 in a row before the 10-minute rest leaves the hour.
        let (other, otherBreaks) = use([(0, 30), (40, 15), (60, 40)])
        #expect(otherBreaks == [at(12, 55), at(13, 30)])
        #expect(other.breaks.breakUntil == at(13, 40))
    }

    @Test func applesNumbersRoundingStartsNoTinyBreak() {
        // Wakes a little over the budget, while older use leaves the window, start nothing.
        var (state, _) = use([(0, 45)])
        var usage = [instagram.id: 45 * 60.0]
        for minute in 1...20 {
            usage[instagram.id]! += 60 + (minute == 5 ? 20 : 0)
            #expect(!EnforcementPlanner.trackBreaks(policy: policy, utilization: rule, items: items, usage: usage,
                                                    state: &state, now: at(13, minute)))
        }
    }

    @Test func belowTheBudgetThereIsNoBreak() {
        let (state, breaks) = use([(0, 40), (50, 4)])
        #expect(breaks.isEmpty)
        #expect(state.breaks.used(at: at(12, 54), windowMinutes: 60) == 44 * 60)
        #expect(use([(0, 59)], rule: Utilization(percent: 100, windowMinutes: 60)).breaks.isEmpty)
    }

    @Test func otherRulesAndWindows() {
        // Half of every 30 minutes: 15 on, 15 off.
        let half = Utilization(percent: 50, windowMinutes: 30)
        let (state, breaks) = use([(0, 15)], rule: half)
        #expect(breaks == [at(12, 15)])
        #expect(state.breaks.breakUntil == at(12, 30))
        #expect(half.summary == "50% of every 30 min")
        #expect(half.example == "15 min of use, then a 15 min break")
        #expect(Utilization(percent: 75, windowMinutes: 120).summary == "75% of every 2 hours")
        #expect(rule.summary == "75% of each hour")
        #expect(Utilization.unlimited.summary == "No limit")
        #expect(Utilization(percent: 5, windowMinutes: 15).example == "45 s of use, then a 14 min 15 s break")
    }

    @Test func alwaysAllowedUseDoesntCount() {
        let (state, breaks) = use([(0, 60)], app: messages.id)
        #expect(breaks.isEmpty)
        #expect(state.breaks.uses.isEmpty)
    }

    @Test func useDuringABreakDoesntCount() {
        // A grant let Instagram through during the break: after it, the window holds only the 45 before.
        let (state, breaks) = use([(0, 45), (50, 10), (60, 1)])
        #expect(breaks == [at(12, 45)])
        #expect(state.breaks.used(at: at(13, 1), windowMinutes: 60) == 45 * 60)
    }

    @Test func noUtilizationInEffectShieldsNothing() {
        var (state, _) = use([(0, 45)])
        #expect(plan(state, at: at(12, 50)).breakTime != nil)
        // The policy in effect changed to one without (another mode, or 100%): the break is lifted.
        var usage = [instagram.id: 45 * 60.0]
        usage[instagram.id]! += 0.5
        EnforcementPlanner.trackBreaks(policy: policy, utilization: nil, items: items, usage: usage, state: &state,
                                       now: at(12, 50))
        #expect(plan(state, at: at(12, 51)).breakTime == nil)
        // A policy that's off takes no breaks.
        var off = policy
        off.enabled = false
        #expect(plan(use([(0, 45)]).state, at: at(12, 50), policy: off).breakTime == nil)
    }

    @Test func theWindowCarriesPastMidnight() {
        var state = EnforcementDayState(day: testDay)
        let night = utc.date(byAdding: .day, value: 1, to: dayStart)!
        func wake(_ seconds: Double, _ minutesFromMidnight: Int, day: DayKey) -> Bool {
            state = EnforcementDayState.current(state, day: day, calendar: utc)
            return EnforcementPlanner.trackBreaks(policy: policy, utilization: rule, items: items,
                                                  usage: [instagram.id: seconds], state: &state,
                                                  now: night.addingTimeInterval(Double(minutesFromMidnight) * 60))
        }
        let tomorrow = DayKey(year: 2026, month: 11, day: 15)
        // 23:30 to midnight: 30 minutes today.
        _ = wake(10 * 3600, -30, day: testDay)
        for minute in 1...30 { #expect(!wake(10 * 3600 + Double(minute) * 60, -30 + minute, day: testDay)) }
        // Apple's count starts again at midnight; the hour doesn't.
        var started: Int?
        for minute in 1...20 where started == nil {
            if wake(Double(minute) * 60, minute, day: tomorrow) { started = minute }
        }
        #expect(started == 15)
        #expect(state.breaks.breakUntil == night.addingTimeInterval(30 * 60))
        #expect(plan(state, at: night.addingTimeInterval(20 * 60)).breakTime?.end == night.addingTimeInterval(30 * 60))
    }

    @Test func theFirstWakeOnlyTakesTheCount() {
        // A phone that starts tracking late in the day doesn't put the day's use into the last hour.
        var state = EnforcementDayState(day: testDay)
        #expect(!EnforcementPlanner.trackBreaks(policy: policy, utilization: rule, items: items,
                                                usage: [instagram.id: 5 * 3600], state: &state, now: at(12, 0)))
        #expect(state.breaks.uses.isEmpty)
        // Apple's count restarting lower starts nothing either.
        #expect(!EnforcementPlanner.trackBreaks(policy: policy, utilization: rule, items: items,
                                                usage: [instagram.id: 60], state: &state, now: at(12, 1)))
        #expect(state.breaks.uses.isEmpty)
    }

    @Test func noBreakIsLongerThanTheRulesRest() {
        // 40 minutes reported at once at a wake a minute after the last, at 50% of 30 minutes: only the minute between
        // the wakes counts, so no break, then or at a wake with no new use (packed into that minute, the 40 would have
        // kept the window full until 12:30).
        let half = Utilization(percent: 50, windowMinutes: 30)
        var state = EnforcementDayState(day: testDay)
        EnforcementPlanner.trackBreaks(policy: policy, utilization: half, items: items, usage: [:], state: &state,
                                       now: at(12, 0))
        #expect(!EnforcementPlanner.trackBreaks(policy: policy, utilization: half, items: items,
                                                usage: [instagram.id: 40 * 60], state: &state, now: at(12, 1)))
        #expect(state.breaks.used(at: at(12, 1), windowMinutes: 30) == 60)
        #expect(!EnforcementPlanner.trackBreaks(policy: policy, utilization: half, items: items,
                                                usage: [instagram.id: 40 * 60], state: &state, now: at(12, 16)))
        // 5% of 4 hours, used without a rest: 12 minutes, then 3 h 48 min, its rest exactly; no schedule to cut it.
        let five = Utilization(percent: 5, windowMinutes: 240)
        let (long, breaks) = use([(0, 12)], rule: five)
        #expect(breaks == [at(12, 12)])
        #expect(long.breaks.breakUntil == at(16, 0))
        #expect(BreakTracker.longest(five) == 228 * 60)
    }

    @Test func lateNumbersSpreadOverTheGap() {
        // Ten minutes of use reported at a wake two minutes after the last: only the two minutes between the wakes count.
        let (state, _) = use([(0, 1)])
        var next = state
        EnforcementPlanner.trackBreaks(policy: policy, utilization: rule, items: items,
                                       usage: [instagram.id: 11 * 60], state: &next, now: at(12, 3))
        #expect(next.breaks.uses.last == BreakTracker.Use(start: at(12, 1), end: at(12, 3), seconds: 2 * 60))
        #expect(next.breaks.used(at: at(12, 3), windowMinutes: 60) == 3 * 60)
        #expect(next.breaks.used(at: at(13, 2), windowMinutes: 60) == 60)
        // The count went on from the reported total: the next minute's use is a minute.
        EnforcementPlanner.trackBreaks(policy: policy, utilization: rule, items: items,
                                       usage: [instagram.id: 12 * 60], state: &next, now: at(12, 4))
        #expect(next.breaks.uses.last?.seconds == 60)
    }

    @Test func aGrantDuringTheBreakLiftsIt() {
        var (state, _) = use([(0, 45)])
        let request = TimeRequest(kidID: kid, itemID: nil, reason: .breakTime, minutes: 5, at: at(12, 48))
        state.grants.append(AppliedGrant(grant: TimeGrant(request: request, approved: true, minutes: 5, at: at(12, 50), by: "Mom"),
                                         appliedAt: at(12, 50)))
        #expect(plan(state, at: at(12, 52)).breakTime == nil)
        #expect(plan(state, at: at(12, 56)).breakTime != nil)

        // One for an app lets only that app through.
        var (other, _) = use([(0, 45)])
        let forApp = TimeRequest(kidID: kid, itemID: instagram.id, reason: .breakTime, minutes: 5, at: at(12, 48))
        other.grants.append(AppliedGrant(grant: TimeGrant(request: forApp, approved: true, minutes: nil, at: at(12, 50), by: "Mom"),
                                         appliedAt: at(12, 50)))
        #expect(plan(other, at: at(12, 52)).breakExceptions == [messages.id, instagram.id])
    }

    @Test func oneMoreMinuteIsOncePerBreak() {
        var (state, _) = use([(0, 45)])
        #expect(state.canTakeExtraMinute(itemID: nil, reason: .breakTime))
        state.extraMinutes.append(ExtraMinute(itemID: nil, reason: .breakTime, at: at(12, 50)))
        #expect(!state.canTakeExtraMinute(itemID: nil, reason: .breakTime))
        #expect(plan(state, at: at(12, 50, 30)).breakTime == nil)
        #expect(plan(state, at: at(12, 51, 30)).breakTime != nil)
        // The next break starts the count again.
        state.breaks.breakStart = at(14, 0)
        state.breaks.breakUntil = at(14, 15)
        #expect(state.canTakeExtraMinute(itemID: nil, reason: .breakTime))
    }

    @Test func breaksSitBesideDowntimeAndLimits() {
        let (state, _) = use([(0, 45)])
        var policy = self.policy
        policy.downtime = [DowntimeWindow(name: "Lunch", startMinute: 12 * 60 + 50, endMinute: 13 * 60 + 30)]
        policy.limits = [AppLimit(name: "Social", items: [instagram.id], minutes: 0)]
        let both = plan(state, at: at(12, 55), policy: policy)
        #expect(both.downtime != nil)
        #expect(both.breakTime != nil)
        #expect(both.exhaustedLimits == Set(policy.limits.map(\.id)))
    }

    @Test func aBreakEndsByTheScheduleChange() {
        // A mode at 25% of 2 hours ends at 13:00; its break, due to run to 14:00, ends then.
        let quarter = Utilization(percent: 25, windowMinutes: 120)
        var state = EnforcementDayState(day: testDay)
        var usage: [UUID: Double] = [:]
        var started: Date?
        for minute in 0...40 where started == nil {
            usage[instagram.id] = Double(minute) * 60
            if EnforcementPlanner.trackBreaks(policy: policy, utilization: quarter, ruleEnds: at(13, 0), items: items,
                                              usage: usage, state: &state, now: at(12, minute)) {
                started = at(12, minute)
            }
        }
        #expect(started == at(12, 30))
        #expect(state.breaks.breakUntil == at(13, 0))
        #expect(state.breaks.breakEnd(at: at(12, 30), rule: quarter) == at(14, 0))
        // At its end Default's 75% of an hour is in effect, which the 30 minutes don't fill: no new break.
        #expect(!EnforcementPlanner.trackBreaks(policy: policy, utilization: rule, items: items, usage: usage,
                                                state: &state, now: at(13, 0)))
        #expect(plan(state, at: at(13, 0)).breakTime == nil)
        // The same rule after the change: the break starts again with no new use, to its own end.
        var same = state
        same.breaks.rule = quarter
        same.breaks.breakUntil = at(13, 0)
        #expect(EnforcementPlanner.trackBreaks(policy: policy, utilization: quarter, items: items, usage: usage,
                                               state: &same, now: at(13, 0)))
        #expect(same.breaks.breakUntil == at(14, 0))
    }

    @Test func anotherRuleDuringABreakDecidesAfresh() {
        // 75% of an hour, on a break until 13:00; a stricter 50% of an hour comes at 12:50 with no new use.
        var (state, _) = use([(0, 45)])
        let usage = [instagram.id: 45 * 60.0]
        let half = Utilization(percent: 50, windowMinutes: 60)
        #expect(EnforcementPlanner.trackBreaks(policy: policy, utilization: half, items: items, usage: usage,
                                               state: &state, now: at(12, 50)))
        #expect(state.breaks.breakStart == at(12, 50))
        // The hour must let go of 15 minutes more of use: until 13:15.
        #expect(state.breaks.breakUntil == at(13, 15))
        // A gentler one: the hour up to 12:52 holds less than 90%'s 54 minutes, so the break ends.
        #expect(!EnforcementPlanner.trackBreaks(policy: policy, utilization: Utilization(percent: 90), items: items,
                                                usage: usage, state: &state, now: at(12, 52)))
        #expect(plan(state, at: at(12, 53)).breakTime == nil)
    }

    @Test func theRetiredBreakRuleIsntEnforced() {
        var old = policy
        old.breaks = BreakRule(useMinutes: 45, breakMinutes: 15)
        var state = EnforcementDayState(day: testDay)
        var usage: [UUID: Double] = [:]
        for minute in 0...60 {
            usage[instagram.id] = Double(minute) * 60
            #expect(!EnforcementPlanner.trackBreaks(policy: old, utilization: nil, items: items, usage: usage,
                                                    state: &state, now: at(12, minute)))
        }
    }

    @Test func oldStateFilesStillLoad() throws {
        let state = try JSONDecoder().decode(EnforcementDayState.self, from: JSONEncoder().encode(["day": testDay]))
        #expect(state.breaks == BreakTracker())
        // The stretch tracker's file: its break carries on, with no rule until the next wake.
        let old: [String: Any] = ["stretchStartSeconds": 60, "lastSeconds": 600,
                                  "breakStart": at(12, 0).timeIntervalSinceReferenceDate,
                                  "breakUntil": at(12, 15).timeIntervalSinceReferenceDate]
        let tracker = try JSONDecoder().decode(BreakTracker.self, from: JSONSerialization.data(withJSONObject: old))
        #expect(tracker.lastSeconds == 600)
        #expect(tracker.breakUntil == at(12, 15))
        #expect(tracker.rule == nil)
        #expect(tracker.uses.isEmpty)
    }

    @Test func theHistoryStillNamesOldBreakChanges() {
        var new = policy
        new.breaks = BreakRule(useMinutes: 45, breakMinutes: 15)
        let edits = PolicyEdit.between(policy, new)
        #expect(edits == [.breaks(from: BreakRule(enabled: false), to: new.breaks)])
        #expect(edits[0].describe { _ in "" } == ("Turned breaks on", ["15 min after 45 min of use"]))
    }

    /// Saved with rulesets: the first one's breaks are the policy's, off included; one saved before rulesets had their
    /// own keeps the policy's.
    @Test func breaksSavedWithRulesetsAreTheFirstOnes() throws {
        var policy = self.policy
        policy.breaks = BreakRule(useMinutes: 45, breakMinutes: 15)
        func decode(_ sets: [[String: Any]]) throws -> Policy {
            var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(policy)) as? [String: Any])
            json["ruleSets"] = sets
            return try JSONDecoder().decode(Policy.self, from: JSONSerialization.data(withJSONObject: json))
        }
        let id = UUID().uuidString
        let off: [String: Any] = ["enabled": false, "useMinutes": 45, "breakMinutes": 15]
        #expect(try decode([["id": id, "name": "Weekday", "breaks": off]]).breaks?.enabled == false)
        #expect(try decode([["id": id, "name": "Weekday"]]).breaks == policy.breaks)
    }
}

/// A family policy's utilization: saved, merged and found in effect.
struct UtilizationTests {
    @Test func policiesSavedWithoutOneHaveNoLimit() throws {
        let policy = FamilyPolicy(name: "School")
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(policy)) as? [String: Any])
        #expect(json["utilization"] != nil)
        json["utilization"] = nil
        let decoded = try JSONDecoder().decode(FamilyPolicy.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded.utilization == .unlimited)
        #expect(!decoded.utilization.isLimited)
    }

    @Test func mergingKeepsTheOtherParentsUtilization() {
        let base = FamilyPolicy(name: "School", updatedAt: at(9, 0))
        // This phone renamed it; the other parent set 75% meanwhile.
        let ours = base.renamed("Schoolday", at: at(9, 5))!
        let server = base.setting(utilization: Utilization(percent: 75), at: at(9, 2))
        let saved = FamilyPolicy.toSave(ours, base: base, server: server, now: at(9, 5))
        #expect(saved.name == "Schoolday")
        #expect(saved.utilization == Utilization(percent: 75))
        // Both changed it: ours, the later save, wins.
        let mine = base.setting(utilization: Utilization(percent: 50, windowMinutes: 30), at: at(9, 5))
        #expect(FamilyPolicy.toSave(mine, base: base, server: server, now: at(9, 5)).utilization
            == Utilization(percent: 50, windowMinutes: 30))
    }

    @Test func theScheduleNextChanges() {
        let homework = ScheduleMode(name: "Homework", times: [ModeTime(startMinute: 15 * 60, endMinute: 17 * 60)])
        let swim = ScheduleMode(name: "Swimming", times: [ModeTime(startMinute: 16 * 60, endMinute: 16 * 60 + 30)])
        let later = ScheduleMode(name: "Reading", times: [ModeTime(startMinute: 20 * 60, endMinute: 21 * 60)])
        let schedule = Schedule(modes: [swim, homework, later])
        func change(at date: Date) -> Date? {
            schedule.nextChange(after: date, now: schedule.now(at: date, location: nil, places: [], calendar: utc),
                                calendar: utc)
        }
        // Outside every mode: the next start of any.
        #expect(change(at: at(12, 0)) == at(15, 0))
        // In Homework: Swimming above it starts first.
        #expect(change(at: at(15, 30)) == at(16, 0))
        // In Swimming: its own end.
        #expect(change(at: at(16, 10)) == at(16, 30))
        // Homework again, nothing above it to start: its end, not Reading's start.
        #expect(change(at: at(16, 40)) == at(17, 0))
        // After the last: tomorrow's first.
        #expect(change(at: at(21, 30)) == at(39, 0))
        #expect(Schedule().nextChange(after: at(12, 0), now: ModeNow(), calendar: utc) == nil)
    }

    @Test func aLongFilesTailReadsItsLastWholeLines() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "tail-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        let file = JSONLinesFile<Int>(url: url)
        try file.append(contentsOf: Array(1...1000))
        let tail = file.readTail(maxBytes: 20)
        #expect(tail.last == 1000)
        #expect(tail.count >= 3 && tail.count <= 5)
        #expect(tail == Array((1001 - tail.count)...1000))
        #expect(file.readTail(maxBytes: 1 << 20) == Array(1...1000))
        #expect(JSONLinesFile<Int>(url: url.appending(path: "none")).readTail(maxBytes: 100).isEmpty)
    }

    @Test func theOneInEffectIsTheModesOrDefaults() {
        let limited = FamilyPolicy(name: "School", utilization: Utilization(percent: 50))
        let open = FamilyPolicy(name: "Weekend")
        let deleted = FamilyPolicy(name: "Old", utilization: Utilization(percent: 25), deletedAt: at(8, 0))
        let policies = Dictionary(uniqueKeysWithValues: [limited, open, deleted].map { ($0.id, $0) })
        #expect(ModeNow(defaultPolicy: limited.id).utilization(policies: policies) == Utilization(percent: 50))
        #expect(ModeNow(defaultPolicy: open.id).utilization(policies: policies) == nil)
        #expect(ModeNow(defaultPolicy: deleted.id).utilization(policies: policies) == nil)
        #expect(ModeNow(defaultPolicy: UUID()).utilization(policies: policies) == nil)
        #expect(ModeNow().utilization(policies: policies) == nil)
        // A mode in effect uses its own policy, none included, whatever Default's.
        let swim = ScheduleMode(name: "Swimming", policy: nil)
        let scheduled = ScheduledMode(mode: swim, start: at(15, 0), end: at(16, 0))
        #expect(ModeNow(inEffect: scheduled, defaultPolicy: limited.id).utilization(policies: policies) == nil)
        var school = swim
        school.policy = limited.id
        #expect(ModeNow(inEffect: ScheduledMode(mode: school, start: at(8, 0), end: at(15, 0)), defaultPolicy: open.id)
            .utilization(policies: policies) == Utilization(percent: 50))
    }
}
