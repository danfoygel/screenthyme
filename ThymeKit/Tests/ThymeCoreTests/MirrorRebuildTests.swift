import Foundation
import Testing
@testable import ThymeCore

struct MirrorRebuildTests {
    let partial = RawRecordLog.Coverage.partial(reason: "its full fetch hasn't ended")

    @Test func rebuildsFromTheKeptRecordsWhenTheyHoldTheZone() {
        #expect(MirrorRebuild.choose(coverage: .covers, hasToken: true, keepsDayFiles: true) == .local)
        #expect(MirrorRebuild.choose(coverage: .coversAt(token: Data("t".utf8)), hasToken: false,
                                     keepsDayFiles: false) == .local)
    }

    @Test func fetchesTheRestByNameKeepingTheChangeToken() {
        #expect(MirrorRebuild.choose(coverage: partial, hasToken: true, keepsDayFiles: true) == .byName)
    }

    @Test func fetchesFromScratchOnlyWithoutATokenOrWhenTheDayFilesCantBeKept() {
        #expect(MirrorRebuild.choose(coverage: partial, hasToken: false, keepsDayFiles: true)
            == .fromScratch(reason: "the kept records aren't whole (its full fetch hasn't ended) and no change token is saved"))
        guard case .fromScratch = MirrorRebuild.choose(coverage: partial, hasToken: true, keepsDayFiles: false) else {
            Issue.record("expected a fetch from scratch")
            return
        }
    }

    @Test func asksForEveryNameOnceInBoundedSortedRequests() {
        let snapshot = (0..<350).map { String(format: "Kid.%04d", $0) }
        let kept = Set((300..<450).map { String(format: "Kid.%04d", $0) } + ["AppIcon.z"])
        let requests = MirrorRebuild.requests(snapshotNames: snapshot, keptNames: kept)
        #expect(requests.map(\.count) == [200, 200, 51])
        let all = requests.flatMap { $0 }
        #expect(all == all.sorted())
        #expect(Set(all) == kept.union(snapshot))
        #expect(all.count == 451)
        #expect(MirrorRebuild.requests(snapshotNames: [], keptNames: []).isEmpty)
    }
}
