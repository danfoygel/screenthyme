import Foundation
import Testing
@testable import ThymeCore

/// A fetch whose snapshot was lost leaves its sample beside the next fetch's, with the same start and its seconds held
/// again (`UsageSample.latestPerStart`): every reader keeps only the later one.
struct SampleRefetchTests {
    let kid = UUID()
    let app = UUID()
    let other = UUID()

    func sample(_ item: UUID, _ start: Date, _ end: Date, _ seconds: Double, reported: Date? = nil) -> UsageSample {
        UsageSample(id: UUID(), kidID: kid, itemID: item, day: testDay, start: start, end: end, seconds: seconds,
                    reportedAt: reported ?? end)
    }

    /// Made-up pairs of the shape a lost snapshot leaves: the second of each was taken against the snapshot the first
    /// was, so it holds the first's seconds again.
    var refetched: [UsageSample] {
        [
            sample(app, at(10, 5, 12), at(10, 6, 14), 62),
            sample(app, at(10, 5, 12), at(10, 7, 14), 122),
            sample(app, at(10, 7, 14), at(10, 8, 14), 60),
            sample(app, at(14, 31, 40), at(14, 45, 2), 480),
            sample(app, at(14, 31, 40), at(15, 0), 650),
            // The hour's start twice: both fetches' snapshots were from the hour before.
            sample(app, at(15, 0), at(15, 12, 30), 300, reported: at(15, 12, 30)),
            sample(app, at(15, 0), at(16, 0), 300, reported: at(16, 0, 30)),
        ]
    }

    @Test func keepsTheLatestOfEachStart() {
        let kept = UsageSample.latestPerStart(refetched)
        #expect(kept.map(\.seconds) == [122, 60, 650, 300])
        #expect(kept.map(\.end) == [at(10, 7, 14), at(10, 8, 14), at(15, 0), at(16, 0)])
        #expect(kept.reduce(0) { $0 + $1.seconds } == 1132)
    }

    @Test func orderDoesNotMatter() {
        let kept = UsageSample.latestPerStart(refetched.reversed())
        #expect(Set(kept.map(\.seconds)) == [122, 60, 650, 300])
        #expect(kept.count == 4)
    }

    @Test func otherItemsAndKidsWithTheSameStartStay() {
        // One fetch gives every app it saw the same start.
        let samples = [
            sample(app, at(9, 0), at(9, 5), 120),
            sample(other, at(9, 0), at(9, 5), 60),
            UsageSample(id: UUID(), kidID: UUID(), itemID: app, day: testDay, start: at(9, 0), end: at(9, 5), seconds: 30),
        ]
        #expect(UsageSample.latestPerStart(samples) == samples)
    }

    @Test func aLaterSampleWithFewerSecondsIsNotARefetch() {
        // The hour's first sample, then (from builds before late growth went at the hour's end) an ended hour's late
        // growth, both from the hour's start: each its own use.
        let first = sample(app, at(17, 0), at(17, 20), 300)
        let late = sample(app, at(17, 0), at(18, 0), 20, reported: at(18, 1))
        #expect(UsageSample.latestPerStart([first, late]) == [first, late])
        #expect(UsageSample.latestPerStart([late, first]) == [late, first])
        // Its refetch holds both, and replaces them.
        let refetch = sample(app, at(17, 0), at(18, 0), 320, reported: at(18, 2))
        #expect(UsageSample.latestPerStart([first, late, refetch]) == [refetch])
    }

    @Test func aRefetchRoundedALittleLowerIsStillOne() {
        let first = sample(app, at(9, 10), at(9, 11), 61)
        let again = sample(app, at(9, 10), at(9, 12), 60.5)
        #expect(UsageSample.latestPerStart([first, again]) == [again])
    }

    @Test func samplesWithoutReportedAtGoByTheirEnd() {
        let early = UsageSample(id: UUID(), kidID: kid, itemID: app, day: testDay, start: at(8, 0), end: at(8, 2), seconds: 90)
        let late = UsageSample(id: UUID(), kidID: kid, itemID: app, day: testDay, start: at(8, 0), end: at(8, 4), seconds: 200)
        #expect(UsageSample.latestPerStart([late, early]) == [late])
    }

    @Test func theDayCountsAppleOnce() {
        let input = DayInput(dayStart: dayStart, total: [], samples: refetched)
        #expect(Reconstructor.build(input).items[app]?.seconds == 1132)
    }

    @Test func refetchesAreDroppedBeforeAliases() {
        // The call screen and Phone, sampled by one fetch: the same start, but each its own use.
        let callScreen = sample(other, at(10, 0), at(10, 3), 60)
        let phone = sample(app, at(10, 0), at(10, 3), 100)
        var input = DayInput(dayStart: dayStart, total: [], samples: [callScreen, phone])
        input.aliases = [other: app]
        #expect(Reconstructor.build(input).items[app]?.seconds == 160)
    }

    @Test func theKidsStoreReadsWithoutRefetchesButUploadsAll() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "refetch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SampleStore(directory: directory)
        try store.append(refetched)
        #expect(store.samples(on: testDay).map(\.seconds) == [122, 60, 650, 300])
        #expect(store.pending().samples.count == refetched.count)
    }
}
