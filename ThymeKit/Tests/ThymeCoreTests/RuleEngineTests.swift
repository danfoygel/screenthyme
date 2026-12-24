import Foundation
import Testing
@testable import ThymeCore

struct RuleEngineTests {
    let kid = testKid

    /// Feeds a trace's wakes through the engine, as the extension would.
    func run(_ trace: Trace, rules: [Rule], newItemsAt: [Date: [UUID]] = [:]) -> [AlertRecord] {
        let items = Dictionary(uniqueKeysWithValues: trace.items.map { ($0.id, $0) })
        let engine = RuleEngine(kidID: kid.id, kidName: kid.displayName, items: items, calendar: utc)
        var state = MonitorDayState(day: trace.day)
        var cumulative: [UUID: Double] = [:]
        let samplesByEnd = Dictionary(grouping: trace.samples, by: \.end)
        return trace.entries.flatMap { entry -> [AlertRecord] in
            guard let parsed = entry.parsedEvent else { return [] }
            var interval: [UUID: Double] = [:]
            for sample in samplesByEnd[entry.at] ?? [] {
                interval[sample.itemID, default: 0] += sample.seconds
                cumulative[sample.itemID, default: 0] += sample.seconds
            }
            let wake = WakeObservation(at: entry.at, totalMinute: parsed.minute, itemSeconds: cumulative,
                                       intervalSeconds: interval, newItems: newItemsAt[entry.at] ?? [])
            return engine.process(wake, state: &state, rules: rules)
        }
    }

    func near(_ date: Date, _ target: Date) -> Bool {
        date >= target && date.timeIntervalSince(target) <= 120
    }

    func id(_ name: String, in trace: Trace) -> UUID {
        trace.items.first { $0.name == name }!.id
    }

    @Test func quietHoursAlertsOnceThenRepeats() {
        let trace = SyntheticScenario.bedtime.trace(kid: kid, day: testDay, calendar: utc)
        let rule = Rule(kidID: kid.id, condition: .quietHours(name: "Bedtime", startMinute: 22 * 60, endMinute: 7 * 60,
                                                              weekdays: [], repeatEvery: 30))
        let alerts = run(trace, rules: [rule])
        let phone = alerts.filter { $0.itemID == nil }
        // First wake in the window 22:37, then "still" at the first wake 30+ min later (wakes come every 2 min of use).
        #expect(phone.map(\.at) == [at(22, 37), at(23, 7), at(23, 38)])
        #expect(Set(alerts.compactMap(\.itemID)) == [id("TikTok", in: trace), id("Minecraft", in: trace)])
    }

    @Test func quietWindowRespectsWeekdays() {
        let engine = RuleEngine(kidID: kid.id, kidName: "Emma", items: [:], calendar: utc)
        // 2026-11-14 is a Saturday (weekday 7); 01:00 on the 15th belongs to Saturday's window.
        #expect(engine.quietWindowStart(at: at(25, 0), start: 22 * 60, end: 7 * 60, weekdays: [7]) == at(22, 0))
        #expect(engine.quietWindowStart(at: at(25, 0), start: 22 * 60, end: 7 * 60, weekdays: [1]) == nil)
        #expect(engine.quietWindowStart(at: at(12, 0), start: 22 * 60, end: 7 * 60, weekdays: []) == nil)
        #expect(engine.quietWindowStart(at: at(9, 30), start: 8 * 60, end: 15 * 60, weekdays: []) == at(8, 0))
    }

    @Test func dailyThresholdsUseExactMinutes() {
        let trace = SyntheticScenario.schoolDay.trace(kid: kid, day: testDay, calendar: utc)
        let roblox = id("Roblox", in: trace)
        let rules = [
            Rule(kidID: kid.id, condition: .dailyThreshold(itemID: roblox, minutes: 60)),
            Rule(kidID: kid.id, condition: .dailyThreshold(itemID: nil, minutes: 120)),
        ]
        let alerts = run(trace, rules: rules)
        #expect(alerts.count == 2)
        // Total: 8 + 25 + 47 + 3 before Roblox, so minute 120 is Roblox's 37th, at 17:37; Roblox's 60th is at 18:00.
        // Alerts come at the first wake at or after that (one every 2 min of use).
        #expect(alerts[0].itemID == nil && near(alerts[0].at, at(17, 37)))
        #expect(alerts[1].itemID == roblox && near(alerts[1].at, at(18, 0)))
    }

    @Test func phoneThresholdCountsClockTimeWhenTheLadderRunsFast() {
        // iOS counts two minutes for each one that passes (an app with an ad's web view): a fire every 30 s from 14:00.
        let engine = RuleEngine(kidID: kid.id, kidName: kid.displayName, items: [:], calendar: utc)
        let rule = Rule(kidID: kid.id, condition: .dailyThreshold(itemID: nil, minutes: 60))
        var state = MonitorDayState(day: testDay)
        var alerts: [AlertRecord] = []
        for minute in 1...130 {
            let wake = WakeObservation(at: at(14, 0, Double(minute) * 30), totalMinute: minute)
            alerts += engine.process(wake, state: &state, rules: [rule])
        }
        #expect(state.totalMinute == 130)
        #expect(Int(state.inUseMinutes.rounded()) == 66)
        // Not at minute 60 of iOS's count (14:30), but once an hour of use has passed.
        #expect(alerts.count == 1)
        #expect(alerts.first.map { near($0.at, at(14, 59)) } == true)
        #expect(alerts.first?.body == "60 min on the phone today.")
    }

    @Test func phoneUseCountsEachRunAndJumpsBetweenThem() {
        var state = MonitorDayState(day: testDay)
        // A run of 10 minutes at normal speed, then 20 counted in 10½ min (the first fire's minute is the one before it,
        // the other 19 take 30 s each), then a wake that jumped 5 after a pause.
        for minute in 1...10 { state.record(WakeObservation(at: at(9, minute), totalMinute: minute), calendar: utc) }
        for minute in 11...30 {
            state.record(WakeObservation(at: at(12, 0, Double(minute - 11) * 30 + 30), totalMinute: minute), calendar: utc)
        }
        #expect(state.inUseMinutes == 20.5)
        state.record(WakeObservation(at: at(15, 0), totalMinute: 35), calendar: utc)
        #expect(state.inUseMinutes == 25.5)
        #expect(state.totalMinute == 35)
    }

    @Test func phoneUseKeepsARegistrationsReplays() {
        // A first registration late in the day: iOS replays 143 minutes a fraction of a second apart, then use goes on.
        var state = MonitorDayState(day: testDay)
        for minute in 1...143 {
            state.record(WakeObservation(at: at(17, 39, 42 + Double(minute) * 0.4), totalMinute: minute), calendar: utc)
        }
        for minute in 144...148 {
            state.record(WakeObservation(at: at(17, 40 + minute - 143, 40), totalMinute: minute), calendar: utc)
        }
        #expect(state.totalMinute == 148)
        #expect(abs(state.inUseMinutes - 148) < 1)
    }

    @Test func phoneUseCountsMinutesDeliveredLate() {
        // Steady use that iOS counted late: on time to 14:20, +8 at 14:29, +5 at 14:49, then 15 at once 85 s later.
        var state = MonitorDayState(day: testDay)
        for minute in 1...20 { state.record(WakeObservation(at: at(14, minute), totalMinute: minute), calendar: utc) }
        for (minute, time) in [(28, at(14, 29)), (33, at(14, 49)), (48, at(14, 50, 25))] {
            state.record(WakeObservation(at: time, totalMinute: minute), calendar: utc)
        }
        #expect(state.inUseMinutes == 48)
        // Just after midnight there's no earlier time to hold them: the run's length caps them.
        state = MonitorDayState(day: testDay)
        for minute in 1...10 { state.record(WakeObservation(at: at(0, minute), totalMinute: minute), calendar: utc) }
        state.record(WakeObservation(at: at(0, 11), totalMinute: 25), calendar: utc)
        #expect(state.inUseMinutes == 11)
    }

    @Test func phoneUseFromAnOlderBuildsStateKeepsItsTotal() throws {
        var old = MonitorDayState(day: testDay)
        old.totalMinute = 50
        old.lastTotalFireAt = at(9, 0)
        old.runStart = at(8, 30)
        let data = try JSONEncoder().encode(old)
        var json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["runMinutes"] = nil
        json["inUseBeforeRun"] = nil
        var state = try JSONDecoder().decode(MonitorDayState.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(state.inUseMinutes == 50)
        state.record(WakeObservation(at: at(13, 0), totalMinute: 51), calendar: utc)
        #expect(state.inUseMinutes == 51)
    }

    @Test func longSessionNamesDominantApp() {
        let trace = SyntheticScenario.schoolDay.trace(kid: kid, day: testDay, calendar: utc)
        let alerts = run(trace, rules: [Rule(kidID: kid.id, condition: .longSession(minutes: 45))])
        #expect(alerts.count == 2)
        #expect(alerts[0].itemID == id("YouTube", in: trace))
        #expect(alerts[1].itemID == id("Roblox", in: trace))
    }

    @Test func newAppAlerts() {
        let trace = SyntheticScenario.schoolDay.trace(kid: kid, day: testDay, calendar: utc)
        let tiktok = id("TikTok", in: trace)
        let firstTikTokWake = trace.samples.filter { $0.itemID == tiktok }.map(\.end).min()!
        let alerts = run(trace, rules: [Rule(kidID: kid.id, condition: .newApp)], newItemsAt: [firstTikTokWake: [tiktok]])
        #expect(alerts.map(\.itemID) == [tiktok])
        #expect(alerts.first?.body == "First time using TikTok.")
        #expect(alerts.first?.title == "\(kid.displayName): new app")
    }

    @Test func newWebsiteAlertsSayWebsite() {
        let site = TrackedItem(kidID: kid.id, kind: .domain, identifier: "example.com", firstSeen: at(9, 0))
        let engine = RuleEngine(kidID: kid.id, kidName: "Emma", items: [site.id: site], calendar: utc)
        var state = MonitorDayState(day: testDay)
        let wake = WakeObservation(at: at(16, 0), totalMinute: 5, newItems: [site.id])
        let alerts = engine.process(wake, state: &state, rules: [Rule(kidID: kid.id, condition: .newApp)])
        #expect(alerts.map(\.title) == ["Emma: new website"])
        #expect(alerts.map(\.itemID) == [site.id])
    }
}

struct HealthEvaluatorTests {
    let kidID = UUID()

    func heartbeat(at date: Date, auth: String = HealthEvaluator.dataAccessStatus, active: [String] = ["a", "b"]) -> Heartbeat {
        Heartbeat(kidID: kidID, at: date, source: .backgroundRefresh, authStatus: auth, activeActivities: active,
                  expectedActivities: ["a", "b"], appVersion: "1", backlogCount: 0, lastFireAt: nil)
    }

    @Test func staleOnlyDuringWakingHours() {
        let latest = heartbeat(at: at(8, 0))
        #expect(HealthEvaluator.issues(latest: latest, lastFireAt: nil, now: at(10, 0), calendar: utc).isEmpty)
        #expect(HealthEvaluator.issues(latest: latest, lastFireAt: nil, now: at(12, 0), calendar: utc)
            == [.stale(since: at(8, 0))])
        #expect(HealthEvaluator.issues(latest: latest, lastFireAt: at(11, 0), now: at(12, 0), calendar: utc).isEmpty)
        let evening = heartbeat(at: at(18, 0))
        #expect(HealthEvaluator.issues(latest: evening, lastFireAt: nil, now: at(23, 30), calendar: utc).isEmpty)
    }

    /// The summary as read, with the narrow spaces some formats put before AM/PM made plain.
    func summary(_ issue: HealthIssue, now: Date) -> String {
        issue.summary(now: now, calendar: utc, locale: Locale(identifier: "en_US"))
            .replacingOccurrences(of: "\u{202F}", with: " ")
    }

    @Test func timesNotTodayCarryTheirDay() {
        // testDay is a Saturday.
        let now = at(10, 0)
        #expect(summary(.stale(since: at(8, 5)), now: now) == "Offline since 8:05 AM")
        #expect(summary(.stale(since: at(22, 6) - 2 * 86_400), now: now) == "Offline since Thu 10:06 PM")
        #expect(summary(.stale(since: at(9, 0) - 30 * 86_400), now: now) == "Offline since Oct 15 at 9:00 AM")
        #expect(summary(.changeNotReceived(since: at(23, 50) - 86_400, grant: nil), now: now)
            == "The change saved at Fri 11:50 PM hasn't arrived")
        #expect(summary(.changeNotReceived(since: at(9, 30), grant: UUID()), now: now)
            == "More time approved at 9:30 AM hasn't arrived")
    }

    @Test func authorizationAndActivities() {
        let latest = heartbeat(at: at(10, 0), auth: "denied", active: ["a"])
        #expect(HealthEvaluator.issues(latest: latest, lastFireAt: nil, now: at(10, 5), calendar: utc)
            == [.notAuthorized(status: "denied"), .activitiesMissing(["b"])])
        // A missing Enforcer schedule isn't an issue: the Enforcer re-registers it at the next wake.
        var enforcing = heartbeat(at: at(10, 0))
        enforcing.expectedActivities.append("dt.11111111")
        #expect(HealthEvaluator.issues(latest: enforcing, lastFireAt: nil, now: at(10, 5), calendar: utc).isEmpty)
        #expect(HealthEvaluator.issues(latest: nil, lastFireAt: nil, now: at(10, 0), calendar: utc) == [.neverReported])
        #expect(HealthEvaluator.issues(latest: heartbeat(at: at(10, 0), auth: "approved"), lastFireAt: nil, now: at(10, 5),
                                       calendar: utc) == [.dataAccessLost])
    }

    @Test func settingsSwitches() {
        var latest = heartbeat(at: at(10, 0))
        // Older builds don't report them.
        #expect(HealthEvaluator.issues(latest: latest, lastFireAt: nil, now: at(10, 5), calendar: utc).isEmpty)
        latest.backgroundRefresh = .denied
        latest.cellularData = .denied
        latest.bluetooth = .allowed
        latest.lowPowerMode = false
        #expect(HealthEvaluator.issues(latest: latest, lastFireAt: nil, now: at(10, 5), calendar: utc)
            == [.permissionDenied(.backgroundRefresh), .permissionDenied(.cellularData)])
        latest.bluetooth = .notAsked
        latest.lowPowerMode = true
        #expect(HealthEvaluator.issues(latest: latest, lastFireAt: nil, now: at(10, 5), calendar: utc)
            == [.permissionDenied(.cellularData), .lowPowerMode])
        #expect(HealthIssue.permissionDenied(.cellularData).isUrgent)
        #expect(!HealthIssue.lowPowerMode.isUrgent)
        latest.lowPowerMode = false
        latest.cellularData = .allowed
        latest.localNetwork = .denied
        latest.iCloud = .denied
        #expect(HealthEvaluator.issues(latest: latest, lastFireAt: nil, now: at(10, 5), calendar: utc)
            == [.permissionDenied(.backgroundRefresh), .permissionDenied(.localNetwork), .permissionDenied(.iCloud)])
        // Location counts only on a phone watching places: elsewhere heartbeats leave it nil.
        latest.backgroundRefresh = .allowed
        latest.localNetwork = .allowed
        latest.iCloud = .allowed
        #expect(HealthEvaluator.issues(latest: latest, lastFireAt: nil, now: at(10, 5), calendar: utc).isEmpty)
        latest.location = .notAsked
        #expect(HealthEvaluator.issues(latest: latest, lastFireAt: nil, now: at(10, 5), calendar: utc).isEmpty)
        latest.location = .denied
        #expect(HealthEvaluator.issues(latest: latest, lastFireAt: nil, now: at(10, 5), calendar: utc)
            == [.permissionDenied(.location)])
    }

    @Test func noWife360PlacesAfterADay() {
        let day: TimeInterval = 86_400
        let now = at(10, 0)
        var latest = heartbeat(at: now - 60)
        latest.location = .allowed
        let failing = Wife360FetchReport(at: now - 600, outcome: "not in a Wife360 family", worked: false,
                                         withoutPlacesSince: now - day - 60)
        let issue = HealthIssue.noWife360Places(since: now - day - 60, reason: "not in a Wife360 family")
        func issues() -> [HealthIssue] { HealthEvaluator.issues(latest: latest, lastFireAt: nil, now: now, calendar: utc) }
        // An older build sends no fetch: its nil count says nothing.
        #expect(issues().isEmpty)
        latest.wife360Fetch = failing
        #expect(issues() == [issue])
        #expect(issue.isUrgent && issue.flagsCard)
        #expect(summary(issue, now: now) == "No places from Wife360 since Fri 9:59 AM: not in a Wife360 family")
        // Within the grace period.
        latest.wife360Fetch?.withoutPlacesSince = now - day + 60
        #expect(issues().isEmpty)
        // A fetch that worked but found none.
        latest.wife360Fetch = Wife360FetchReport(at: now - 600, outcome: "0 places", worked: true,
                                                 withoutPlacesSince: now - 2 * day)
        latest.wife360Places = 0
        #expect(issues() == [.noWife360Places(since: now - 2 * day, reason: "Wife360 has none")])
        // Not while places aren't watched.
        latest.location = nil
        #expect(issues().isEmpty)
        // A heartbeat with places clears it, even while its last fetch failed (the phone keeps the places it had).
        latest.location = .allowed
        latest.wife360Places = 21
        latest.wife360Fetch = Wife360FetchReport(at: now - 600, outcome: "failed: CKError 4", worked: false,
                                                 withoutPlacesSince: nil)
        #expect(issues().isEmpty)
    }

    @Test func permissionCatalogue() {
        for permission in DevicePermission.allCases {
            let used = permission.purpose(onKidPhone: true) != nil || permission.purpose(onKidPhone: false) != nil
            // Each is used by some phone, or says why not; and a used one says where to turn it on.
            #expect(used != (permission.notUsedReason != nil))
            #expect(used == (permission.settingsPath != nil))
        }
        // Heartbeats carry exactly what a kid's phone needs, but Screen Time, which is `authStatus`.
        let all: PermissionState = .denied
        let heartbeat = Heartbeat(kidID: testKid.id, at: at(10, 0), source: .launch, authStatus: "", activeActivities: [],
                                  expectedActivities: [], appVersion: "", backlogCount: 0, lastFireAt: nil,
                                  backgroundRefresh: all, cellularData: all, bluetooth: all, localNetwork: all, iCloud: all,
                                  location: all, notifications: all)
        let reported = DevicePermission.allCases.filter { $0.state(in: heartbeat) != nil }
        let kidNeeds = DevicePermission.allCases.filter { $0.purpose(onKidPhone: true) != nil && $0 != .screenTime }
        #expect(reported == kidNeeds)
    }

    @Test func accessLossAlertsOncePerLoss() {
        let engine = RuleEngine(kidID: testKid.id, kidName: "Emma", items: [:], calendar: utc)
        var state = MonitorDayState(day: testDay)
        let first = engine.accessAlert(hasAccess: false, at: at(10, 0), state: &state)
        let again = engine.accessAlert(hasAccess: false, at: at(10, 4), state: &state)
        // A timeout says nothing either way.
        let timeout = engine.accessAlert(hasAccess: nil, at: at(10, 6), state: &state)
        let afterTimeout = engine.accessAlert(hasAccess: false, at: at(10, 8), state: &state)
        // Back, then lost again.
        let back = engine.accessAlert(hasAccess: true, at: at(15, 0), state: &state)
        let lostAgain = engine.accessAlert(hasAccess: false, at: at(16, 0), state: &state)
        #expect(first?.title == "Emma: ScreenThyme lost usage data" && first?.ruleID == nil)
        #expect(again == nil && timeout == nil && afterTimeout == nil && back == nil)
        #expect(lostAgain != nil)
    }
}

struct ScheduleStatusTests {
    let alarm = "st.0a1b2c3d.tot"
    let enforcement = ["dt.11111111", "dt.22222222.a", "dt.22222222.b", "lim.33333333"]

    @Test func exactlyTheExpectedOnesAreOn() {
        let expected = [alarm] + enforcement
        #expect(ScheduleStatus(active: expected.reversed(), expected: expected) == .on)
        #expect(ScheduleStatus(active: [alarm], expected: [alarm]).label == "on")
    }

    @Test func wakeAlarmMissing() {
        let status = ScheduleStatus(active: enforcement, expected: [alarm] + enforcement)
        #expect(status == .differs(wakeAlarmStopped: true, missing: 0, extra: 0))
        #expect(status.label == "wake alarm stopped")
    }

    @Test func missingAndExtraOnesAreCounted() {
        // A retired `tm` is neither the wake alarm's nor the Enforcer's.
        let status = ScheduleStatus(active: [alarm, "tm"] + enforcement.dropLast(), expected: [alarm] + enforcement)
        #expect(status == .differs(wakeAlarmStopped: false, missing: 1, extra: 1))
        #expect(status.label == "1 missing, 1 extra")
    }

    @Test func noWakeAlarmYetIsNotStarted() {
        #expect(ScheduleStatus(active: [], expected: []) == .notStarted)
        #expect(ScheduleStatus(active: enforcement, expected: enforcement).label == "not started")
    }

    @Test func enforcementOwnsItsNames() {
        #expect(enforcement.allSatisfy(EnforcementActivity.owns))
        #expect(EnforcementActivity.owns("om.end") && EnforcementActivity.owns("brk.end"))
        #expect(!EnforcementActivity.owns(alarm) && !EnforcementActivity.owns("tm"))
    }
}
