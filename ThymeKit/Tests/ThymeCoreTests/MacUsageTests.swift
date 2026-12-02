import Foundation
import Testing
@testable import ThymeCore

struct MacUsageTests {
    let xcode = ForegroundState.Front(identifier: "com.apple.dt.Xcode", name: "Xcode")
    let safari = ForegroundState.Front(identifier: "com.apple.Safari", name: "Safari")
    let youtube = ForegroundState.Front(identifier: "youtube.com")

    @Test func spansCloseWhenTheFrontAppChangesOrNobodysThere() {
        var tracker = ForegroundTracker()
        #expect(tracker.update(ForegroundState(app: xcode, present: true), at: at(9, 0)).isEmpty)
        let switched = tracker.update(ForegroundState(app: safari, site: youtube, present: true), at: at(9, 10))
        #expect(switched == [ForegroundSpan(kind: .app, identifier: xcode.identifier, name: "Xcode", start: at(9, 0), end: at(9, 10))])
        // Polls with nothing new close nothing.
        #expect(tracker.update(ForegroundState(app: safari, site: youtube, present: true), at: at(9, 11)).isEmpty)
        #expect(tracker.open(at: at(9, 12)).map(\.identifier) == ["com.apple.Safari", "youtube.com"])

        let idle = tracker.update(ForegroundState(app: safari, site: youtube, present: false), at: at(9, 15))
        #expect(Set(idle.map(\.identifier)) == ["com.apple.Safari", "youtube.com"])
        #expect(idle.allSatisfy { $0.start == at(9, 10) && $0.end == at(9, 15) })
        #expect(tracker.open(at: at(9, 20)).isEmpty)

        // Back at the Mac: a new span from then.
        #expect(tracker.update(ForegroundState(app: safari, present: true), at: at(9, 30)).isEmpty)
        #expect(tracker.open(at: at(9, 31)) == [ForegroundSpan(kind: .app, identifier: safari.identifier, name: "Safari",
                                                                start: at(9, 30), end: at(9, 31))])
    }

    @Test func aNewTabClosesOnlyTheWebsite() {
        var tracker = ForegroundTracker()
        _ = tracker.update(ForegroundState(app: safari, site: youtube, present: true), at: at(9, 0))
        let closed = tracker.update(ForegroundState(app: safari, site: nil, present: true), at: at(9, 5))
        #expect(closed.map(\.identifier) == ["youtube.com"])
        #expect(tracker.open(at: at(9, 6)).map(\.start) == [at(9, 0)])
    }

    @Test func samplesAreCutAtFiresAndHoursAndKeepTheirIdsAsTheyGrow() {
        // From 9:58:30: fires at 9:59:30 and 10:00:30, and the hour between them.
        let span = ForegroundSpan(kind: .app, identifier: "com.apple.dt.Xcode", start: at(9, 58, 30), end: at(10, 0, 45))
        let samples = MacUsage.samples([span], kid: testKid.id, calendar: utc)
        #expect(samples.map(\.start) == [at(9, 58, 30), at(9, 59, 30), at(10, 0), at(10, 0, 30)])
        #expect(samples.map(\.seconds) == [60, 30, 30, 15])
        #expect(samples.map(\.reportedAt) == [at(9, 59, 30), at(10, 0), at(10, 0, 30), at(10, 0, 45)])
        #expect(samples.allSatisfy { $0.itemID == TrackedItem.id(kid: testKid.id, kind: .app, identifier: "com.apple.dt.Xcode") })

        var longer = span
        longer.end = at(10, 1)
        let again = MacUsage.samples([longer], kid: testKid.id, calendar: utc)
        #expect(again.map(\.id) == samples.map(\.id))
        #expect(again.last?.seconds == 30)
    }

    @Test func firesMarkEachMinuteOfAppUse() {
        let spans = [
            ForegroundSpan(kind: .app, identifier: "a", start: at(9, 0, 30), end: at(9, 2)),
            // Websites ride along with their browser's span; they don't add use.
            ForegroundSpan(kind: .domain, identifier: "youtube.com", start: at(9, 0, 30), end: at(9, 2)),
            ForegroundSpan(kind: .app, identifier: "b", start: at(10, 0), end: at(10, 1, 45)),
        ]
        let fires = MacUsage.fires(spans, kid: testKid.id, day: testDay, calendar: utc)
        #expect(fires.map(\.minute) == [1, 2, 3])
        #expect(fires.map(\.firedAt) == [at(9, 1, 30), at(10, 0, 30), at(10, 1, 30)])
        #expect(MacUsage.fires(spans, kid: testKid.id, day: testDay, calendar: utc).map(\.id) == fires.map(\.id))

        let input = DayInput(fires: fires, samples: MacUsage.samples(spans, kid: testKid.id, calendar: utc),
                             dayStart: dayStart)
        #expect(input.total.count == 3)
    }

    @Test func useUploadedLateIsStillPlaced() {
        // Two apps, uploaded whenever: samples cut at the fires and reported at their own ends place every minute.
        let spans = [
            ForegroundSpan(kind: .app, identifier: "a", start: at(9, 0), end: at(9, 5)),
            ForegroundSpan(kind: .app, identifier: "b", start: at(9, 5), end: at(9, 12)),
        ]
        let input = DayInput(fires: MacUsage.fires(spans, kid: testKid.id, day: testDay, calendar: utc),
                             samples: MacUsage.samples(spans, kid: testKid.id, calendar: utc), dayStart: dayStart)
        let blocks = Reconstructor.build(input).blocks
        #expect(blocks.count == 2)
        #expect(blocks.allSatisfy { $0.somewhereIn == nil })
    }

    @Test func aMacBrowsersBlocksGoByTheirWebsite() {
        let spans = [
            ForegroundSpan(kind: .app, identifier: "com.google.Chrome", start: at(9, 0), end: at(9, 6)),
            ForegroundSpan(kind: .domain, identifier: "youtube.com", start: at(9, 0), end: at(9, 6)),
        ]
        let chrome = TrackedItem.id(kid: testKid.id, kind: .app, identifier: "com.google.Chrome")
        let youtube = TrackedItem.id(kid: testKid.id, kind: .domain, identifier: "youtube.com")
        #expect(BuiltInApps.showsWebsites("com.google.Chrome"))
        var input = DayInput(fires: MacUsage.fires(spans, kid: testKid.id, day: testDay, calendar: utc),
                             samples: MacUsage.samples(spans, kid: testKid.id, calendar: utc), dayStart: dayStart)
        input.websites = [youtube]
        input.browsers = [chrome]
        let blocks = Reconstructor.build(input).blocks.filter { $0.itemID == chrome }
        #expect(!blocks.isEmpty)
        #expect(blocks.allSatisfy { $0.site == youtube })
    }

    @Test func firesCountOnlyTheDaysOwnPart() {
        let span = ForegroundSpan(kind: .app, identifier: "a", start: at(23, 59), end: at(24, 2))
        #expect(MacUsage.fires([span], kid: testKid.id, day: testDay, calendar: utc).map(\.minute) == [1])
        let next = MacUsage.fires([span], kid: testKid.id, day: testDay.adding(days: 1, calendar: utc), calendar: utc)
        #expect(next.map(\.minute) == [1, 2])
    }

    @Test func useEndsAfterTheLastInputOrTheLastVideo() {
        let now = at(10, 0)
        func end(idle: TimeInterval, heldAwakeNow: Bool = false, heldAwake: Date? = nil) -> Date {
            MacUsage.useEnd(now: now, secondsSinceInput: idle, grace: 30, heldAwakeNow: heldAwakeNow, heldAwake: heldAwake)
        }
        #expect(end(idle: 10) == now)
        // Away for 5 minutes: the use ended 30 s after the last input.
        #expect(end(idle: 300) == at(9, 55, 30))
        // A video still playing, and one that ended at 9:58 after the last input: not cut back before it.
        #expect(end(idle: 300, heldAwakeNow: true) == now)
        #expect(end(idle: 300, heldAwake: at(9, 58)) == at(9, 58))
        // A video before the last input changes nothing.
        #expect(end(idle: 300, heldAwake: at(9, 50)) == at(9, 55, 30))
    }

    @Test func categoriesAndDomains() {
        #expect(MacUsage.category(forApplicationCategory: "public.app-category.games") == "Games")
        #expect(MacUsage.category(forApplicationCategory: "public.app-category.puzzle-games") == "Games")
        #expect(MacUsage.category(forApplicationCategory: "public.app-category.developer-tools") == "Utilities")
        #expect(MacUsage.category(forApplicationCategory: "public.app-category.lifestyle") == "Other")
        #expect(MacUsage.category(forApplicationCategory: nil) == nil)

        #expect(MacUsage.domain(fromURL: "https://www.youtube.com/watch?v=1") == "youtube.com")
        #expect(MacUsage.domain(fromURL: "http://Docs.Google.com/") == "docs.google.com")
        #expect(MacUsage.domain(fromURL: "favorites://") == nil)
        #expect(MacUsage.domain(fromURL: "chrome://newtab/") == nil)
    }
}
