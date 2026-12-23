import Foundation
import Testing
@testable import ThymeCore

/// Apple's hourly data dropping an hour it already counted, then bringing it back (`HourlyTotals.keepingHighest`).
struct HourlyTotalsTests {
    let five = String(Int(at(17, 0).timeIntervalSince1970))
    let eight = String(Int(at(20, 0).timeIntervalSince1970))
    let app = "app:com.example.chat"
    let other = "app:com.example.notes"

    /// The seconds the Sampler would take as new use, as it takes them: the growth of each fetched hour and item over
    /// what was kept, when it's at least a second.
    func newSeconds(_ fetched: HourlyTotals.Hours, over kept: HourlyTotals.Hours?) -> Double {
        var total = 0.0
        for (hour, items) in fetched {
            for (key, seconds) in items {
                let delta = seconds - (kept?[hour]?[key] ?? 0)
                if delta >= 1 { total += delta }
            }
        }
        return total
    }

    func sum(_ hours: HourlyTotals.Hours) -> Double {
        hours.values.reduce(0) { $0 + $1.values.reduce(0, +) }
    }

    @Test func aDroppedHourIsKeptAndItsReturnIsNotNewUse() {
        // 5 PM counted, then a fetch at 8 PM without it, then one with it again and a minute more at 8 PM.
        let first: HourlyTotals.Hours = [five: [app: 646.5]]
        var kept = HourlyTotals.keepingHighest(first, over: nil)
        #expect(kept == first)

        let dropped: HourlyTotals.Hours = [eight: [app: 600]]
        #expect(newSeconds(dropped, over: kept) == 600)
        kept = HourlyTotals.keepingHighest(dropped, over: kept)
        #expect(kept[five]?[app] == 646.5)
        #expect(sum(kept) == 1246.5)

        let restored: HourlyTotals.Hours = [five: [app: 646.5], eight: [app: 660]]
        #expect(newSeconds(restored, over: kept) == 60)
        kept = HourlyTotals.keepingHighest(restored, over: kept)
        #expect(sum(kept) == 1306.5)
    }

    @Test func anHourLoweredForOneAppKeepsItsHighestAndTheOthersGrow() {
        let kept: HourlyTotals.Hours = [five: [app: 646.5, other: 30]]
        let fetched: HourlyTotals.Hours = [five: [app: 120, other: 90]]
        let next = HourlyTotals.keepingHighest(fetched, over: kept)
        #expect(next == [five: [app: 646.5, other: 90]])
        #expect(newSeconds(fetched, over: kept) == 60)
    }

    @Test func theCountNeverGoesDown() {
        let fetches: [HourlyTotals.Hours] = [
            [five: [app: 300]],
            [five: [app: 646.5]],
            [:],
            [five: [app: 200], eight: [other: 50]],
            [five: [app: 650], eight: [other: 40, app: 10]],
        ]
        var kept: HourlyTotals.Hours?
        var last = 0.0
        for fetched in fetches {
            let next = HourlyTotals.keepingHighest(fetched, over: kept)
            #expect(sum(next) >= last)
            last = sum(next)
            kept = next
        }
        #expect(kept == [five: [app: 650], eight: [other: 50, app: 10]])
    }
}
