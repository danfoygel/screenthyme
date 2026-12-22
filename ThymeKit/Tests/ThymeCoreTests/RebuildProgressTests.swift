import Foundation
import Testing
@testable import ThymeCore

struct RebuildProgressTests {
    let start = Date(timeIntervalSince1970: 1_000_000)
    let day: TimeInterval = 86_400

    /// Pages of 200 records, each a day of changes after the one before, starting at `start`.
    func progress(days: Int, seconds: Double = 2) -> RebuildProgress {
        var progress = RebuildProgress()
        for page in 0..<days {
            progress.add(records: 200, from: start + Double(page) * day, through: start + Double(page + 1) * day,
                         seconds: seconds)
        }
        return progress
    }

    @Test func fractionIsHowFarTheChangeDatesHaveComeTowardNow() {
        let progress = progress(days: 25)
        #expect(progress.pages == 25)
        #expect(progress.records == 5000)
        #expect(progress.fraction(now: start + 100 * day) == 0.25)
        #expect(progress.fraction(now: start + 25 * day) == 1)
        #expect(RebuildProgress().fraction(now: start) == nil)
    }

    @Test func timeLeftIsTheChangeTimeToComeAtTheRecentPace() {
        // A day of changes every 2 s: 75 days to go is 150 s.
        #expect(progress(days: 25).remaining(now: start + 100 * day) == 150)
        // Too few pages for a pace.
        #expect(progress(days: 2).remaining(now: start + 100 * day) == nil)
        #expect(progress(days: 25).remaining(now: start + 10 * day) == 0)
    }

    @Test func aPageWaitingWhileSuspendedDoesNotSkewThePace() {
        var progress = progress(days: 10)
        progress.add(records: 200, from: start + 10 * day, through: start + 11 * day, seconds: 1500)
        #expect(progress.remaining(now: start + 21 * day) == 20)
    }

    @Test func thePaceFollowsTheLastPages() {
        // Older pages went faster; only the last 20 count.
        var progress = progress(days: 30, seconds: 1)
        for page in 30..<50 {
            progress.add(records: 200, from: start + Double(page) * day, through: start + Double(page + 1) * day,
                         seconds: 4)
        }
        #expect(progress.recent.count == 20)
        #expect(progress.remaining(now: start + 60 * day) == 40)
    }

    @Test func describesTheTimeLeft() {
        #expect(RebuildProgress.describe(remaining: 20) == "Under a minute")
        #expect(RebuildProgress.describe(remaining: 25 * 60) == "About 25 min")
        #expect(RebuildProgress.describe(remaining: 70 * 60) == "About 1 h 10 min")
        #expect(RebuildProgress.describe(remaining: 120 * 60) == "About 2 h")
    }
}
