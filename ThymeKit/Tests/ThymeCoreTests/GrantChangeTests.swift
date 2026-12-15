import Foundation
import Testing
@testable import ThymeCore

/// A parent changing how long running more time lasts, longer or shorter (PLAN.md §15.12).
struct GrantChangeTests {
    let kid = testKid.id
    let app = TrackedItem(kidID: testKid.id, kind: .app, identifier: "com.example.game", category: "Games",
                          firstSeen: dayStart)
    let other = TrackedItem(kidID: testKid.id, kind: .app, identifier: "com.example.video", category: "Video",
                            firstSeen: dayStart)
    var items: [UUID: TrackedItem] { [app.id: app, other.id: other] }

    func grant(_ reason: BlockReason, _ item: UUID?, minutes: Int?, at date: Date = at(12, 0)) -> TimeGrant {
        let request = TimeRequest(kidID: kid, itemID: item, reason: reason, minutes: minutes, at: date)
        return TimeGrant(request: request, approved: true, minutes: minutes, at: date, by: "Mom")
    }

    func plan(_ policy: Policy, usage: [UUID: Double], grants: [AppliedGrant], at date: Date) -> EnforcementPlan {
        var state = EnforcementDayState(day: testDay)
        state.grants = grants
        return EnforcementPlanner.plan(policy: policy, items: items, usage: usage, state: state, now: date, calendar: utc)
    }

    // MARK: - The record

    @Test func aChangeKeepsWhatWasFirstGiven() {
        let given = grant(.limit(UUID()), app.id, minutes: 30)
        #expect(given.givenMinutes == 30 && given.changed == nil)
        let longer = given.changing(to: 60, at: at(12, 10), by: "Dad")
        #expect(longer.minutes == 60 && longer.givenMinutes == 30)
        #expect(longer.changed == TimeGrant.Change(at: at(12, 10), by: "Dad", from: 30))
        #expect(longer.by == "Mom" && longer.at == given.at && longer.requestID == given.requestID)
        // A second change keeps the first length, and can make it the rest of the day.
        let rest = longer.changing(to: nil, at: at(12, 20), by: "Mom")
        #expect(rest.minutes == nil && rest.givenMinutes == 30 && rest.changed?.by == "Mom")
        // The rest of the day, made shorter.
        let fromRest = grant(.limit(UUID()), nil, minutes: nil).changing(to: 15, at: at(12, 5), by: "Dad")
        #expect(fromRest.minutes == 15 && fromRest.givenMinutes == nil && fromRest.changed?.from == nil)
        // A self-approval stays marked.
        let request = TimeRequest(kidID: kid, itemID: app.id, reason: .limit(UUID()), minutes: 20, at: at(12, 0))
        #expect(TimeGrant.selfApproved(request, by: "Emma", because: "for homework", at: at(12, 0))
            .changing(to: 5, at: at(12, 3), by: "Mom").isSelfApproved)
    }

    @Test func longerMeansMoreTimeOrTheRestOfTheDay() {
        let thirty = grant(.limit(UUID()), app.id, minutes: 30)
        #expect(thirty.isLonger(45) && thirty.isLonger(nil))
        #expect(!thirty.isLonger(30) && !thirty.isLonger(15))
        let rest = grant(.limit(UUID()), app.id, minutes: nil)
        #expect(!rest.isLonger(nil) && !rest.isLonger(240))
    }

    @Test func recordsWithoutAChangeStillDecode() throws {
        let given = grant(.limit(UUID()), app.id, minutes: 30)
        var json = try JSONSerialization.jsonObject(with: JSONEncoder.thyme.encode(given)) as! [String: Any]
        #expect(json["changed"] == nil)
        json["changed"] = nil
        let decoded = try JSONDecoder.thyme.decode(TimeGrant.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded == given)
        let changed = given.changing(to: nil, at: at(12, 10), by: "Dad")
        #expect(try JSONDecoder.thyme.decode(TimeGrant.self, from: JSONEncoder.thyme.encode(changed)) == changed)
    }

    @Test func theLatestCopyWinsAndAnEndIsFinal() {
        let given = grant(.limit(UUID()), app.id, minutes: 30)
        let changed = given.changing(to: 60, at: at(12, 10), by: "Dad")
        let again = changed.changing(to: 45, at: at(12, 20), by: "Mom")
        let ended = changed.ending(at: at(12, 15), by: "Mom")
        #expect(TimeGrant.latest(nil, given) == given)
        // An older copy (the kid's phone resending its answer) doesn't undo a change.
        #expect(TimeGrant.latest(changed, given) == changed)
        #expect(TimeGrant.latest(given, changed) == changed)
        #expect(TimeGrant.latest(again, changed) == again)
        #expect(TimeGrant.latest(changed, again) == again)
        // An end wins over any change, before or after it.
        #expect(TimeGrant.latest(ended, again) == ended)
        #expect(TimeGrant.latest(again, ended) == ended)
        #expect(TimeGrant.latest(ended, given) == ended)
        // The same copy again is taken as it comes.
        #expect(TimeGrant.latest(given, given) == given)
    }

    // MARK: - The kid's phone

    @Test func theKidsPhoneTakesAChangeKeepingWhenAndFromWhatItWasApplied() {
        let given = grant(.limit(UUID()), app.id, minutes: 30)
        var applied = AppliedGrant(grant: given, appliedAt: at(12, 1), baselineSeconds: 40 * 60)
        #expect(applied.update(from: given) == nil)
        let changed = given.changing(to: 60, at: at(12, 10), by: "Dad")
        #expect(applied.update(from: changed) == .changed)
        #expect(applied.grant == changed && applied.appliedAt == at(12, 1) && applied.baselineSeconds == 40 * 60)
        // The same change, or an older one, again: nothing new.
        #expect(applied.update(from: changed) == nil)
        #expect(applied.update(from: given) == nil)
        // A later change replaces it.
        let again = changed.changing(to: 15, at: at(12, 20), by: "Mom")
        #expect(applied.update(from: again) == .changed && applied.grant.minutes == 15)
        // An end keeps the minutes this phone had, and nothing changes it after.
        let ended = given.changing(to: 90, at: at(12, 25), by: "Dad").ending(at: at(12, 30), by: "Dad")
        #expect(applied.update(from: ended) == .ended)
        #expect(applied.grant.minutes == 15 && applied.grant.endedAt == at(12, 30) && applied.grant.endedBy == "Dad")
        #expect(applied.update(from: changed.changing(to: 120, at: at(12, 40), by: "Mom")) == nil)
        #expect(applied.grant.minutes == 15)
    }

    // MARK: - What it lets through

    @Test func anAppsTimeCountsItsNewMinutesFromTheSameUse() {
        let limit = AppLimit(name: "Games", items: [app.id], minutes: 30)
        let policy = Policy(kidID: kid, limits: [limit])
        let given = AppliedGrant(grant: grant(.limit(limit.id), app.id, minutes: 15), appliedAt: at(12, 0),
                                 baselineSeconds: 40 * 60)
        // 20 minutes used since it was given: past 15, within 30.
        let usage = [app.id: 60 * 60.0]
        #expect(plan(policy, usage: usage, grants: [given], at: at(12, 30)).limitExceptions.isEmpty)
        var longer = given
        longer.grant = given.grant.changing(to: 30, at: at(12, 25), by: "Dad")
        #expect(plan(policy, usage: usage, grants: [longer], at: at(12, 30)).limitExceptions == [app.id])
        // Shorter than what's been used ends it at once.
        var shorter = longer
        shorter.grant = longer.grant.changing(to: 10, at: at(12, 31), by: "Mom")
        #expect(plan(policy, usage: [app.id: 55 * 60.0], grants: [longer], at: at(12, 31)).limitExceptions == [app.id])
        #expect(plan(policy, usage: [app.id: 55 * 60.0], grants: [shorter], at: at(12, 31)).limitExceptions.isEmpty)
    }

    @Test func aLimitsTimeAddsItsNewMinutes() {
        let limit = AppLimit(name: "All apps", items: [], allApps: true, minutes: 30)
        let policy = Policy(kidID: kid, limits: [limit])
        let given = AppliedGrant(grant: grant(.limit(limit.id), nil, minutes: 15), appliedAt: at(12, 0),
                                 baselineSeconds: 50 * 60)
        #expect(plan(policy, usage: [app.id: 50 * 60.0], grants: [given], at: at(12, 1)).budgets[limit.id] == 65)
        var longer = given
        longer.grant = given.grant.changing(to: 45, at: at(12, 10), by: "Dad")
        #expect(plan(policy, usage: [app.id: 70 * 60.0], grants: [longer], at: at(12, 25)).budgets[limit.id] == 95)
        #expect(!plan(policy, usage: [app.id: 70 * 60.0], grants: [longer], at: at(12, 25)).allAppsLimited)
        var shorter = given
        shorter.grant = given.grant.changing(to: 5, at: at(12, 10), by: "Mom")
        let short = plan(policy, usage: [app.id: 58 * 60.0], grants: [shorter], at: at(12, 10))
        #expect(short.budgets[limit.id] == 55 && short.allAppsLimited)
        var rest = given
        rest.grant = given.grant.changing(to: nil, at: at(12, 10), by: "Dad")
        #expect(plan(policy, usage: [app.id: 200 * 60.0], grants: [rest], at: at(15, 0)).budgets[limit.id] == nil)
    }

    @Test func wholePhoneDowntimeCountsItsNewMinutesOfTheClockFromWhenItWasApplied() {
        let window = DowntimeWindow(name: "Night", startMinute: 20 * 60, endMinute: 23 * 60)
        let policy = Policy(kidID: kid, downtime: [window])
        let given = AppliedGrant(grant: grant(.downtime(window.id), nil, minutes: 15, at: at(21, 0)), appliedAt: at(21, 1),
                                 windowStart: at(20, 0))
        #expect(plan(policy, usage: [:], grants: [given], at: at(21, 20)).downtime?.windowID == window.id)
        var longer = given
        longer.grant = given.grant.changing(to: 30, at: at(21, 10), by: "Dad")
        #expect(plan(policy, usage: [:], grants: [longer], at: at(21, 20)).downtime == nil)
        #expect(plan(policy, usage: [:], grants: [longer], at: at(21, 31)).downtime?.windowID == window.id)
        var shorter = given
        shorter.grant = given.grant.changing(to: 5, at: at(21, 8), by: "Mom")
        #expect(plan(policy, usage: [:], grants: [shorter], at: at(21, 8)).downtime?.windowID == window.id)
        // Until the window ends.
        var rest = given
        rest.grant = given.grant.changing(to: nil, at: at(21, 10), by: "Dad")
        #expect(plan(policy, usage: [:], grants: [rest], at: at(22, 50)).downtime == nil)
    }

    @Test func aChangedApprovalMayRunUntilItsNewLength() {
        let given = grant(.limit(UUID()), app.id, minutes: 15)
        #expect(!given.mightBeRunning(at: at(12, 20), calendar: utc))
        #expect(given.changing(to: 30, at: at(12, 10), by: "Dad").mightBeRunning(at: at(12, 20), calendar: utc))
        #expect(!given.changing(to: 5, at: at(12, 3), by: "Dad").mightBeRunning(at: at(12, 6), calendar: utc))
    }

    @Test func theKidsPhoneKeepsFetchingTodaysApprovalsPastTheirMinutes() {
        // 15 minutes given at 12:00 and made longer at 12:10, while the phone wasn't in use: at 12:20 it must still
        // fetch the record to learn of the change.
        let given = grant(.limit(UUID()), app.id, minutes: 15)
        #expect(!given.mightBeRunning(at: at(12, 20), calendar: utc))
        #expect(given.mayStillChange(at: at(12, 20), calendar: utc))
        #expect(!given.ending(at: at(12, 5), by: "Dad").mayStillChange(at: at(12, 6), calendar: utc))
        #expect(!given.mayStillChange(at: at(12, 0).addingTimeInterval(86_400), calendar: utc))
        let request = TimeRequest(kidID: kid, itemID: app.id, reason: .limit(UUID()), minutes: 15, at: at(12, 0))
        #expect(!TimeGrant(request: request, approved: false, minutes: nil, at: at(12, 1), by: "Mom")
            .mayStillChange(at: at(12, 2), calendar: utc))
    }

    // MARK: - What it says

    @Test func aChangeSaysWhoAndToWhat() {
        let limit = grant(.limit(UUID()), app.id, minutes: 30)
        #expect(MoreTime.changeTitle(of: limit) == nil)
        #expect(MoreTime.changeTitle(of: limit.changing(to: 45, at: at(12, 10), by: "Dad")) == "Dad changed it to 45 minutes")
        #expect(MoreTime.changeTitle(of: limit.changing(to: 90, at: at(12, 10), by: "Dad")) == "Dad changed it to 1 h 30 min")
        #expect(MoreTime.changeTitle(of: limit.changing(to: nil, at: at(12, 10), by: "Dad"))
            == "Dad changed it to last the rest of today")
        let downtime = grant(.downtime(UUID()), nil, minutes: 30)
        #expect(MoreTime.changeTitle(of: downtime.changing(to: nil, at: at(12, 10), by: "Mom"))
            == "Mom changed it to last until Downtime ends")
        #expect(MoreTime.length(minutes: 1) == "1 minute" && MoreTime.length(minutes: 60) == "1 hour"
            && MoreTime.length(minutes: 120) == "2 hours")
    }

    @Test func theOutcomeSaysWhatWasGivenThenTheChange() {
        let request = TimeRequest(kidID: kid, itemID: app.id, reason: .limit(UUID()), minutes: 60, at: at(12, 0))
        let yes = TimeGrant(request: request, approved: true, minutes: 60, at: at(12, 1), by: "Mom")
        #expect(MoreTime.outcome(of: request, answer: yes.changing(to: 30, at: at(12, 10), by: "Dad"), now: at(12, 20))
            == "Asked for 1 more hour · Mom said yes · Dad changed it to 30 minutes")
        let less = TimeGrant(request: request, approved: true, minutes: 30, at: at(12, 1), by: "Mom")
            .changing(to: 45, at: at(12, 10), by: "Dad").ending(at: at(12, 20), by: "Mom")
        #expect(MoreTime.outcome(of: request, answer: less, now: at(12, 30))
            == "Asked for 1 more hour · Mom gave 30 more minutes · Dad changed it to 45 minutes · Mom ended it early")
    }

    @Test func theDayShowsTheChangeOnceAsAnEventOfItsOwn() {
        let request = TimeRequest(kidID: kid, itemID: app.id, reason: .limit(UUID()), minutes: 30, at: at(9, 0))
        let given = TimeGrant(request: request, approved: true, minutes: 30, at: at(9, 1), by: "Mom")
        let changed = given.changing(to: 60, at: at(9, 10), by: "Dad")
        let events = DayEvents.build(day: testDay, calendar: utc, limitsReached: [], requests: [request],
                                     grants: [given, changed, given], extraMinutes: [], alerts: [])
        #expect(events.map(\.title) == ["Asked for 30 more minutes", "Mom said yes", "Dad changed it to 1 hour"])
        #expect(events[2].at == at(9, 10) && events[2].itemID == app.id)
    }
}
