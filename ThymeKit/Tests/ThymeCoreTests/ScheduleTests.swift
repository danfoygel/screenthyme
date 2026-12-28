import Foundation
import Testing
@testable import ThymeCore

/// A kid's schedule of modes: when each is scheduled, where it applies, which is in effect, and today's slots.
/// `at(0, 0)` is Saturday 14 November 2026, in UTC.
struct ScheduleTests {
    let rec = Place(name: "Rec Center", latitude: 39.3280, longitude: -120.1833, radius: 150)
    let resort = Place(name: "Resort", latitude: 39.1970, longitude: -120.2357, radius: 300)
    var places: [Place] { [rec, resort] }

    /// Swimming Tue–Fri 15:30–16:45 at the Rec Center; Skiing Fri 12–15 and Sat Sun 9–15 within 2 miles of the resort.
    var swimming: ScheduleMode {
        ScheduleMode(name: "Swimming", times: [ModeTime(startMinute: 15 * 60 + 30, endMinute: 16 * 60 + 45, weekdays: [3, 4, 5, 6])],
                     geofence: ModeGeofence(place: rec.id))
    }
    var skiing: ScheduleMode {
        ScheduleMode(name: "Skiing", times: [ModeTime(startMinute: 12 * 60, endMinute: 15 * 60, weekdays: [6]),
                                             ModeTime(startMinute: 9 * 60, endMinute: 15 * 60, weekdays: [1, 7])],
                     geofence: ModeGeofence(place: resort.id, miles: 2))
    }
    var schedule: Schedule { Schedule(modes: [swimming, skiing]) }

    /// 2026-11-14 is a Saturday; `day` days later.
    func on(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { at(day * 24 + hour, minute) }

    func location(at place: Place, _ date: Date) -> KnownLocation {
        KnownLocation(place: place.id, latitude: place.latitude, longitude: place.longitude, at: date)
    }

    @Test func aModeIsScheduledAtItsTimesOnItsDays() {
        #expect(schedule.scheduled(at: on(0, 10), calendar: utc).map(\.mode.name) == ["Skiing"])   // Saturday
        #expect(schedule.scheduled(at: on(0, 15), calendar: utc).isEmpty)   // the end is out
        #expect(schedule.scheduled(at: on(3, 16), calendar: utc).map(\.mode.name) == ["Swimming"])   // Tuesday
        #expect(schedule.scheduled(at: on(2, 16), calendar: utc).isEmpty)   // Monday
        let friday = schedule.scheduled(at: on(6, 13), calendar: utc)
        #expect(friday.map(\.mode.name) == ["Skiing"])
        #expect(friday.first?.end == on(6, 15))
    }

    @Test func aTimePastMidnightBelongsToTheDayItStarts() {
        let sleepover = ScheduleMode(name: "Sleepover", times: [ModeTime(startMinute: 20 * 60, endMinute: 9 * 60, weekdays: [6])])
        let schedule = Schedule(modes: [sleepover])
        #expect(schedule.scheduled(at: on(7, 8), calendar: utc).first?.start == on(6, 20))   // Saturday morning
        #expect(schedule.scheduled(at: on(1, 8), calendar: utc).isEmpty)   // Sunday morning: Saturday isn't a day of it
        // No days means every day, as for Downtime.
        let every = Schedule(modes: [ScheduleMode(name: "Reading", times: [ModeTime(startMinute: 0, endMinute: 60)])])
        #expect(every.scheduled(at: on(4, 0, 30), calendar: utc).count == 1)
    }

    @Test func aGeofencedModeIsInEffectOnlyThere() {
        let atRec = schedule.now(at: on(3, 16), location: location(at: rec, on(3, 16)), places: places, calendar: utc)
        #expect(atRec.name == "Swimming")
        #expect(atRec.inEffect?.end == on(3, 16, 45))
        let atResort = schedule.now(at: on(3, 16), location: location(at: resort, on(3, 16)), places: places, calendar: utc)
        #expect(atResort.name == Schedule.defaultModeName)
        #expect(atResort.elsewhere.map(\.scheduled.mode.name) == ["Swimming"])
        #expect(atResort.elsewhere.first?.locationUnknown == false)
        let unknown = schedule.now(at: on(3, 16), location: nil, places: places, calendar: utc)
        #expect(unknown.inEffect == nil)
        #expect(unknown.elsewhere.first?.locationUnknown == true)
    }

    @Test func withinMilesGoesByDistanceFromThePlace() {
        let fence = ModeGeofence(place: resort.id, miles: 2)
        // About 1.4 miles north of the resort, outside its own fence.
        let near = KnownLocation(latitude: resort.latitude + 0.02, longitude: resort.longitude, at: on(0, 10))
        let far = KnownLocation(latitude: resort.latitude + 0.05, longitude: resort.longitude, at: on(0, 10))
        #expect(fence.contains(near, places: places) == true)
        #expect(fence.contains(far, places: places) == false)
        #expect(ModeGeofence(place: resort.id).contains(near, places: places) == false)
        // At a family place, its centre counts.
        #expect(fence.contains(location(at: resort, on(0, 10)), places: places) == true)
        // Inside a place's fence by coordinates alone (a visit there).
        let visit = KnownLocation(latitude: rec.latitude + 0.0005, longitude: rec.longitude, at: on(0, 10))
        #expect(ModeGeofence(place: rec.id).contains(visit, places: places) == true)
        // A removed place can't be checked.
        #expect(ModeGeofence(place: UUID()).contains(visit, places: places) == nil)
    }

    @Test func theTopModeWinsWhenTimesOverlap() {
        var lunch = ScheduleMode(name: "Lunch", times: [ModeTime(startMinute: 12 * 60, endMinute: 13 * 60, weekdays: [6])])
        var schedule = Schedule(modes: [lunch, skiing])
        let here = location(at: resort, on(6, 12, 30))
        #expect(schedule.now(at: on(6, 12, 30), location: here, places: places, calendar: utc).name == "Lunch")
        schedule.modes = [skiing, lunch]
        #expect(schedule.now(at: on(6, 12, 30), location: here, places: places, calendar: utc).name == "Skiing")
        // A higher mode whose place the phone isn't at gives way.
        lunch.geofence = ModeGeofence(place: rec.id)
        schedule.modes = [lunch, skiing]
        let now = schedule.now(at: on(6, 12, 30), location: here, places: places, calendar: utc)
        #expect(now.name == "Skiing")
        #expect(now.elsewhere.map(\.scheduled.mode.name) == ["Lunch"])
    }

    @Test func todaysSlotsComeByStartWithLastNightsCarryingOver() {
        let sleepover = ScheduleMode(name: "Sleepover", times: [ModeTime(startMinute: 20 * 60, endMinute: 9 * 60, weekdays: [6])])
        let schedule = Schedule(modes: [swimming, skiing, sleepover])
        let saturday = schedule.slots(on: on(7, 12), calendar: utc)
        #expect(saturday.map(\.mode.name) == ["Sleepover", "Skiing"])
        #expect(saturday.first?.start == on(6, 20))
        let friday = schedule.slots(on: on(6, 0), calendar: utc)
        #expect(friday.map(\.mode.name) == ["Skiing", "Swimming", "Sleepover"])
        #expect(schedule.slots(on: on(2, 0), calendar: utc).isEmpty)   // Monday
    }

    @Test func timesReadMondayFirstWithRanges() {
        #expect(ModeTime.days([3, 4, 5, 6], calendar: utc) == "Tue–Fri")
        #expect(ModeTime.days([6, 7, 1], calendar: utc) == "Fri–Sun")
        #expect(ModeTime.days([7, 1], calendar: utc) == "Sat Sun")
        #expect(ModeTime.days([3, 5], calendar: utc) == "Tue Thu")
        #expect(ModeTime.days([], calendar: utc) == "Every day")
        #expect(skiing.timesText(calendar: utc) == "Fri 12:00–15:00; Sat Sun 9:00–15:00")
        #expect(ScheduleMode(name: "Later").timesText(calendar: utc) == "Never scheduled")
        #expect(ModeGeofence(place: rec.id).text(name: "Rec Center") == "at Rec Center")
        #expect(ModeGeofence(place: rec.id, miles: 0.5).text(name: "Home") == "within ½ mi of Home")
    }

    @Test func theLatestStayIsWhereThePhoneIs() {
        let events = [PlaceEvent(kind: .enter, at: on(3, 15, 20), place: rec.id)]
        #expect(KnownLocation.latest(events: events, places: places, now: on(3, 16))?.place == rec.id)
        let left = events + [PlaceEvent(kind: .exit, at: on(3, 16, 50), place: rec.id)]
        // Just left: still counts for a while, then not.
        #expect(KnownLocation.latest(events: left, places: places, now: on(3, 16, 55))?.place == rec.id)
        #expect(KnownLocation.latest(events: left, places: places, now: on(3, 17, 30)) == nil)
        // A visit no place covers gives its coordinates.
        let visit = PlaceEvent(kind: .visit, at: on(3, 18), place: nil, latitude: 39.2, longitude: -120.2, accuracy: 30)
        let elsewhere = KnownLocation.latest(events: left + [visit], places: places, now: on(3, 18, 30))
        #expect(elsewhere?.place == nil)
        #expect(elsewhere?.latitude == 39.2)
    }

    @Test func aPlaceJustLeftStopsCountingLater() {
        let events = [PlaceEvent(kind: .enter, at: on(3, 15, 20), place: rec.id)]
        #expect(KnownLocation.latest(events: events, places: places, now: on(3, 16))?.lapses(now: on(3, 16)) == nil)
        let left = events + [PlaceEvent(kind: .exit, at: on(3, 16, 50), place: rec.id)]
        let now = on(3, 16, 51)
        let lapses = KnownLocation.latest(events: left, places: places, now: now)?.lapses(now: now)
        #expect(lapses == on(3, 17).addingTimeInterval(1))
        #expect(KnownLocation.latest(events: left, places: places, now: on(3, 17).addingTimeInterval(1)) == nil)
    }

    @Test func onlyAGeofencedScheduleThatEnforcesSwitchesByPlace() {
        let strict = FamilyPolicy(name: "Strict", utilization: Utilization(percent: 50))
        let lax = FamilyPolicy(name: "Lax")
        let policies = [strict.id: strict, lax.id: lax]
        let fence = ModeGeofence(place: rec.id)
        func switches(_ mode: ScheduleMode) -> Bool { Schedule(modes: [mode]).switchesByPlace(policies: policies) }
        #expect(switches(ScheduleMode(name: "At", geofence: fence, policy: strict.id)))
        #expect(!switches(ScheduleMode(name: "Anywhere", policy: strict.id)))
        #expect(!switches(ScheduleMode(name: "At", geofence: fence, policy: lax.id)))
        // Default's policy takes over on leaving.
        #expect(Schedule(modes: [ScheduleMode(name: "At", geofence: fence)], defaultPolicy: strict.id)
            .switchesByPlace(policies: policies))
    }

    @Test func historyNamesModeEdits() {
        let old = Policy(kidID: testKid.id)
        var new = old
        new.schedule.modes = [swimming]
        let name: (UUID) -> String = { $0 == self.rec.id ? "Rec Center" : "?" }
        #expect(PolicyEdit.between(old, new).map { $0.describe(calendar: utc, name: name) }.map(\.title)
            == ["Added scheduled policy \u{201C}Swimming\u{201D}"])
        #expect(PolicyEdit.between(old, new)[0].describe(calendar: utc, name: name).details
            == ["Tue–Fri 15:30–16:45", "At Rec Center"])
        var moved = new
        moved.schedule.modes[0].geofence = nil
        moved.schedule.modes[0].times[0].endMinute = 17 * 60
        #expect(PolicyEdit.between(new, moved)[0].describe(calendar: utc, name: name).details
            == ["Tue–Fri 15:30–16:45 → Tue–Fri 15:30–17:00", "At Rec Center → anywhere"])
        var both = new
        both.schedule.modes.append(skiing)
        var reordered = both
        reordered.schedule.modes.reverse()
        #expect(PolicyEdit.between(both, reordered) == [.modesReordered(["Skiing", "Swimming"])])
    }

    /// A mode's family policy: in effect with the mode, named in history, merged with the rest of the mode, and absent
    /// from modes saved before it existed.
    @Test func aModeCarriesItsFamilyPolicy() throws {
        let (strict, relaxed) = (FamilyPolicy(name: "Strict"), FamilyPolicy(name: "Relaxed"))
        var swim = swimming
        swim.policy = strict.id
        let schedule = Schedule(modes: [swim])
        let poolside = location(at: rec, on(3, 16))
        #expect(schedule.now(at: on(3, 16), location: poolside, places: places, calendar: utc).policy == strict.id)
        #expect(schedule.now(at: on(3, 18), location: poolside, places: places, calendar: utc).policy == nil)

        let names = [strict.id: "Strict", relaxed.id: "Relaxed", rec.id: "Rec Center"]
        let name: (UUID) -> String = { names[$0] ?? "?" }
        let old = Policy(kidID: testKid.id)
        let added = Policy(kidID: testKid.id, schedule: schedule)
        #expect(PolicyEdit.between(old, added)[0].describe(calendar: utc, name: name).details
            == ["Tue–Fri 15:30–16:45", "At Rec Center", "Policy: Strict"])
        var changed = added
        changed.schedule.modes[0].policy = relaxed.id
        #expect(PolicyEdit.between(added, changed)[0].describe(calendar: utc, name: name).details
            == ["Policy: Strict → Relaxed"])
        var cleared = added
        cleared.schedule.modes[0].policy = nil
        #expect(PolicyEdit.between(added, cleared)[0].describe(calendar: utc, name: name).details
            == ["Policy: Strict → none"])

        // Another parent renamed the mode meanwhile: both edits stay.
        var renamed = added
        renamed.schedule.modes[0].name = "Swim team"
        let merged = renamed.replaying(from: added, to: changed, onlyWhereUnchanged: false)
        #expect(merged.schedule.modes[0].name == "Swim team")
        #expect(merged.schedule.modes[0].policy == relaxed.id)

        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(swimming)) as? [String: Any])
        json["policy"] = nil
        #expect(try JSONDecoder().decode(ScheduleMode.self, from: JSONSerialization.data(withJSONObject: json)).policy == nil)
        #expect(try JSONDecoder().decode(ScheduleMode.self, from: JSONEncoder().encode(swim)) == swim)
    }

    /// Default's family policy: in effect outside every mode, never inside one (even a mode without a policy), named
    /// in history, merged and reverted on its own, and absent from schedules saved before it existed.
    @Test func defaultHasAFamilyPolicyOfItsOwn() throws {
        let (strict, relaxed) = (FamilyPolicy(name: "Strict"), FamilyPolicy(name: "Relaxed"))
        var swim = swimming
        swim.policy = strict.id
        let schedule = Schedule(modes: [swim, skiing], defaultPolicy: relaxed.id)
        let poolside = location(at: rec, on(3, 16))
        let swimmingNow = schedule.now(at: on(3, 16), location: poolside, places: places, calendar: utc)
        #expect(swimmingNow.name == "Swimming")
        #expect(swimmingNow.policy == strict.id)
        let later = schedule.now(at: on(3, 18), location: poolside, places: places, calendar: utc)
        #expect(later.name == Schedule.defaultModeName)
        #expect(later.policy == relaxed.id)
        // Skiing has no policy: none applies while it's in effect.
        let slopes = location(at: resort, on(0, 10))
        #expect(schedule.now(at: on(0, 10), location: slopes, places: places, calendar: utc).policy == nil)
        #expect(Schedule().now(at: on(3, 18), location: nil, places: places).policy == nil)

        let names = [strict.id: "Strict", relaxed.id: "Relaxed"]
        let name: (UUID) -> String = { names[$0] ?? "?" }
        let none = Policy(kidID: testKid.id)
        var chosen = none
        chosen.schedule.defaultPolicy = strict.id
        var changed = chosen
        changed.schedule.defaultPolicy = relaxed.id
        #expect(PolicyEdit.between(none, chosen) == [.defaultPolicy(from: nil, to: strict.id)])
        let described = PolicyEdit.between(none, chosen)[0].describe(calendar: utc, name: name)
        #expect(described.title == "Changed the default policy")
        #expect(described.details == ["None → Strict"])
        #expect(PolicyEdit.between(chosen, changed)[0].describe(calendar: utc, name: name).details == ["Strict → Relaxed"])
        #expect(PolicyEdit.between(changed, none)[0].describe(calendar: utc, name: name).details == ["Relaxed → none"])

        // Another parent added a mode meanwhile: both edits stay.
        var withMode = chosen
        withMode.schedule.modes = [skiing]
        let merged = withMode.merging(changed, base: chosen)
        #expect(merged.schedule.modes.map(\.name) == ["Skiing"])
        #expect(merged.schedule.defaultPolicy == relaxed.id)
        // And one the other way: the mode stays, and so does our default policy.
        #expect(changed.merging(withMode, base: chosen).schedule.defaultPolicy == relaxed.id)
        // For some days: it changes back, unless it was changed again since.
        let change = TemporaryChange(id: UUID(), until: on(1, 0), before: chosen, after: changed)
        #expect(changed.reverting(change).schedule.defaultPolicy == strict.id)
        var since = changed
        since.schedule.defaultPolicy = nil
        #expect(since.reverting(change).schedule.defaultPolicy == nil)

        let saved = Schedule(modes: [swimming])
        let json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(saved)) as? [String: Any])
        #expect(json["defaultPolicy"] == nil)
        #expect(try JSONDecoder().decode(Schedule.self, from: JSONSerialization.data(withJSONObject: json)) == saved)
        #expect(try JSONDecoder().decode(Schedule.self, from: JSONEncoder().encode(schedule)) == schedule)
    }

    @Test func temporaryModeChangesChangeBack() {
        let before = Policy(kidID: testKid.id, schedule: schedule)
        var after = before
        after.schedule.modes[0].name = "Swim meet"
        after.schedule.modes.reverse()
        after.schedule.modes.append(ScheduleMode(name: "Camp"))
        let change = TemporaryChange(id: UUID(), until: on(1, 0), before: before, after: after)
        #expect(after.reverting(change).schedule == before.schedule)
    }

    @Test func policiesSavedWithoutAScheduleLoadWithAnEmptyOne() throws {
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(Policy(kidID: testKid.id)))
            as? [String: Any])
        json["schedule"] = nil
        let policy = try JSONDecoder().decode(Policy.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(policy.schedule.modes.isEmpty)
        let saved = Policy(kidID: testKid.id, schedule: schedule)
        #expect(try JSONDecoder().decode(Policy.self, from: JSONEncoder().encode(saved)) == saved)
    }

    /// Rulesets (Weekday, Weekend, Travel) were replaced by schedules: a policy saved with them has the rules of the
    /// one in effect on most days, wherever it was in the list, every day, and what any of them blocked. A ruleset
    /// chosen for some days ends.
    @Test func aPolicySavedWithRulesetsHasTheWeekdayOnesRules() throws {
        let weekdayBedtime = DowntimeWindow(name: "Bedtime", startMinute: 21 * 60, endMinute: 7 * 60)
        let weekendBedtime = DowntimeWindow(name: "Bedtime", startMinute: 23 * 60, endMinute: 9 * 60)
        let travelBedtime = DowntimeWindow(name: "Bedtime", startMinute: 22 * 60, endMinute: 8 * 60)
        let limit = AppLimit(name: "Games", items: [UUID()], minutes: 60)
        let (roblox, tiktok, chess) = (UUID(), UUID(), UUID())
        let travelID = UUID()
        func set(_ name: String, _ weekdays: [Int], _ window: DowntimeWindow, limits: [AppLimit] = [],
                 blocked: [UUID], id: UUID = UUID()) throws -> Any {
            struct Set: Encodable { var id: UUID, name: String, weekdays: [Int], downtime: [DowntimeWindow],
                                    limits: [AppLimit], blocked: [UUID] }
            return try JSONSerialization.jsonObject(with: JSONEncoder().encode(
                Set(id: id, name: name, weekdays: weekdays, downtime: [window], limits: limits, blocked: blocked)))
        }
        // The policy's own fields held the ruleset in effect at its last save: Travel, chosen for some days.
        var json = try #require(JSONSerialization.jsonObject(
            with: JSONEncoder().encode(Policy(kidID: testKid.id, downtime: [travelBedtime]))) as? [String: Any])
        json["ruleSets"] = [try set("Travel", [], travelBedtime, blocked: [chess], id: travelID),
                            try set("Weekend", [1, 7], weekendBedtime, blocked: [tiktok]),
                            try set("Weekday", [2, 3, 4, 5, 6], weekdayBedtime, limits: [limit], blocked: [roblox])]
        json["ruleSetChoice"] = ["ruleSetID": travelID.uuidString, "by": "A parent"]
        let policy = try JSONDecoder().decode(Policy.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(policy.downtime == [weekdayBedtime])
        #expect(policy.limits == [limit])
        #expect(policy.blocked == [roblox, tiktok, chess])
        // Saved again, the rulesets and the choice are gone.
        let again = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(policy)) as? [String: Any])
        #expect(again["ruleSets"] == nil)
        #expect(again["ruleSetChoice"] == nil)
    }

    /// With no days anywhere (rulesets only ever chosen), the first ruleset's rules are the policy's.
    @Test func rulesetsWithoutDaysGiveTheFirstOnesRules() throws {
        let first = DowntimeWindow(name: "Bedtime", startMinute: 21 * 60, endMinute: 7 * 60)
        let second = DowntimeWindow(name: "Bedtime", startMinute: 23 * 60, endMinute: 9 * 60)
        var json = try #require(JSONSerialization.jsonObject(
            with: JSONEncoder().encode(Policy(kidID: testKid.id))) as? [String: Any])
        json["ruleSets"] = try [first, second].map {
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(["downtime": [$0]]))
        }
        let policy = try JSONDecoder().decode(Policy.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(policy.downtime == [first])
    }

    /// Duplicate ids in an order to replay don't crash a merge: each mode is kept once.
    @Test func replayingAnOrderWithARepeatedIDKeepsEveryMode() {
        let (a, b, c) = (ScheduleMode(name: "A"), ScheduleMode(name: "B"), ScheduleMode(name: "C"))
        let old = Policy(kidID: testKid.id, schedule: Schedule(modes: [a, b, c]))
        let new = Policy(kidID: testKid.id, schedule: Schedule(modes: [c, b, a, c]))
        let merged = old.replaying(from: old, to: new, onlyWhereUnchanged: false)
        #expect(Set(merged.schedule.modes.map(\.id)) == [a.id, b.id, c.id])
    }
}
