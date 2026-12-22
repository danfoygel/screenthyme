import Foundation
import Testing
@testable import ThymeCore

struct IssueHoldTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let key = HealthIssue.stale(since: Date(timeIntervalSince1970: 1_799_980_000)).holdKey!

    private func minutes(_ m: Double) -> Date { now.addingTimeInterval(m * 60) }

    @Test func oneFetchOnlyDoesNotNotify() {
        let first = IssueHold.check(seen: [key], firstSeen: [:], now: now)
        #expect(first.confirmed.isEmpty)
        #expect(first.firstSeen == [key: now])
        #expect(first.recheckAt == minutes(2))
        // The next fetch had caught up: the phone isn't stale, and the hold is forgotten.
        let next = IssueHold.check(seen: [], firstSeen: first.firstSeen, now: minutes(0.5))
        #expect(next.confirmed.isEmpty)
        #expect(next.firstSeen.isEmpty)
        #expect(next.recheckAt == nil)
    }

    @Test func twoFetchesTwoMinutesApartNotify() {
        let first = IssueHold.check(seen: [key], firstSeen: [:], now: now)
        let soon = IssueHold.check(seen: [key], firstSeen: first.firstSeen, now: minutes(1))
        #expect(soon.confirmed.isEmpty)
        #expect(soon.firstSeen == [key: now])
        #expect(soon.recheckAt == minutes(2))
        let later = IssueHold.check(seen: [key], firstSeen: soon.firstSeen, now: minutes(2))
        #expect(later.confirmed == [key])
        #expect(later.firstSeen == [key: now])
        #expect(later.recheckAt == nil)
    }

    @Test func aClearedIssueStartsOverWhenItReturns() {
        let first = IssueHold.check(seen: [key], firstSeen: [:], now: now)
        let cleared = IssueHold.check(seen: [], firstSeen: first.firstSeen, now: minutes(1))
        let back = IssueHold.check(seen: [key], firstSeen: cleared.firstSeen, now: minutes(3))
        #expect(back.confirmed.isEmpty)
        #expect(back.recheckAt == minutes(5))
    }

    @Test func heardFromInBetweenStartsOver() {
        let newer = HealthIssue.stale(since: Date(timeIntervalSince1970: 1_799_985_000)).holdKey!
        #expect(newer != key)
        let first = IssueHold.check(seen: [key], firstSeen: [:], now: now)
        let next = IssueHold.check(seen: [newer], firstSeen: first.firstSeen, now: minutes(3))
        #expect(next.confirmed.isEmpty)
        #expect(next.firstSeen == [newer: minutes(3)])
    }

    @Test func aClockMovedBackCountsAsSeenNow() {
        let next = IssueHold.check(seen: [key], firstSeen: [key: minutes(10)], now: now)
        #expect(next.confirmed.isEmpty)
        #expect(next.firstSeen == [key: now])
    }

    @Test func onlyStaleIsHeld() {
        #expect(HealthIssue.dataAccessLost.holdKey == nil)
        #expect(HealthIssue.notAuthorized(status: "denied").holdKey == nil)
        #expect(HealthIssue.permissionDenied(.backgroundRefresh).holdKey == nil)
    }

    @Test func staleWaitsForASyncAfterTheSilenceReachedItsHours() {
        let since = now
        let hours = 3
        let after = since.addingTimeInterval(3 * 3600 + 60)
        func can(_ sync: Date?, rebuilding: Bool = false, catchingUp: Bool = false) -> Bool {
            IssueHold.copyCanConfirmStale(since: since, staleHours: hours, lastSyncAt: sync,
                                          isRebuilding: rebuilding, isCatchingUp: catchingUp)
        }
        #expect(can(after))
        #expect(!can(nil))
        #expect(!can(since.addingTimeInterval(3600)))
        #expect(!can(after, rebuilding: true))
        #expect(!can(after, catchingUp: true))
    }
}
