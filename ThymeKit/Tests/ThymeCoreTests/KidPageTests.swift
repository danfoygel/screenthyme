import Foundation
import Testing
@testable import ThymeCore

/// What a kid's page draws of a day. `at(0, 0)` is Saturday 14 November 2026, in UTC.
struct KidPageTests {
    let day = DateInterval(start: at(0, 0), end: at(24, 0))

    // MARK: Axis

    @Test func theAxisRunsFromSixToMidnight() {
        let axis = DayAxis(day: day, use: [DateInterval(start: at(8, 10), end: at(9, 0))], calendar: utc)
        #expect(axis.span == DateInterval(start: at(6, 0), end: at(24, 0)))
        #expect(axis.ticks.count == 19)
        #expect(axis.labels == [at(9, 0), at(12, 0), at(15, 0), at(18, 0), at(21, 0)])
        #expect(axis.fraction(at(15, 0)) == 0.5)
        #expect(axis.fraction(at(2, 0)) == 0)
    }

    @Test func useBeforeSixWidensTheAxis() {
        let axis = DayAxis(day: day, use: [DateInterval(start: at(4, 40), end: at(5, 0))], calendar: utc)
        #expect(axis.span.start == at(4, 0))
        #expect(axis.labels.first == at(6, 0))
    }

    @Test func eachHoursBarIsItsMinutesInUse() {
        let axis = DayAxis(day: day, use: [], calendar: utc)
        let hours = axis.hourlyMinutes([InUseStretch(start: at(8, 50), end: at(9, 20), intensity: 1),
                                        InUseStretch(start: at(9, 30), end: at(9, 50), intensity: 0.5)])
        #expect(hours.count == 18)
        #expect(hours.first { $0.hour == at(8, 0) }?.minutes == 10)
        #expect(hours.first { $0.hour == at(9, 0) }?.minutes == 30)
        #expect(hours.first { $0.hour == at(10, 0) }?.minutes == 0)
    }

    @Test func aBrowsersBlockThatWasASitesIsntItsOwn() {
        let site = UUID()
        var block = UsageBlock(itemID: UUID(), start: at(9, 0), end: at(9, 10), seconds: 600)
        #expect(block.isOwnUse)
        block.siteSeconds = [site: 590]
        #expect(!block.isOwnUse)
    }

    // MARK: Policy band

    let team = ScheduleMode(name: "Team", times: [ModeTime(startMinute: 9 * 60, endMinute: 15 * 60)])
    let bedtime = DowntimeWindow(name: "Bedtime", startMinute: 21 * 60, endMinute: 7 * 60)

    func band(_ modes: [ScheduleMode], applied: [ScheduledMode: SlotApplication] = [:], overrides: [HeldOverride] = [],
              policies: [UUID: FamilyPolicy] = [:], downtime: [DowntimeWindow] = [], now: Date) -> [String] {
        Schedule(modes: modes).band(day: day, applications: applied, overrides: overrides, policies: policies,
                                    downtime: downtime, now: now, calendar: utc)
            .map { "\($0.name) \(Int($0.interval.start.timeIntervalSince(day.start) / 60))-\(Int($0.interval.end.timeIntervalSince(day.start) / 60))" }
    }

    @Test func theBandHasTheScheduleAndBothNightsDowntime() {
        #expect(band([team], downtime: [bedtime], now: at(5, 0))
            == ["Bedtime 0-420", "Default 420-540", "Team 540-900", "Default 900-1260", "Bedtime 1260-1440"])
    }

    @Test func downtimeForSomeAppsIsntInTheBand() {
        var games = bedtime
        games.items = [UUID()]
        #expect(band([], downtime: [games], now: at(5, 0)) == ["Default 0-1440"])
    }

    @Test func aStartedPolicyIsDrawnWhereItApplied() {
        let slot = ScheduledMode(mode: team, start: at(9, 0), end: at(15, 0))
        let partly = SlotApplication(verdict: .partly, applied: [DateInterval(start: at(10, 0), end: at(12, 0))], until: at(15, 0))
        #expect(band([team], applied: [slot: partly], now: at(20, 0)) == ["Default 0-600", "Team 600-720", "Default 720-1440"])
    }

    @Test func oneGoingOnRunsToItsEndUnlessThePhoneIsElsewhere() {
        var away = team
        away.geofence = ModeGeofence(place: UUID())
        let applied = SlotApplication(verdict: .applied, applied: [DateInterval(start: at(9, 0), end: at(11, 0))],
                                      isOngoing: true, until: at(11, 0))
        let left = SlotApplication(verdict: .partly, applied: [DateInterval(start: at(9, 0), end: at(10, 0))],
                                   isOngoing: true, until: at(11, 0))
        let slot = ScheduledMode(mode: away, start: at(9, 0), end: at(15, 0))
        #expect(band([away], applied: [slot: applied], now: at(11, 0)) == ["Default 0-540", "Team 540-900", "Default 900-1440"])
        #expect(band([away], applied: [slot: left], now: at(11, 0)) == ["Default 0-540", "Team 540-600", "Default 600-1440"])
    }

    @Test func theTopPolicyCoversTheOnesBelowIt() {
        let trip = ScheduleMode(name: "Trip", times: [ModeTime(startMinute: 10 * 60, endMinute: 11 * 60)])
        #expect(band([trip, team], now: at(5, 0))
            == ["Default 0-540", "Team 540-600", "Trip 600-660", "Team 660-900", "Default 900-1440"])
    }

    @Test func anOverrideLastsUntilItsEndOrTheSaveThatEndedIt() {
        let policy = FamilyPolicy(name: "Focus")
        let held = PolicyOverride(policy: policy.id, name: "Focus", start: at(16, 0), end: at(18, 0), by: "Mom")
        let start = HeldOverride(from: day.start, override: nil), on = HeldOverride(from: at(16, 0), override: held)
        #expect(band([], overrides: [start, on], policies: [policy.id: policy], now: at(16, 30))
            == ["Default 0-960", "Focus 960-1080", "Default 1080-1440"])
        #expect(band([], overrides: [start, on, HeldOverride(from: at(17, 0), override: nil)], policies: [policy.id: policy], now: at(20, 0))
            == ["Default 0-960", "Focus 960-1020", "Default 1020-1440"])
        #expect(band([], overrides: [start, on], now: at(16, 30)) == ["Default 0-1440"])
    }

    // MARK: Request titles

    @Test func aRequestInOneLine() {
        func title(_ reason: BlockReason, _ minutes: Int?, _ item: String?) -> String {
            MoreTime.title(of: TimeRequest(kidID: UUID(), itemID: nil, reason: reason, minutes: minutes, at: at(9, 0)),
                           kid: "Emma", item: item)
        }
        #expect(title(.blocked, 15, "Twitch") == "Emma wants 15 min of Twitch")
        #expect(title(.limit(UUID()), 90, "Twitch") == "Emma wants 1 h 30 min of Twitch")
        #expect(title(.limit(UUID()), 15, nil) == "Emma wants 15 more minutes")
        #expect(title(.limit(UUID()), nil, "Twitch") == "Emma wants Twitch for the rest of today")
        #expect(title(.downtime(UUID()), nil, nil) == "Emma wants more time until Downtime ends")
        #expect(title(.alwaysAllow, nil, "Twitch") == "Emma wants Twitch Always Allowed")
    }
}
