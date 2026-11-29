import Foundation
import Testing
@testable import ThymeCore

struct UsageHeatmapTests {
    let app = UUID()
    let other = UUID()

    func sample(_ item: UUID, _ day: DayKey, hour: Int, _ seconds: Double) -> UsageSample {
        let start = day.start(in: utc).addingTimeInterval(Double(hour) * 3600 + 60)
        return UsageSample(id: UUID(), kidID: testKid.id, itemID: item, day: day, start: start,
                           end: start.addingTimeInterval(seconds), seconds: seconds)
    }

    /// testDay, 2026-11-14, is a Saturday.
    @Test func averagesEachHourOverTheReportedDaysOfItsWeekday() {
        let lastWeek = testDay.adding(days: -7, calendar: utc)
        let twoWeeks = testDay.adding(days: -14, calendar: utc)
        let friday = testDay.adding(days: -1, calendar: utc)
        let old = testDay.adding(days: -28, calendar: utc)
        let byDay: [DayKey: [UsageSample]] = [
            lastWeek: [sample(app, lastWeek, hour: 20, 1200), sample(other, lastWeek, hour: 9, 600)],
            twoWeeks: [sample(app, twoWeeks, hour: 20, 600)],
            friday: [sample(other, friday, hour: 8, 60)],
            // Older than four weeks.
            old: [sample(app, old, hour: 20, 9000)],
        ]
        let map = UsageHeatmap.build(today: testDay, now: at(12, 30), calendar: utc, samples: { byDay[$0] ?? [] },
                                     counts: { $0.itemID == app })
        #expect(map.reportedDays == 3)
        // Two Saturdays reported; today didn't, so it isn't counted.
        #expect(map.cell(weekday: 7, hour: 20) == .init(weekday: 7, hour: 20, seconds: 900, days: 2))
        #expect(map.cell(weekday: 7, hour: 9).seconds == 0)
        // Friday reported other apps only.
        #expect(map.cell(weekday: 6, hour: 20) == .init(weekday: 6, hour: 20, seconds: 0, days: 1))
        #expect(map.cell(weekday: 1, hour: 20).seconds == nil)
        #expect(map.max == 900)
        #expect(map.busiest?.hour == 20)
        #expect(map.level(map.cell(weekday: 7, hour: 20)) == 3)
        #expect(map.level(map.cell(weekday: 6, hour: 20)) == 0)
    }

    @Test func todayCountsOnlyTheHoursThatHaveBegun() {
        let lastWeek = testDay.adding(days: -7, calendar: utc)
        let byDay: [DayKey: [UsageSample]] = [
            testDay: [sample(app, testDay, hour: 10, 300)],
            lastWeek: [sample(app, lastWeek, hour: 10, 100), sample(app, lastWeek, hour: 18, 1800)],
        ]
        let map = UsageHeatmap.build(today: testDay, now: at(12, 30), calendar: utc, samples: { byDay[$0] ?? [] },
                                     counts: { _ in true })
        #expect(map.cell(weekday: 7, hour: 10) == .init(weekday: 7, hour: 10, seconds: 200, days: 2))
        #expect(map.cell(weekday: 7, hour: 12).days == 2)
        #expect(map.cell(weekday: 7, hour: 18) == .init(weekday: 7, hour: 18, seconds: 1800, days: 1))
        #expect(map.level(map.cell(weekday: 7, hour: 10)) == 1)
    }

    @Test func oneDaysHourCountsAtMostAnHour() {
        let lastWeek = testDay.adding(days: -7, calendar: utc)
        let byDay: [DayKey: [UsageSample]] = [
            lastWeek: [sample(app, lastWeek, hour: 0, 3600), sample(app, lastWeek, hour: 0, 3600),
                       sample(other, lastWeek, hour: 0, 3600), sample(app, lastWeek, hour: 1, 600)],
            testDay: [sample(app, testDay, hour: 0, 600)],
        ]
        let map = UsageHeatmap.build(today: testDay, now: at(12, 30), calendar: utc, samples: { byDay[$0] ?? [] },
                                     counts: { _ in true })
        // Three hours of samples in one hour count as one; today's 10 min still adds.
        #expect(map.cell(weekday: 7, hour: 0) == .init(weekday: 7, hour: 0, seconds: (3600 + 600) / 2, days: 2))
        #expect(map.max <= 3600)
    }

    @Test func oneBusyHourDoesntFlattenTheRest() {
        let days = (1...4).map { testDay.adding(days: -7 * $0, calendar: utc) }
        var byDay = [DayKey: [UsageSample]]()
        for day in days { byDay[day] = (8..<22).map { sample(app, day, hour: $0, 600) } }
        byDay[days[0]]!.append(sample(app, days[0], hour: 0, 3 * 3600))
        let map = UsageHeatmap.build(today: testDay, now: at(23, 30), calendar: utc, samples: { byDay[$0] ?? [] },
                                     counts: { _ in true })
        #expect(map.level(map.cell(weekday: 7, hour: 0)) == 3)
        #expect((8..<22).allSatisfy { map.level(map.cell(weekday: 7, hour: $0)) == 2 })
    }

    @Test func levelsAreFixedBandsOfMinutes() {
        let map = UsageHeatmap(cells: [], reportedDays: 0)
        let levels = [0.0, 3, 10, 20, 45].map { map.level(.init(weekday: 1, hour: 0, seconds: $0 * 60, days: 1)) }
        #expect(levels == [0, 1, 2, 3, 4])
        #expect(map.level(.init(weekday: 1, hour: 0, seconds: nil, days: 0)) == 0)
    }

    @Test func bandsMatchTheLevels() {
        let map = UsageHeatmap(cells: [], reportedDays: 0)
        #expect(map.bands.map(\.level) == [0, 1, 2, 3, 4])
        #expect(map.bands.map(\.from) == [0, 0, 300, 900, 1800])
        #expect(map.bands.map(\.to) == [nil, 300, 900, 1800, nil])
        // Each band's start, and a value just under its end, get its level.
        for band in map.bands.dropFirst() {
            let low = band.from == 0 ? 1 : band.from
            #expect(map.level(.init(weekday: 1, hour: 0, seconds: low, days: 1)) == band.level)
            if let to = band.to { #expect(map.level(.init(weekday: 1, hour: 0, seconds: to - 1, days: 1)) == band.level) }
        }
    }

    @Test func emptyWithoutUse() {
        let map = UsageHeatmap.build(today: testDay, now: at(12, 0), calendar: utc, samples: { _ in [] }, counts: { _ in true })
        #expect(map.isEmpty && map.busiest == nil && map.reportedDays == 0)
        #expect(map.cells.joined().allSatisfy { $0.seconds == nil })
    }

    // MARK: - By place

    func stay(_ whereabouts: Whereabouts, _ day: DayKey, from: Double, to: Double) -> PlaceStay {
        let start = day.start(in: utc)
        return PlaceStay(whereabouts: whereabouts, start: start.addingTimeInterval(from * 3600),
                         end: start.addingTimeInterval(to * 3600), isOpen: false)
    }

    func placeMap(_ byDay: [DayKey: [UsageSample]], stays: [PlaceStay]?) -> UsageHeatmap {
        UsageHeatmap.build(today: testDay, now: at(23, 30), calendar: utc, stays: stays, samples: { byDay[$0] ?? [] },
                           counts: { _ in true })
    }

    @Test func eachHourNamesThePlaceWithTheMostUse() {
        let home = Whereabouts.place(UUID()), school = Whereabouts.place(UUID())
        // 9:01–9:41 at home, 9:41–10:01 at school: 40 and 20 minutes of one sample.
        let byDay = [testDay: [sample(app, testDay, hour: 9, 3600)]]
        let stays = [stay(home, testDay, from: 9, to: 9 + 41.0 / 60), stay(school, testDay, from: 9 + 41.0 / 60, to: 11)]
        let map = placeMap(byDay, stays: stays)
        #expect(map.cell(weekday: 7, hour: 9).whereabouts == home)
        #expect(map.places == [home, school])
    }

    @Test func aSampleAcrossTwoStaysIsSharedByOverlap() {
        let home = Whereabouts.place(UUID()), school = Whereabouts.place(UUID())
        // 10:01–10:31 straddles 10:21: 20 minutes at home, 10 at school; 11:01–11:21 all at school.
        let byDay = [testDay: [sample(app, testDay, hour: 10, 1800), sample(app, testDay, hour: 11, 1200)]]
        let stays = [stay(home, testDay, from: 0, to: 10 + 21.0 / 60), stay(school, testDay, from: 10 + 21.0 / 60, to: 12)]
        let map = placeMap(byDay, stays: stays)
        #expect(map.cell(weekday: 7, hour: 10).whereabouts == home)
        // School: 10 + 20 minutes beats home's 20.
        #expect(map.places == [school, home])
    }

    @Test func onlyTheTopFivePlacesGetColours() {
        let named = (0..<6).map { _ in Whereabouts.place(UUID()) }
        // Hour h at place h, used (6 − h) × 5 minutes: the sixth place has the least.
        let samples = (0..<6).map { sample(app, testDay, hour: $0, Double(6 - $0) * 300) }
        let stays = (0..<6).map { stay(named[$0], testDay, from: Double($0), to: Double($0) + 1) }
        let map = placeMap([testDay: samples], stays: stays)
        #expect(map.places == Array(named.prefix(5)))
        #expect(map.cell(weekday: 7, hour: 0).whereabouts == named[0])
        #expect(map.cell(weekday: 7, hour: 5).whereabouts == nil && map.cell(weekday: 7, hour: 5).isPlaced)
        #expect(map.cell(weekday: 7, hour: 5).seconds == 300)
    }

    @Test func timeOutsideEveryStayIsWhileMoving() {
        let home = Whereabouts.place(UUID())
        let byDay = [testDay: [sample(app, testDay, hour: 15, 600), sample(app, testDay, hour: 8, 60)]]
        let map = placeMap(byDay, stays: [stay(home, testDay, from: 7, to: 9), stay(.elsewhere, testDay, from: 20, to: 21)])
        #expect(map.cell(weekday: 7, hour: 15).whereabouts == .unknown)
        #expect(map.cell(weekday: 7, hour: 8).whereabouts == home)
        #expect(map.places == [.unknown, home])
    }

    @Test func useBeforeTheFirstStayOrOnADayWithoutOneHasNoPlace() {
        let home = Whereabouts.place(UUID())
        let earlier = testDay.adding(days: -3, calendar: utc), yesterday = testDay.adding(days: -1, calendar: utc)
        // Location starts at 12:00 today: this morning's and earlier days' use isn't while moving.
        let byDay = [testDay: [sample(app, testDay, hour: 9, 600), sample(app, testDay, hour: 14, 300)],
                     earlier: [sample(app, earlier, hour: 10, 3000)]]
        let map = placeMap(byDay, stays: [stay(home, testDay, from: 12, to: 18)])
        #expect(map.places == [home])
        #expect(map.cell(weekday: 7, hour: 9).whereabouts == nil && !map.cell(weekday: 7, hour: 9).isPlaced)
        #expect(map.cell(weekday: 7, hour: 14).whereabouts == home)
        let weekday = utc.component(.weekday, from: earlier.start(in: utc))
        #expect(map.cell(weekday: weekday, hour: 10).whereabouts == nil && map.cell(weekday: weekday, hour: 10).seconds == 3000)
        // A day with no stay after location began (it was off): its use has no place either.
        let off = placeMap([yesterday: [sample(app, yesterday, hour: 10, 600)], testDay: [sample(app, testDay, hour: 14, 60)]],
                           stays: [stay(home, earlier, from: 0, to: 1), stay(home, testDay, from: 12, to: 18)])
        #expect(off.places == [home])
        let yesterdayWeekday = utc.component(.weekday, from: yesterday.start(in: utc))
        #expect(!off.cell(weekday: yesterdayWeekday, hour: 10).isPlaced && off.cell(weekday: yesterdayWeekday, hour: 10).whereabouts == nil)
    }

    @Test func anHourNamesAPlaceOnlyWhenMostOfItsUseHasOne() {
        let home = Whereabouts.place(UUID())
        let lastWeek = testDay.adding(days: -7, calendar: utc), twoWeeks = testDay.adding(days: -14, calendar: utc)
        // The same weekday hour: 40 min with no location two weeks ago, then 20 min a week ago and 20 min today at home.
        let byDay = [twoWeeks: [sample(app, twoWeeks, hour: 20, 2400)],
                     lastWeek: [sample(app, lastWeek, hour: 20, 1200)],
                     testDay: [sample(app, testDay, hour: 20, 1200)]]
        let stays = [stay(home, lastWeek, from: 19, to: 22), stay(home, testDay, from: 19, to: 22)]
        let half = placeMap(byDay, stays: stays).cell(weekday: 7, hour: 20)
        #expect(half.isPlaced && half.whereabouts == home)
        // Only today's 20 of 80 minutes placed: the square isn't named.
        let less = placeMap(byDay, stays: [stay(home, testDay, from: 19, to: 22)])
            .cell(weekday: 7, hour: 20)
        #expect(!less.isPlaced && less.whereabouts == nil && less.seconds != nil)
    }

    @Test func withoutStaysNoCellHasAPlace() {
        let byDay = [testDay: [sample(app, testDay, hour: 9, 1200)]]
        let plain = placeMap(byDay, stays: nil)
        #expect(plain.places.isEmpty && plain.cells.joined().allSatisfy { $0.whereabouts == nil })
        let placed = placeMap(byDay, stays: [stay(.elsewhere, testDay, from: 0, to: 24)])
        #expect(plain.cells.joined().map(\.seconds) == placed.cells.joined().map(\.seconds))
        #expect(plain.level(plain.cell(weekday: 7, hour: 9)) == placed.level(placed.cell(weekday: 7, hour: 9)))
    }

    @Test func rangesChooseHowFarBack() {
        let eightBack = testDay.adding(days: -8, calendar: utc)
        let longAgo = testDay.adding(days: -300, calendar: utc)
        let byDay: [DayKey: [UsageSample]] = [
            eightBack: [sample(app, eightBack, hour: 9, 600)],
            longAgo: [sample(app, longAgo, hour: 9, 1200)],
        ]
        func map(_ range: UsageHeatmap.Range, first: DayKey? = longAgo) -> UsageHeatmap {
            UsageHeatmap.build(today: testDay, now: at(12, 30), days: range.days(today: testDay, first: first, calendar: utc),
                               calendar: utc, samples: { byDay[$0] ?? [] }, counts: { _ in true })
        }
        #expect(map(.week).isEmpty && map(.week).reportedDays == 0 && map(.week).spanDays == 7)
        #expect(map(.month).reportedDays == 1 && map(.month).spanDays == 28)
        let year = map(.year)
        #expect(year.reportedDays == 2 && year.spanDays == 364)
        // All time: from 300 days back through today.
        #expect(UsageHeatmap.Range.allTime.days(today: testDay, first: longAgo, calendar: utc) == 301)
        #expect(map(.allTime).reportedDays == 2 && map(.allTime).spanDays == 301)
        #expect(UsageHeatmap.Range.allTime.days(today: testDay, first: nil, calendar: utc) == 1)
        #expect(UsageHeatmap.Range.allTime.days(today: testDay, first: testDay.adding(days: -5000, calendar: utc),
                                                calendar: utc) == UsageHeatmap.maxDays)
        // The default is still 4 weeks.
        let byDefault = UsageHeatmap.build(today: testDay, now: at(12, 30), calendar: utc, samples: { byDay[$0] ?? [] },
                                           counts: { _ in true })
        #expect(byDefault == map(.month))
    }
}
