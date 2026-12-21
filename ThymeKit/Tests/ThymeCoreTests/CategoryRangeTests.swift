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

    /// Every day of the range adds up; an app whose minutes fell inside Safari's months ago is still its website's; an
    /// app the last import doesn't list (deleted) counts when it was used months ago, but not when used this week.
    @Test func aYearsTallyAddsEveryDayAndKeepsDeletedAppsHistory() {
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
        let old = today.adding(days: -200)
        let days = [
            [sample(game, 600, day: today), sample(deleted, 300, day: today, minute: 10)],
            [sample(game, 1200, day: old), sample(safari, 400, day: old, minute: 20), sample(shop, 400, day: old, minute: 20),
             sample(deleted, 900, day: old, minute: 40)],
        ]
        let tally = FamilyCategoryList.tally(days: days, items: items, range: .year, today: today, lastImport: lastImport)
        #expect(tally.seconds[game.id] == 1800)
        #expect(tally.seconds[deleted.id] == 1200)
        // The shop overlapped Safari; the deleted app was used this week and the import doesn't list it.
        #expect(tally.mirrored == [shop.id, deleted.id])

        // Used only months ago, a deleted app's time is its own.
        let older = [days[1]]
        let olderTally = FamilyCategoryList.tally(days: older, items: items, range: .year, today: today, lastImport: lastImport)
        #expect(olderTally.mirrored == [shop.id])
    }

    /// The week's tally is what the screen counted before the filters: the week's samples, the week's mirrored apps.
    @Test func aWeeksTallyIsTheWeeks() {
        let safari = app(WebMirror.browser, category: "Utilities")
        let shop = app("com.example.shop", category: "Shopping")
        let items = Dictionary(uniqueKeysWithValues: [safari, shop].map { ($0.id, $0) })
        let days = [[sample(safari, 300, day: today), sample(shop, 300, day: today)]]
        let tally = FamilyCategoryList.tally(days: days, items: items, range: .week, today: today, lastImport: nil)
        #expect(tally.seconds == [safari.id: 300, shop.id: 300])
        #expect(tally.mirrored == [shop.id])
    }
}
