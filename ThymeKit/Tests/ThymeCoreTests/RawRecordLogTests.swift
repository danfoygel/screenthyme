import Foundation
import Testing
@testable import ThymeCore

struct RawRecordLogTests {
    let log = RawRecordLog(directory: FileManager.default.temporaryDirectory.appending(path: "raw-\(UUID().uuidString)"))

    func record(_ name: String, _ payload: String) -> RawRecord {
        RawRecord(name: name, type: "Kid", payload: Data(payload.utf8))
    }

    @Test func holdsTheLastVersionOfEachRecordWithoutDeletedOnes() {
        log.append([record("Kid.a", "1"), record("Kid.b", "1")])
        log.append([record("Kid.a", "2"), .deletion("Kid.b"), record("Kid.c", "1")])
        #expect(log.records() == [record("Kid.a", "2"), record("Kid.c", "1")])
    }

    @Test func namesWhatItHoldsOutsideTheGivenTypes() {
        log.append([record("Kid.a", "1"), RawRecord(name: "UsageFire.f", type: "UsageFire", payload: Data("1".utf8)),
                    record("Kid.b", "1"), RawRecord(name: "Future.x", type: "Future", payload: Data("1".utf8))])
        log.append([.deletion("Kid.b"), record("Kid.a", "2")])
        #expect(log.names(excluding: ["UsageFire"]) == ["Kid.a", "Future.x"])
    }

    @Test func coversTheZoneOnlyFromAFullFetchAndAtTheTokenItKept() {
        let token = Data("t1".utf8)
        log.append([record("Kid.a", "1")])
        log.fetched(token: token)
        // Records fetched before a full fetch may not be all of them, nor one resumed that began without the log.
        log.markComplete()
        #expect(!log.covers(token: token))
        log.startFullFetch()
        log.append([record("Kid.a", "1")])
        log.fetched(token: token)
        log.markComplete()
        #expect(log.covers(token: token))
        // A build without the log fetched since: the token moved without it.
        #expect(!log.covers(token: Data("t2".utf8)))
        #expect(!log.covers(token: nil))
        log.startFullFetch()
        #expect(!log.covers(token: token))
        #expect(log.records().isEmpty)
    }

    @Test func coversTheZoneAtItsOwnTokenWhenTheSavedOneDiffers() {
        let kept = Data("t1".utf8)
        log.startFullFetch()
        log.append([record("Kid.a", "1")])
        log.fetched(token: kept)
        log.markComplete()
        #expect(log.coverage(savedToken: kept) == .covers)
        // iOS ended the app between the log's save and the change token's, or a build without the log fetched on.
        #expect(log.coverage(savedToken: Data("t2".utf8)) == .coversAt(token: kept))
        #expect(log.coverage(savedToken: nil) == .coversAt(token: kept))
        #expect(!log.covers(token: Data("t2".utf8)))
    }

    @Test func saysWhyItDoesntCoverTheZone() {
        #expect(log.coverage(savedToken: nil) == .partial(reason: "it was never filled by a full fetch"))
        log.startFullFetch()
        log.append([record("Kid.a", "1")])
        log.fetched(token: Data("t1".utf8))
        #expect(log.coverage(savedToken: Data("t1".utf8)) == .partial(reason: "its full fetch hasn't ended"))
        log.startFullFetch()
        log.append([record("Kid.a", "1")])
        log.markComplete()
        #expect(log.coverage(savedToken: nil) == .partial(reason: "it noted no change token"))
    }

    @Test func aWriteLostDuringAFullFetchLeavesItPartialAfterTheFetchEnds() throws {
        #expect(!log.isFilling)
        log.startFullFetch()
        log.append([record("Kid.a", "1")])
        #expect(log.isFilling)
        // Something in the way of the records file: the next page can't be kept.
        let file = log.directory.appending(path: "records.jsonl")
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        let failures = log.append([record("Kid.b", "1")])
        #expect(failures.count == 1)
        #expect(failures.first?.hasPrefix("keeping 1 records failed") == true)
        try FileManager.default.removeItem(at: file)
        log.append([record("Kid.c", "1")])
        log.fetched(token: Data("t1".utf8))
        #expect(!log.isFilling)
        log.markComplete()
        #expect(!log.state.complete)
        #expect(log.coverage(savedToken: Data("t1".utf8)) == .partial(reason: failures[0]))
        // The next full fetch starts clean.
        log.startFullFetch()
        log.append([record("Kid.a", "1")])
        log.fetched(token: Data("t1".utf8))
        log.markComplete()
        #expect(log.coverage(savedToken: Data("t1".utf8)) == .covers)
    }

    @Test func compactsOnceOverwrittenLinesPileUp() {
        for version in 0..<5100 {
            log.append([record("Kid.a", "\(version)")])
        }
        #expect(log.state.lines < 5100)
        #expect(log.records() == [record("Kid.a", "5099")])
        log.startFullFetch()
        log.append([record("Kid.a", "1")])
        log.markComplete()
        log.compact()
        #expect(log.state.lines == 1)
        #expect(log.state.complete)
    }
}
