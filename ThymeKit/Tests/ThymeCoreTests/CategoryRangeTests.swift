import Foundation
import Testing
@testable import ThymeCore

/// The family Categories screen's range and kid filters: the days a range covers, the first day kept when the phone
/// holds less, and each kid's tally over the range.
struct CategoryRangeTests {
    let kid = UUID()
    let today = DayKey(year: 2026, month: 12, day: 21)

    func app(_ identifier: String, category: String? = "Games", firstSeen: Date? = nil) -> TrackedItem {
        TrackedItem(kidID: kid, kind: .app, identifier: identifier, category: category,
                    firstSeen: firstSeen ?? today.adding(days: -400).start())
    }

    /// `item`'s sample `minute` minutes into `day`, two minutes long.
    func sample(_ item: TrackedItem, _ seconds: Double, day: DayKey, minute: Int = 0) -> UsageSample {
        let start = day.start().addingTimeInterval(Double(minute) * 60)
        return UsageSample(id: UUID(), kidID: kid, itemID: item.id, day: day, start: start,
                           end: start.addingTimeInterval(120), seconds: seconds)
    }

    @Test func rangesAreRollingDaysWithTodayIncluded() {
        #expect(CategoryRange.allCases.map(\.dayCount) == [7, 30, 365])
        #expect(CategoryRange.week.days(today: today).first == today)
        #expect(CategoryRange.week.days(today: today).last == DayKey(year: 2026, month: 12, day: 15))
        #expect(CategoryRange.month.first(today: today) == DayKey(year: 2026, month: 11, day: 22))
        #expect(CategoryRange.year.days(today: today).count == 365)
        #expect(CategoryRange.year.first(today: today) == DayKey(year: 2025, month: 12, day: 22))
    }

    /// A phone that holds less than the range says from which day; one that holds it all, or nothing, says nothing.
    @Test func keptSinceIsTheFirstDayWhenThePhoneHoldsLess() {
        let march = DayKey(year: 2026, month: 3, day: 3)
        #expect(CategoryRange.year.keptSince(today: today, firstSampleDays: [march, nil]) == march)
        // The earliest kid's first day counts.
        #expect(CategoryRange.year.keptSince(today: today, firstSampleDays: [today, march]) == march)
        #expect(CategoryRange.month.keptSince(today: today, firstSampleDays: [march]) == nil)
        #expect(CategoryRange.year.keptSince(today: today, firstSampleDays: [CategoryRange.year.first(today: today)]) == nil)
        #expect(CategoryRange.year.keptSince(today: today, firstSampleDays: [nil]) == nil)
        #expect(CategoryRange.year.keptSince(today: today, firstSampleDays: []) == nil)
    }

    /// Every day of the range adds up. A week whose app's minutes fell inside Safari's leaves out that week's time
    /// only; an app the last import doesn't list (deleted) loses only the latest week's time, and keeps the time it
    /// had while it was installed.
    @Test func aYearsTallyAddsEveryWeekAndLeavesOutOnlyWebsiteWeeks() {
        let safari = app(WebMirror.browser, category: "Utilities")
        let game = app("com.example.game")
        let shop = app("com.example.shop", category: "Shopping")
        let deleted = app("com.example.deleted")
        // The last import listed the game (a scanned item matched to it), not the deleted app.
        var scanned = TrackedItem(kidID: kid, kind: .app, identifier: TrackedItem.scannedPrefix + "g", tokenData: Data([1]),
                                  firstSeen: today.adding(days: -400).start())
        scanned.match = game.id
        let items = Dictionary(uniqueKeysWithValues: [safari, game, shop, deleted, scanned].map { ($0.id, $0) })
        let lastImport = today.start()
        let old = today.adding(days: -200), older = today.adding(days: -300)
        let days = [
            today: [sample(game, 600, day: today), sample(deleted, 300, day: today, minute: 10)],
            // The shop inside Safari's time: its website.
            old: [sample(game, 1200, day: old), sample(safari, 400, day: old, minute: 20),
                  sample(shop, 400, day: old, minute: 20), sample(deleted, 900, day: old, minute: 40)],
            // The shop on its own: the app.
            older: [sample(shop, 500, day: older)],
            // Before the range.
            today.adding(days: -365): [sample(game, 5000, day: today.adding(days: -365))],
        ]
        let tally = FamilyCategoryList.tally(days: days, items: items, range: .year, today: today, lastImport: lastImport)
        #expect(tally.seconds[game.id] == 1800)
        #expect(tally.seconds[shop.id] == 500)
        #expect(tally.seconds[deleted.id] == 900)
        #expect(tally.seconds[safari.id] == 400)
    }

    /// An app used a few seconds at a time beside busier ones, every week of a month, stays the app's: the week's
    /// threshold for time inside other apps applies to each week, not the month's total.
    @Test func lightUseBesideBusierAppsStaysTheAppsOverAMonth() {
        let busy = app("com.example.busy")
        let clock = app("com.apple.mobiletimer", category: "Utilities")
        let items = Dictionary(uniqueKeysWithValues: [busy, clock].map { ($0.id, $0) })
        var days: [DayKey: [UsageSample]] = [:]
        for week in 0..<4 {
            let day = today.adding(days: -7 * week)
            days[day] = [sample(busy, 110, day: day), sample(clock, 40, day: day)]
        }
        let tally = FamilyCategoryList.tally(days: days, items: items, range: .month, today: today, lastImport: nil)
        #expect(tally.seconds[clock.id] == 160)
        #expect(tally.seconds[busy.id] == 440)
    }

    /// The week's tally is what the screen counted before the filters: the week's samples, less the week's mirrored
    /// apps.
    @Test func aWeeksTallyIsTheWeeks() {
        let safari = app(WebMirror.browser, category: "Utilities")
        let shop = app("com.example.shop", category: "Shopping")
        let items = Dictionary(uniqueKeysWithValues: [safari, shop].map { ($0.id, $0) })
        let lastWeek = today.adding(days: -7)
        let days = [today: [sample(safari, 300, day: today), sample(shop, 300, day: today)],
                    lastWeek: [sample(shop, 300, day: lastWeek)]]
        let tally = FamilyCategoryList.tally(days: days, items: items, range: .week, today: today, lastImport: nil)
        #expect(tally.seconds == [safari.id: 300])
    }
}
