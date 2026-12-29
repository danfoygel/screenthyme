import Foundation
import Testing
@testable import ThymeCore

struct ReconstructionTests {
    let youtube = UUID(), roblox = UUID()

    @Test func exactTotalsAndOneBlockPerSession() {
        let (_, result) = timeline([SyntheticSession(item: youtube, start: at(16, 0), minutes: 30)])
        #expect(result.totalMinutes == 30)
        #expect(result.items[youtube]?.minutes == 30)
        #expect(result.appMinutes == 30)
        let blocks = result.blocks.filter { $0.itemID == youtube }
        #expect(blocks.count == 1)
        #expect(blocks.first?.start == at(16, 0) && blocks.first?.end == at(16, 30))
        #expect(blocks.first?.intensity == 1)
        #expect(result.inUse.allSatisfy { !$0.inferred })
    }

    @Test func sequentialAppsSplitAtTheWake() {
        let (_, result) = timeline([
            SyntheticSession(item: youtube, start: at(16, 0), minutes: 20),
            SyntheticSession(item: roblox, start: at(16, 20), minutes: 15),
        ])
        #expect(result.items[youtube]?.minutes == 20)
        #expect(result.items[roblox]?.minutes == 14)  // the last odd minute is still pending: no wake yet
        #expect(result.blocks.first { $0.itemID == roblox }?.start == at(16, 20))
        #expect(result.runs.count == 1)
    }

    @Test func separateSessionsAreSeparateBlocks() {
        let (_, result) = timeline([
            SyntheticSession(item: youtube, start: at(9, 0), minutes: 10),
            SyntheticSession(item: youtube, start: at(15, 0), minutes: 10),
        ])
        #expect(result.runs.count == 2)
        #expect(result.blocks.filter { $0.itemID == youtube }.count == 2)
        #expect(result.items[youtube]?.minutes == 20)
    }

    @Test func useAfterIdleIsPlacedWhenThePhoneWasInUse() {
        // Roblox's first sample covers 9:10 (the previous wake) to 9:42; the phone was idle until 9:40.
        let (input, result) = timeline([
            SyntheticSession(item: youtube, start: at(9, 0), minutes: 10),
            SyntheticSession(item: roblox, start: at(9, 40), minutes: 4),
        ])
        #expect(input.samples.contains { $0.itemID == roblox && $0.start == at(9, 10) })
        let blox = result.blocks.filter { $0.itemID == roblox }
        #expect(blox.count == 1)
        #expect(blox.first?.start == at(9, 40) && blox.first?.end == at(9, 44))
        #expect(blox.first?.intensity == 1 && blox.first?.somewhereIn == nil)
    }

    @Test func fastSwitchingKeepsExactTotals() {
        let trace = SyntheticScenario.fastSwitching.trace(kid: testKid, day: testDay, calendar: utc)
        let result = Reconstructor.build(DayInput(fires: trace.fires(calendar: utc), samples: trace.samples, dayStart: dayStart))
        let ids = Dictionary(uniqueKeysWithValues: trace.items.map { ($0.name!, $0.id) })
        #expect(result.items[ids["YouTube"]!]?.minutes == 20)
        #expect(result.items[ids["Messages"]!]?.minutes == 10)
        #expect(result.items[ids["TikTok"]!]?.minutes == 30)
        // Several apps per 2-minute wake: partial intensity.
        #expect(result.blocks.contains { $0.intensity < 1 })
    }

    @Test func catchUpBurstIsBeforeTrackingAndMisfireDropped() {
        // A registration at 14:20; iOS holds total fires until 15:00, then replays them.
        let options = SyntheticOptions(catchUp: [DateInterval(start: at(14, 20), end: at(15, 0))],
                                       injected: [FirePoint(minute: 60, at: at(0, 1))])
        let (entries, samples) = SyntheticTrace.generate(kid: testKid.id, sessions: [
            SyntheticSession(item: youtube, start: at(14, 0), minutes: 90),
        ], options: options, calendar: utc)
        let input = DayInput(dayStart: dayStart,
                             total: DayInput(entries: entries, samples: [], dayStart: dayStart).total,
                             samples: samples, trackingStarts: [at(14, 50)])
        let result = Reconstructor.build(input)
        // Held minutes 20–60 arrive at 15:00, 10 min after the registration: 10 are real, 32 before tracking.
        #expect(result.preTrackingMinutes == 32)
        #expect(result.suspectFires == 1)
        #expect(result.items[youtube]?.minutes == 90)
    }

    @Test func unorderedCatchUpIsNotSuspect() {
        var points = (1...143).shuffled().enumerated().map { index, minute in
            FirePoint(minute: minute, at: at(17, 39, 41.9 + Double(index) * 0.004))
        }
        points.append(FirePoint(minute: 144, at: at(17, 45)))
        let result = Reconstructor.build(DayInput(dayStart: dayStart, total: points, trackingStarts: [at(17, 39)]))
        #expect(result.totalMinutes == 144)
        #expect(result.suspectFires == 0)
        // The minute that fits in the 42 s since registration counts as real.
        #expect(result.preTrackingMinutes == 142)
        #expect(result.inUse.count == 2)
    }

    @Test func clockMinutesMatchTheLadderAtNormalSpeed() {
        let (_, result) = timeline([
            SyntheticSession(item: youtube, start: at(9, 0), minutes: 10),
            SyntheticSession(item: roblox, start: at(15, 0), minutes: 30),
        ])
        #expect(result.totalMinutes == 40 && result.clockMinutes == 40)
    }

    @Test func clockMinutesCapALadderRunningFasterThanTheClock() {
        // An app with an ad's web view: iOS counts two minutes for each one that passes, a fire every 30 s from 14:00;
        // then 10 min at normal speed after a break.
        var points = (1...61).map { FirePoint(minute: $0, at: at(14, 0, Double($0) * 30)) }
        points += (62...71).map { FirePoint(minute: $0, at: at(16, $0 - 61)) }
        let result = Reconstructor.build(DayInput(dayStart: dayStart, total: points))
        #expect(result.totalMinutes == 71)
        #expect(result.suspectFires == 0)
        // The first fire's minute fills the minute before it, the other 60 take 30 s each: 31 min, then 10.
        #expect(result.clockMinutes == 41)
    }

    @Test func clockMinutesAbsorbAWakesJitter() {
        // A wake every minute of use, each delivered up to 8 s late, at random: the run still counts every minute.
        var generator = SystemRandomNumberGenerator()
        let points = (1...45).map { FirePoint(minute: $0, at: at(10, $0, Double.random(in: 0...8, using: &generator))) }
        let result = Reconstructor.build(DayInput(dayStart: dayStart, total: points))
        #expect(result.clockMinutes == 45)
    }

    @Test func clockMinutesKeepTheMinutesBeforeTracking() {
        var points = (1...143).map { FirePoint(minute: $0, at: at(17, 39, 41.9 + Double($0) * 0.004)) }
        points.append(FirePoint(minute: 144, at: at(17, 45)))
        let result = Reconstructor.build(DayInput(dayStart: dayStart, total: points, trackingStarts: [at(17, 39)]))
        #expect(result.preTrackingMinutes == 142)
        #expect(result.clockMinutes == 144)
    }

    @Test func clockMinutesStillCapAFastCountAfterACatchUp() {
        // A registration at 17:39 while the phone is in use: 143 minutes replayed in a burst (142 before tracking), then
        // an app with an ad's web view: 60 more minutes counted in 30, one fire every 30 s.
        var points = (1...143).map { FirePoint(minute: $0, at: at(17, 39, 41.9 + Double($0) * 0.004)) }
        points += (144...203).map { FirePoint(minute: $0, at: at(17, 40, Double($0 - 143) * 30)) }
        let result = Reconstructor.build(DayInput(dayStart: dayStart, total: points, trackingStarts: [at(17, 39)]))
        #expect(result.totalMinutes == 203)
        #expect(result.preTrackingMinutes == 142)
        // 142 before tracking, then a run from 17:38:42 to 18:10: about 31 min.
        #expect(abs(result.clockMinutes - 173) <= 1)
    }

    @Test func clockMinutesStillCapAFastCountAfterALateCatchUp() {
        // Minute 19 at 14:19, a registration at 14:50, and iOS holds the fires until 15:00, then replays minutes
        // 20–61 at once: 32 before tracking, 10 real ones at 14:50–15:00, not squeezed. Then an app with an ad's web
        // view: 60 more minutes counted in 30, one fire every 30 s.
        var points = [FirePoint(minute: 19, at: at(14, 19))]
        points += (20...61).map { FirePoint(minute: $0, at: at(15, 0, Double($0 - 20) * 0.01)) }
        points += (62...121).map { FirePoint(minute: $0, at: at(15, 0, 0.41 + Double($0 - 61) * 30)) }
        let result = Reconstructor.build(DayInput(dayStart: dayStart, total: points, trackingStarts: [at(14, 50)]))
        #expect(result.totalMinutes == 121)
        #expect(result.preTrackingMinutes == 32)
        // 19, then 32 before tracking, then a run from 14:50 to 15:30 holding 70 minutes, capped at its 40: the 9
        // replayed minutes that fit in 14:50–15:00 don't raise the cap again.
        #expect(abs(result.clockMinutes - 91) <= 1)
    }

    @Test func clockMinutesKeepReplaysWithNoTrackingStart() {
        // A restart's replay with no tracking start journaled, split in two by a 40 s pause in the rolls: the second
        // delivery's minutes are squeezed into those 40 s, but they're replays, so they all count.
        var points = (1...60).map { FirePoint(minute: $0, at: at(8, 0, Double($0) * 0.4)) }
        points += (61...120).map { FirePoint(minute: $0, at: at(8, 1, Double($0 - 60) * 0.4)) }
        let result = Reconstructor.build(DayInput(dayStart: dayStart, total: points))
        #expect(result.totalMinutes == 120)
        #expect(result.clockMinutes == 120)
    }

    @Test func liveStatus() {
        let (input, result) = timeline([SyntheticSession(item: youtube, start: at(16, 0), minutes: 30)])
        #expect(LiveStatus.compute(result, input: input, now: at(16, 31)) ==
            LiveStatus(inUse: true, probableItem: youtube, probableSince: at(16, 0), lastActiveAt: at(16, 30)))
        #expect(LiveStatus.compute(result, input: input, now: at(17, 0)) ==
            LiveStatus(inUse: false, probableItem: nil, lastActiveAt: at(16, 30)))
        #expect(!LiveStatus.compute(result, input: input, now: at(12, 0)).inUse)
    }

    @Test func liveStatusNamesTheAppFromAStaleFetch() {
        var (input, result) = timeline([SyntheticSession(item: youtube, start: at(16, 0), minutes: 30)])
        input.samples.removeAll { $0.end > at(16, 20) }
        #expect(LiveStatus.compute(result, input: input, now: at(16, 31)) ==
            LiveStatus(inUse: true, probableItem: youtube, isStale: true, lastActiveAt: at(16, 30)))
    }

    @Test func liveStatusIgnoresAStaleFetchFromAnEarlierRun() {
        var (input, result) = timeline([
            SyntheticSession(item: youtube, start: at(9, 0), minutes: 10),
            SyntheticSession(item: roblox, start: at(16, 0), minutes: 10),
        ])
        input.samples.removeAll { $0.end > at(12, 0) }
        #expect(LiveStatus.compute(result, input: input, now: at(16, 11)) ==
            LiveStatus(inUse: true, probableItem: nil, lastActiveAt: at(16, 10)))
    }

    @Test func liveStatusSkipsAHiddenApp() {
        var (input, result) = timeline([SyntheticSession(item: youtube, start: at(16, 0), minutes: 30)])
        let latest = input.samples.map(\.end).max()!
        var hidden = input.samples.first { $0.end == latest }!
        hidden.itemID = roblox
        hidden.seconds = 3600
        input.samples.append(hidden)
        #expect(LiveStatus.compute(result, input: input, now: at(16, 31)).probableItem == roblox)
        let live = LiveStatus.compute(result, input: input, now: at(16, 31)) { $0 != roblox }
        #expect(live.probableItem == youtube)
        #expect(live.probableSince == at(16, 0))
    }

    @Test func liveStatusSinceTheAppTookOver() {
        let (input, result) = timeline([
            SyntheticSession(item: youtube, start: at(16, 0), minutes: 20),
            SyntheticSession(item: roblox, start: at(16, 20), minutes: 15),
        ])
        let live = LiveStatus.compute(result, input: input, now: at(16, 35))
        #expect(live.probableItem == roblox)
        #expect(live.probableSince == at(16, 20))
    }

    @Test func liveStatusSinceStartsWithTheRun() {
        // The first fetch after a pause reaches back to the hour's start; the app's use began with the run.
        let (input, result) = timeline([
            SyntheticSession(item: youtube, start: at(9, 0), minutes: 10),
            SyntheticSession(item: youtube, start: at(15, 50), minutes: 20),
        ])
        let live = LiveStatus.compute(result, input: input, now: at(16, 10))
        #expect(live.probableItem == youtube)
        #expect(live.probableSince == at(15, 50))
    }

    @Test func overnightRest() {
        let yesterday = [DateInterval(start: at(-4, 0), end: at(-3, 0)), DateInterval(start: at(-3, -30), end: at(-2, -30))]
        let today = [DateInterval(start: at(0, 20), end: at(0, 25)), DateInterval(start: at(7, 45), end: at(8, 0)),
                     DateInterval(start: at(12, 0), end: at(18, 0))]
        // A late check at 12:20 splits the night: the longer half is the rest.
        #expect(Overnight.rest(yesterday: yesterday, today: today, dayStart: dayStart) ==
            DateInterval(start: at(0, 25), end: at(7, 45)))
        #expect(Overnight.rest(yesterday: yesterday, today: Array(today.dropFirst()), dayStart: dayStart) ==
            DateInterval(start: at(-3, 30), end: at(7, 45)))
        // No use yet this morning, or none yesterday: no night to show.
        #expect(Overnight.rest(yesterday: yesterday, today: [], dayStart: dayStart) == nil)
        #expect(Overnight.rest(yesterday: [], today: Array(today.dropFirst()), dayStart: dayStart) == nil)
        // A pause after the small hours isn't the night.
        #expect(Overnight.rest(yesterday: [], today: [DateInterval(start: at(7, 0), end: at(8, 0)),
                                                       DateInterval(start: at(12, 0), end: at(13, 0))],
                               dayStart: dayStart) == nil)
    }

    @Test func legacyItemFiresAreIgnored() {
        let fires = [
            UsageFire(id: UUID(), kidID: testKid.id, itemID: nil, minute: 1, firedAt: at(9, 1), day: testDay, epochID: nil),
            UsageFire(id: UUID(), kidID: testKid.id, itemID: youtube, minute: 25, firedAt: at(9, 2), day: testDay, epochID: nil),
        ]
        let result = Reconstructor.build(DayInput(fires: fires, samples: [], dayStart: dayStart))
        #expect(result.totalMinutes == 1)
    }

    @Test func displayNames() {
        let kid = UUID()
        #expect(TrackedItem(kidID: kid, kind: .app, identifier: "com.burbn.instagram", firstSeen: dayStart).displayName == "instagram")
        // A generic last part ("app", "client") names the platform, not the app: the part before it does.
        #expect(TrackedItem(kidID: kid, kind: .app, identifier: "ai.perplexity.app", firstSeen: dayStart).displayName == "perplexity")
        #expect(TrackedItem(kidID: kid, kind: .app, identifier: "com.spotify.client", firstSeen: dayStart).displayName == "spotify")
        #expect(TrackedItem(kidID: kid, kind: .app, identifier: "com.example.Foo.iOS", firstSeen: dayStart).displayName == "Foo")
        #expect(TrackedItem(kidID: kid, kind: .app, identifier: "app", firstSeen: dayStart).displayName == "app")
        #expect(TrackedItem(kidID: kid, kind: .domain, identifier: "www.youtube.com", firstSeen: dayStart).displayName == "youtube.com")
        #expect(TrackedItem(kidID: kid, kind: .app, identifier: "x", name: "X App", firstSeen: dayStart).displayName == "X App")
        #expect(TrackedItem.id(kid: kid, kind: .app, identifier: "a") == TrackedItem.id(kid: kid, kind: .app, identifier: "a"))
    }
}
