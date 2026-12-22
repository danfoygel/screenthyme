import Foundation
import Testing
@testable import ThymeCore

struct MirrorRebuildTests {
    let partial = RawRecordLog.Coverage.partial(reason: "its full fetch hasn't ended")

    @Test func rebuildsFromTheKeptRecordsWhenTheyHoldTheZone() {
        #expect(MirrorRebuild.choose(coverage: .covers, hasToken: true, byName: true) == .local)
        #expect(MirrorRebuild.choose(coverage: .coversAt(token: Data("t".utf8)), hasToken: false,
                                     byName: false) == .local)
    }

    @Test func fetchesTheRestByNameKeepingTheChangeToken() {
        #expect(MirrorRebuild.choose(coverage: partial, hasToken: true, byName: true) == .byName)
    }

    @Test func fetchesFromScratchOnlyWithoutATokenOrWhenTheDayFilesCantBeKept() {
        #expect(MirrorRebuild.choose(coverage: partial, hasToken: false, byName: true)
            == .fromScratch(reason: "the kept records aren't whole (its full fetch hasn't ended) and no change token is saved"))
        guard case .fromScratch = MirrorRebuild.choose(coverage: partial, hasToken: true, byName: false) else {
            Issue.record("expected a fetch from scratch")
            return
        }
    }

    @Test func allowsFetchingByNameOnlyFromAReadSnapshotAtTheFloorWithTheDayFilesForm() {
        func allows(_ version: Int?, days: Int? = 1, pending: Bool? = nil, since: Int = 33, form: Int = 1) -> Bool {
            MirrorRebuild.allowsByName(savedVersion: version, savedDayFilesVersion: days, pending: pending,
                                       byNameSince: since, dayFilesVersion: form)
        }
        #expect(allows(33))
        #expect(allows(34, days: nil))
        #expect(!allows(nil))
        #expect(!allows(32))
        #expect(!allows(35, since: 36))
        #expect(!allows(33, days: 1, form: 2))
        // A rebuild left pending: fetch by name only if it could, and the day files' form still matches.
        #expect(allows(34, pending: true))
        #expect(!allows(34, pending: false))
        #expect(!allows(34, days: 1, pending: true, form: 2))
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
