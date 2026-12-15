import Foundation
import Testing
@testable import ThymeCore

struct SyncTimingTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    func page(_ records: Int, cloudKit: Int, keeping: Int, ingest: Int) -> SyncTiming.Page {
        SyncTiming.Page(records: records, fires: records - 10, samples: 6, bytes: records * 400,
                        cloudKit: .milliseconds(cloudKit), decode: .milliseconds(20), keeping: .milliseconds(keeping),
                        ingest: .milliseconds(ingest))
    }

    @Test func startLineSaysWhyAndHowLongSinceTheLastSync() {
        let timing = SyncTiming(reason: .launch, startedAt: start, lastSyncAt: start.addingTimeInterval(-(23 * 3600 + 12 * 60)),
                                inForeground: true)
        #expect(timing.startLine() == "fetch (launch, foreground): last sync 23 h 12 m ago")
        let never = SyncTiming(reason: .push, startedAt: start, lastSyncAt: nil, inForeground: false)
        #expect(never.startLine() == "fetch (push, background): never synced")
    }

    @Test func pageLineSplitsRecordsAndTime() {
        var timing = SyncTiming(reason: .launch, startedAt: start, lastSyncAt: nil, inForeground: true)
        timing.add(page(400, cloudKit: 1240, keeping: 380, ingest: 310), elapsed: .milliseconds(1700))
        #expect(timing.pageLine(0)
            == "  page 1: 400 records (390 fires, 6 samples, 4 other), 160 KB, CloudKit 1.24 s, decode 0.02 s, keeping 0.38 s (ingest 0.31 s)")
    }

    @Test func endLineAddsUpThePages() {
        var timing = SyncTiming(reason: .launch, startedAt: start, lastSyncAt: nil, inForeground: true)
        timing.add(page(400, cloudKit: 1000, keeping: 500, ingest: 400), elapsed: .milliseconds(1600))
        timing.add(page(2600, cloudKit: 2000, keeping: 1500, ingest: 1000), elapsed: .milliseconds(5200))
        var lag = MainThreadLag()
        lag.note(.milliseconds(40))
        lag.note(.milliseconds(300))
        lag.note(.milliseconds(1200))
        let line = timing.endLine(outcome: "done", total: .milliseconds(5500), before: .milliseconds(100), atEnd: .zero,
                                  after: .milliseconds(200), mainThread: lag)
        #expect(line == "fetch done in 5.50 s: 2 pages, 3000 records, 1.2 MB; CloudKit 3.00 s; decode 0.04 s; "
            + "keeping 2.00 s (ingest 1.40 s); before 0.10 s, after 0.20 s; first page kept at 1.60 s; main thread stalled 2 times for 1.50 s, longest 1.20 s")
    }

    @Test func endLineNamesAnIngestAtTheEnd() {
        var timing = SyncTiming(reason: .background, startedAt: start, lastSyncAt: nil, inForeground: false)
        timing.add(page(1, cloudKit: 100, keeping: 0, ingest: 0), elapsed: .milliseconds(100))
        let line = timing.endLine(outcome: "done", total: .milliseconds(300), before: .zero, atEnd: .milliseconds(150),
                                  after: .zero, mainThread: MainThreadLag())
        #expect(line.contains("1 page, 1 records, 0 KB"))
        #expect(line.contains("ingest at end 0.15 s"))
        #expect(line.hasSuffix("main thread never stalled"))
    }

    @Test func spansReadAsTheLargestTwoUnits() {
        #expect(SyncTiming.span(42) == "42 s")
        #expect(SyncTiming.span(185) == "3 m 5 s")
        #expect(SyncTiming.span(2 * 86_400 + 4 * 3600 + 59) == "2 d 4 h")
        #expect(SyncTiming.span(-5) == "0 s")
    }

    @Test func shortWaitsAreNotStalls() {
        var lag = MainThreadLag()
        lag.note(.milliseconds(99))
        #expect(lag.stalls == 0)
        #expect(lag.longest == .milliseconds(99))
        #expect(lag.summary == "main thread never stalled")
    }
}
