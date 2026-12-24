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

    /// The wake alarm on time from 14:00 to 14:20, then behind during steady use: +7 after 8 min, +4 after 19, and the
    /// other 16 at once 90 s later. On time again from there.
    private var lateFires: [FirePoint] {
        (1...20).map { FirePoint(minute: $0, at: at(14, $0)) }
            + [FirePoint(minute: 27, at: at(14, 28)), FirePoint(minute: 31, at: at(14, 47)),
               FirePoint(minute: 47, at: at(14, 48, 30))]
            + (48...57).map { FirePoint(minute: $0, at: at(14, $0 + 1, 30)) }
    }

    @Test func lateMinutesFillTheEmptyTimeBeforeThem() {
        let result = Reconstructor.build(DayInput(dayStart: dayStart, total: lateFires))
        #expect(result.totalMinutes == 57)
        #expect(result.inUse.count == 57)
        // The 15 that don't fit in the 90 s are put back, faint, just before the 4 delivered at 14:47.
        let faint = result.inUse.filter(\.inferred)
        #expect(faint.count == 15)
        #expect(faint.first?.start == at(14, 28) && faint.last?.end == at(14, 43))
        // One run from 14:00 to the last fire, which holds every minute.
        #expect(result.runs == [DateInterval(start: at(14, 0), end: at(14, 58, 30))])
        #expect(result.clockMinutes == 57)
        // No two minutes overlap.
        #expect(zip(result.inUse, result.inUse.dropFirst()).allSatisfy { $0.end <= $1.start })
    }

    @Test func lateMinutesDeliveredOneFireEachAreTheSame() {
        // The 16 late minutes as 16 fires, a fraction of a second or 2.5 s apart.
        for gap in [0.004, 2.5] {
            let points = lateFires.filter { $0.minute != 47 }
                + (32...47).map { FirePoint(minute: $0, at: at(14, 48, 30 - Double(47 - $0) * gap)) }
            let result = Reconstructor.build(DayInput(dayStart: dayStart, total: points))
            #expect(result.inUse.filter { $0.inferred && $0.end <= at(14, 43) }.count == 15)
            #expect(result.clockMinutes == 57)
        }
    }

    @Test func aLongChainOfFastFiresIsntLate() {
        // On time from 14:00 to 14:10, then a fire every 26 s, close enough that all 30 are one delivery: a count
        // running faster than twice the clock is still capped at the time that passed.
        let points = (1...10).map { FirePoint(minute: $0, at: at(14, $0)) }
            + (11...40).map { FirePoint(minute: $0, at: at(14, 10, Double($0 - 10) * 26)) }
        let result = Reconstructor.build(DayInput(dayStart: dayStart, total: points))
        #expect(result.runs == [DateInterval(start: at(14, 0), end: at(14, 23))])
        #expect(result.clockMinutes == 23)
    }

    @Test func lateMinutesGoBackThroughEarlierGaps() {
        // Two slow stretches before the catch-up: 9 empty minutes before 14:29's delivery, 9 before 14:39's.
        let points = (1...19).map { FirePoint(minute: $0, at: at(14, $0)) }
            + [FirePoint(minute: 20, at: at(14, 29)), FirePoint(minute: 21, at: at(14, 39)),
               FirePoint(minute: 36, at: at(14, 40))]
        let result = Reconstructor.build(DayInput(dayStart: dayStart, total: points))
        let faint = result.inUse.filter(\.inferred)
        // The nearest gap first, then the end of the one before it.
        #expect(faint.map(\.start) == ([23, 24, 25, 26, 27] + Array(29...37)).map { at(14, $0) })
        #expect(result.clockMinutes == 36)
    }

    @Test func lateMinutesWithNoEmptyTimeStaySqueezed() {
        // In use every minute since midnight, then 15 minutes at once: nowhere to put them, so they share the minute
        // they came in and the run's length caps them.
        let points = (1...30).map { FirePoint(minute: $0, at: at(0, $0)) } + [FirePoint(minute: 45, at: at(0, 31))]
        #expect(Reconstructor.lateMinutes(15, in: 60) == 14)
        // Below `build`, which drops minutes the day hasn't had time for yet.
        let minutes = Reconstructor.inUseMinutes(points, dayStart: dayStart).minutes
        #expect(minutes.count == 45)
        let squeezed = minutes.filter(\.inferred)
        #expect(squeezed.count == 15 && squeezed.allSatisfy { $0.start >= at(0, 30).addingTimeInterval(-0.001) })
        #expect(Reconstructor.clockMinutes(minutes, runs: Reconstructor.mergeRuns(minutes), preTracking: 0) == 31)
    }

    @Test func aFastCountsMinutesArentLate() {
        // An app with an ad's web view, two minutes counted for each one that passes, and a wake missed now and then:
        // 4 minutes in 2. The phone was idle before 14:00, and stays so.
        let points = (1...30).map { FirePoint(minute: $0 * 4, at: at(14, $0 * 2)) }
        let result = Reconstructor.build(DayInput(dayStart: dayStart, total: points))
        #expect(result.totalMinutes == 120)
        // The first delivery's 4 minutes go back from 14:02.
        #expect(result.runs == [DateInterval(start: at(13, 58), end: at(15, 0))])
        #expect(result.clockMinutes == 62)
    }

    @Test func inUseStretchesJoinMinutesThatTouch() {
        let result = Reconstructor.build(DayInput(dayStart: dayStart, total: lateFires))
        // On time to 14:20, 7 more by 14:28, the late 15 (estimated), then on time again from 14:43.
        #expect(result.inUseStretches == [
            InUseMinute(start: at(14, 0), end: at(14, 20), inferred: false),
            InUseMinute(start: at(14, 21), end: at(14, 28), inferred: false),
            InUseMinute(start: at(14, 28), end: at(14, 43), inferred: true),
            InUseMinute(start: at(14, 43), end: at(14, 47), inferred: false),
            InUseMinute(start: at(14, 47, 30), end: at(14, 58, 30), inferred: false),
        ])
    }

    @Test func liveStatus() {
        let (input, result) = timeline([SyntheticSession(item: youtube, start: at(16, 0), minutes: 30)])
        #expect(LiveStatus.compute(result, input: input, now: at(16, 31)) ==
            LiveStatus(inUse: true, probableItem: youtube, probableSince: at(16, 0), lastActiveAt: at(16, 30)))
        #expect(LiveStatus.compute(result, input: input, now: at(17, 0)) ==
            LiveStatus(inUse: false, probableItem: nil, lastActiveAt: at(16, 30)))
        #expect(!LiveStatus.compute(result, input: input, now: at(12, 0)).inUse)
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
