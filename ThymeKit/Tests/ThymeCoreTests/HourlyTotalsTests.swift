import Foundation
import Testing
@testable import ThymeCore

/// Apple's hourly data dropping an hour it already counted, then bringing it back (`HourlyTotals.keepingHighest`).
struct HourlyTotalsTests {
    let ten = String(Int(at(10, 0).timeIntervalSince1970))
    let two = String(Int(at(14, 0).timeIntervalSince1970))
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
        // 10 AM counted, then a fetch at 2 PM without it, then one with it again and a minute more at 2 PM.
        let first: HourlyTotals.Hours = [ten: [app: 600]]
        var kept = HourlyTotals.keepingHighest(first, over: nil)
        #expect(kept == first)

        let dropped: HourlyTotals.Hours = [two: [app: 300]]
        #expect(newSeconds(dropped, over: kept) == 300)
        kept = HourlyTotals.keepingHighest(dropped, over: kept)
        #expect(kept[ten]?[app] == 600)
        #expect(sum(kept) == 900)

        let restored: HourlyTotals.Hours = [ten: [app: 600], two: [app: 360]]
        #expect(newSeconds(restored, over: kept) == 60)
        kept = HourlyTotals.keepingHighest(restored, over: kept)
        #expect(sum(kept) == 960)
    }

    @Test func anHourLoweredForOneAppKeepsItsHighestAndTheOthersGrow() {
        let kept: HourlyTotals.Hours = [ten: [app: 600, other: 30]]
        let fetched: HourlyTotals.Hours = [ten: [app: 120, other: 90]]
        let next = HourlyTotals.keepingHighest(fetched, over: kept)
        #expect(next == [ten: [app: 600, other: 90]])
        #expect(newSeconds(fetched, over: kept) == 60)
    }

    @Test func theCountNeverGoesDown() {
        let fetches: [HourlyTotals.Hours] = [
            [ten: [app: 300]],
            [ten: [app: 600]],
            [:],
            [ten: [app: 200], two: [other: 50]],
            [ten: [app: 660], two: [other: 40, app: 10]],
        ]
        var kept: HourlyTotals.Hours?
        var last = 0.0
        for fetched in fetches {
            let next = HourlyTotals.keepingHighest(fetched, over: kept)
            #expect(sum(next) >= last)
            last = sum(next)
            kept = next
        }
        #expect(kept == [ten: [app: 660], two: [other: 50, app: 10]])
    }
}
