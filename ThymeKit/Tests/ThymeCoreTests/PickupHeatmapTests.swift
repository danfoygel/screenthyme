import Foundation
import Testing
@testable import ThymeCore

struct PickupHeatmapTests {
    let app = UUID()

    func report(_ day: DayKey, updatedAt: Date? = nil, _ hours: [(hour: Int, pickups: Int, notifications: Int)]) -> PickupReport {
        let start = day.start(in: utc)
        return PickupReport(kidID: testKid.id, day: day, updatedAt: updatedAt ?? day.end(in: utc), hours: hours.map {
            PickupReport.Hour(start: start.addingTimeInterval(Double($0.hour) * 3600), pickupsWithoutApp: 0, firstPickup: nil,
                              apps: [.init(itemID: app, bundleID: "com.example.app", pickups: $0.pickups,
                                           notifications: $0.notifications)])
        })
    }

    /// testDay, 2026-11-14, is a Saturday.
    @Test func averagesEachHourOverTheReportedDaysOfItsWeekday() {
        let lastWeek = testDay.adding(days: -7, calendar: utc)
        let twoWeeks = testDay.adding(days: -14, calendar: utc)
        let friday = testDay.adding(days: -1, calendar: utc)
        let old = testDay.adding(days: -28, calendar: utc)
        let byDay: [DayKey: PickupReport] = [
            lastWeek: report(lastWeek, [(8, 3, 10)]),
            twoWeeks: report(twoWeeks, [(8, 1, 0), (20, 2, 4)]),
            friday: report(friday, [(7, 5, 1)]),
            old: report(old, [(8, 100, 100)]),
        ]
        let map = PickupHeatmap.build(today: testDay, now: at(12, 30), calendar: utc, reports: { byDay[$0] })
        #expect(map.pickups.reportedDays == 3 && map.notifications.reportedDays == 3)
        #expect(map.pickups.cell(weekday: 7, hour: 8).value == 2)
        #expect(map.pickups.cell(weekday: 7, hour: 8).days == 2)
        #expect(map.notifications.cell(weekday: 7, hour: 8).value == 5)
        #expect(map.pickups.cell(weekday: 7, hour: 20).value == 1)
        #expect(map.pickups.cell(weekday: 6, hour: 7).value == 5)
        #expect(map.pickups.cell(weekday: 6, hour: 7).days == 1)
        // A reported day's quiet hour is 0; a weekday with no report isn't known.
        #expect(map.pickups.cell(weekday: 6, hour: 9).value == 0)
        #expect(map.pickups.cell(weekday: 2, hour: 9).value == nil)
        #expect(map.pickups.busiest?.weekday == 6 && map.pickups.busiest?.hour == 7)
    }

    @Test func pastDaysAreCoveredInFullAndTodayUpToNow() {
        let friday = testDay.adding(days: -1, calendar: utc)
        let byDay: [DayKey: PickupReport] = [
            testDay: report(testDay, updatedAt: at(10, 15), [(9, 1, 1)]),
            friday: report(friday, updatedAt: friday.start(in: utc).addingTimeInterval(18.5 * 3600), [(9, 1, 1)]),
        ]
        let map = PickupHeatmap.build(today: testDay, now: at(12, 30), calendar: utc, reports: { byDay[$0] })
        // Hours after the report's last change were quiet, not unreported.
        #expect(map.pickups.cell(weekday: 7, hour: 12).days == 1)
        #expect(map.pickups.cell(weekday: 7, hour: 11).value == 0)
        #expect(map.pickups.cell(weekday: 7, hour: 13).value == nil)
        #expect(map.pickups.cell(weekday: 6, hour: 23).days == 1)
        #expect(map.pickups.cell(weekday: 6, hour: 23).value == 0)

        // Today's later hours aren't covered even by a report from later on (a clock running ahead).
        let ahead: [DayKey: PickupReport] = [testDay: report(testDay, updatedAt: at(22, 0), [(9, 1, 1)])]
        let early = PickupHeatmap.build(today: testDay, now: at(12, 30), calendar: utc, reports: { ahead[$0] })
        #expect(early.pickups.cell(weekday: 7, hour: 12).days == 1)
        #expect(early.pickups.cell(weekday: 7, hour: 13).value == nil)
    }

    @Test func levelsUseFixedCountsPerHour() {
        let map = PickupHeatmap.build(today: testDay, now: at(23, 30), calendar: utc, reports: { _ in nil })
        #expect(map.pickups.isEmpty && map.pickups.cells.joined().allSatisfy { $0.value == nil })
        func cell(_ value: Double?) -> UsageHeatmap.Cell { .init(weekday: 1, hour: 0, value: value, days: 1) }
        let pickups = map.pickups, notifications = map.notifications
        #expect([nil, 0, 1, 2, 3.9, 4, 8, 50].map { pickups.level(cell($0)) } == [0, 0, 1, 2, 2, 3, 4, 4])
        #expect([0.5, 3, 10, 25].map { notifications.level(cell($0)) } == [1, 2, 3, 4])
    }

    @Test func coversTheChosenSpan() {
        let old = testDay.adding(days: -100, calendar: utc)
        let byDay: [DayKey: PickupReport] = [old: report(old, [(8, 4, 0)])]
        let month = PickupHeatmap.build(today: testDay, now: at(12, 30), calendar: utc, reports: { byDay[$0] })
        #expect(month.pickups.reportedDays == 0 && month.pickups.spanDays == 28)
        let year = PickupHeatmap.build(today: testDay, now: at(12, 30), days: UsageHeatmap.Range.year.days(today: testDay, first: old),
                                       calendar: utc, reports: { byDay[$0] })
        #expect(year.pickups.reportedDays == 1 && year.pickups.spanDays == 364)
        #expect(year.pickups.max == 4)
    }
}
