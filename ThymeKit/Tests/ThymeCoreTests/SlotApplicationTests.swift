import Foundation
import Testing
@testable import ThymeCore

/// Whether a day's scheduled time of a mode actually applied, from where the phone was (`Schedule.application`).
/// `at(0, 0)` is Saturday 14 November 2026, in UTC.
struct SlotApplicationTests {
    let school = Place(name: "School", latitude: 39.2400, longitude: -120.0300, radius: 200)
    let home = Place(name: "Home", latitude: 39.3000, longitude: -120.1000, radius: 100)
    var places: [Place] { [school, home] }

    /// School every day 8:30–15:30, at the school.
    let schoolMode: ScheduleMode

    init() {
        schoolMode = ScheduleMode(name: "School", times: [ModeTime(startMinute: 8 * 60 + 30, endMinute: 15 * 60 + 30)],
                                  geofence: ModeGeofence(place: school.id))
    }

    var slot: ScheduledMode { ScheduledMode(mode: schoolMode, start: at(8, 30), end: at(15, 30)) }

    func enter(_ place: Place, _ date: Date) -> PlaceEvent { PlaceEvent(kind: .enter, at: date, place: place.id) }
    func exit(_ place: Place, _ date: Date) -> PlaceEvent { PlaceEvent(kind: .exit, at: date, place: place.id) }

    func application(_ schedule: Schedule, _ events: [PlaceEvent], now: Date = at(20, 0),
                     policies: [UUID: FamilyPolicy] = [:]) -> SlotApplication {
        schedule.application(of: slot, events: events, places: places, policies: policies, now: now, calendar: utc)
    }

    @Test func theSlotsOwnTimesAreItsOnlyOnesOnTheDay() {
        #expect(Schedule(modes: [schoolMode]).slots(on: at(12, 0), calendar: utc) == [slot])
    }

    @Test func insideForAllOfItApplied() {
        let result = application(Schedule(modes: [schoolMode]), [enter(school, at(8, 20)), exit(school, at(15, 40))])
        #expect(result.verdict == .applied)
        #expect(result.applied == [DateInterval(start: at(8, 30), end: at(15, 30))])
        #expect(!result.isOngoing)
    }

    @Test func aCrossingSecondsAfterTheStartStillCountsAsAllOfIt() {
        let result = application(Schedule(modes: [schoolMode]), [enter(school, at(8, 30, 30))])
        #expect(result.verdict == .applied)
    }

    @Test func arrivingLateAppliedPartly() {
        let result = application(Schedule(modes: [schoolMode]), [enter(school, at(9, 5)), exit(school, at(15, 40))])
        #expect(result.verdict == .partly)
        #expect(result.applied == [DateInterval(start: at(9, 5), end: at(15, 30))])
    }

    @Test func leavingEarlyKeepsItForTheMinutesAPhoneStillCountsThere() {
        // As the kid's phone does (`KnownLocation.recent`): it still counts as at school for 10 minutes after leaving.
        let events = [enter(school, at(8, 0)), exit(school, at(12, 0)), enter(home, at(12, 30))]
        let result = application(Schedule(modes: [schoolMode]), events)
        #expect(result.verdict == .partly)
        #expect(result.applied == [DateInterval(start: at(8, 30), end: at(12, 10))])
    }

    @Test func somewhereElseAllDayDidNotApply() {
        let result = application(Schedule(modes: [schoolMode]), [enter(home, at(7, 0))])
        #expect(result.verdict == .didNotApply(.elsewhere))
        #expect(result.applied.isEmpty)
    }

    @Test func withNoLocationDataItsWhereaboutsAreUnknown() {
        let result = application(Schedule(modes: [schoolMode]), [])
        #expect(result.verdict == .locationUnknown)
    }

    @Test func somewhereElseOnlyPartOfTheTimeIsStillElsewhere() {
        // At home until 9, then on the move all day: never in effect, and the known part says why.
        let events = [enter(home, at(7, 0)), exit(home, at(9, 0))]
        #expect(application(Schedule(modes: [schoolMode]), events).verdict == .didNotApply(.elsewhere))
    }

    @Test func aHigherModeInEffectOutranksIt() {
        let trip = ScheduleMode(name: "Field trip", times: [ModeTime(startMinute: 8 * 60, endMinute: 16 * 60)])
        let result = application(Schedule(modes: [trip, schoolMode]), [enter(school, at(8, 0))])
        #expect(result.verdict == .didNotApply(.outranked(trip)))
    }

    @Test func aHigherModeForAnHourLeavesTheRest() {
        let swim = ScheduleMode(name: "Swimming", times: [ModeTime(startMinute: 13 * 60, endMinute: 14 * 60)])
        let result = application(Schedule(modes: [swim, schoolMode]), [enter(school, at(8, 0))])
        #expect(result.verdict == .partly)
        #expect(result.applied == [DateInterval(start: at(8, 30), end: at(13, 0)),
                                   DateInterval(start: at(14, 0), end: at(15, 30))])
    }

    @Test func aLowerModeDoesntOutrankIt() {
        let below = ScheduleMode(name: "Afternoon", times: [ModeTime(startMinute: 12 * 60, endMinute: 18 * 60)])
        let result = application(Schedule(modes: [schoolMode, below]), [enter(school, at(8, 0))])
        #expect(result.verdict == .applied)
    }

    @Test func aHigherModeWhosePlaceTheKidIsntAtDoesntOutrankIt() {
        let swim = ScheduleMode(name: "Swimming", times: [ModeTime(startMinute: 13 * 60, endMinute: 14 * 60)],
                                geofence: ModeGeofence(place: home.id))
        let result = application(Schedule(modes: [swim, schoolMode]), [enter(school, at(8, 0))])
        #expect(result.verdict == .applied)
    }

    @Test func anOverrideTakesItsPlaceOnlyFromWhenItWasApplied() {
        let favorite = FamilyPolicy(name: "Homework")
        let override = PolicyOverride(policy: favorite.id, name: "Homework", start: at(10, 0), end: at(12, 0), by: "Mom")
        let result = application(Schedule(modes: [schoolMode], override: override), [enter(school, at(8, 0))],
                                 policies: [favorite.id: favorite])
        #expect(result.verdict == .partly)
        #expect(result.applied == [DateInterval(start: at(8, 30), end: at(10, 0)),
                                   DateInterval(start: at(12, 0), end: at(15, 30))])

        let allDay = PolicyOverride(policy: favorite.id, name: "Homework", start: at(7, 0), end: nil, by: "Mom")
        let overridden = application(Schedule(modes: [schoolMode], override: allDay), [enter(school, at(8, 0))],
                                     policies: [favorite.id: favorite])
        #expect(overridden.verdict == .didNotApply(.overridden(allDay)))
    }

    @Test func anOverrideEndedOrReplacedSinceStillCountsWhileThePolicyHeldIt() {
        // Applied at 10 until a parent ends it, ended at 12: the policy now holds none.
        let favorite = FamilyPolicy(name: "Homework")
        let override = PolicyOverride(policy: favorite.id, name: "Homework", start: at(10, 0), end: nil, by: "Mom")
        let held = [HeldOverride(from: at(0, 0), override: nil), HeldOverride(from: at(10, 0), override: override),
                    HeldOverride(from: at(12, 0), override: nil)]
        let result = Schedule(modes: [schoolMode]).application(of: slot, events: [enter(school, at(8, 0))],
                                                               places: places, policies: [favorite.id: favorite],
                                                               overrides: held, now: at(20, 0), calendar: utc)
        #expect(result.verdict == .partly)
        #expect(result.applied == [DateInterval(start: at(8, 30), end: at(10, 0)),
                                   DateInterval(start: at(12, 0), end: at(15, 30))])
    }

    @Test func itsFirstSecondsElsewhereArentApplied() {
        let result = application(Schedule(modes: [schoolMode]), [enter(home, at(7, 0))], now: at(8, 30, 30))
        #expect(result.verdict == .didNotApply(.elsewhere))
        #expect(result.isOngoing)
    }

    @Test func aSlotNotYetBegunHasNoVerdict() {
        let result = application(Schedule(modes: [schoolMode]), [enter(school, at(8, 0))], now: at(8, 0))
        #expect(result.verdict == .notStarted)
        #expect(result.isOngoing)
    }

    @Test func aSlotGoingOnSaysSoFar() {
        let result = application(Schedule(modes: [schoolMode]), [enter(school, at(8, 0))], now: at(12, 0))
        #expect(result.verdict == .applied)
        #expect(result.isOngoing)
        #expect(result.applied == [DateInterval(start: at(8, 30), end: at(12, 0))])
        #expect(result.until == at(12, 0))
    }

    @Test func withinMilesUsesAVisitsCoordinates() {
        let near = ScheduleMode(name: "Near school", times: schoolMode.times,
                                geofence: ModeGeofence(place: school.id, miles: 1))
        let slot = ScheduledMode(mode: near, start: at(8, 30), end: at(15, 30))
        // A visit about 550 m north of the school's centre: outside its fence, within a mile.
        let visit = PlaceEvent(kind: .visit, at: at(8, 0), departure: at(16, 0), latitude: 39.2450,
                               longitude: -120.0300, accuracy: 20)
        let result = Schedule(modes: [near]).application(of: slot, events: [visit], places: places, policies: [:],
                                                         now: at(20, 0), calendar: utc)
        #expect(result.verdict == .applied)
        let far = PlaceEvent(kind: .visit, at: at(8, 0), departure: at(16, 0), latitude: 39.3000,
                             longitude: -120.0300, accuracy: 20)
        let away = Schedule(modes: [near]).application(of: slot, events: [far], places: places, policies: [:],
                                                       now: at(20, 0), calendar: utc)
        #expect(away.verdict == .didNotApply(.elsewhere))
    }
}
