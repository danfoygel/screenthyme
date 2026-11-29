import Foundation
import Testing
@testable import ThymeCore

struct TimelineAxisTests {
    func ticks(_ startHour: Int, _ hours: Int, width: Double = 350) -> [TimelineAxis.Tick] {
        TimelineAxis.ticks(startHour: startHour, hours: hours, width: width, labelWidth: 36, minGap: 8)
    }

    @Test func twelveHoursInAPhoneWidthSkipHours() {
        let step = TimelineAxis.step(hours: 12, width: 350, labelWidth: 36, minGap: 8)
        #expect(step == 2)
        // 5 AM to 5 PM: lines on even clock hours.
        #expect(ticks(5, 12).map(\.offset) == [1, 3, 5, 7, 9, 11])
    }

    @Test func wholeDayStepsByFourOrSix() {
        #expect(TimelineAxis.step(hours: 24, width: 350, labelWidth: 36, minGap: 8) == 4)
        #expect(ticks(0, 24).map(\.offset) == [0, 4, 8, 12, 16, 20, 24])
        #expect(TimelineAxis.step(hours: 24, width: 250, labelWidth: 36, minGap: 8) == 6)
    }

    @Test func shortSpansLabelEveryHour() {
        #expect(ticks(9, 2).map(\.offset) == [0, 1, 2])
        #expect(ticks(9, 2).allSatisfy { $0.labeled })
    }

    @Test func narrowWidthFallsBackToTwelve() {
        #expect(TimelineAxis.step(hours: 24, width: 60, labelWidth: 36, minGap: 8) == 12)
    }

    @Test func ticksLandOnClockHoursDivisibleByTheStep() {
        for start in 0..<24 {
            for hours in 1...(24 - start) {
                let step = TimelineAxis.step(hours: hours, width: 350, labelWidth: 36, minGap: 8)
                #expect(ticks(start, hours).allSatisfy { (start + $0.offset) % step == 0 })
            }
        }
    }

    @Test func labelsStayInsideAndNeverTouch() {
        for start in 0..<24 {
            for hours in 1...(24 - start) {
                for width in [120.0, 250, 350, 400] {
                    let centers = ticks(start, hours, width: width).filter { $0.labeled }.map {
                        TimelineAxis.labelX(offset: $0.offset, hours: hours, width: width, labelWidth: 36)
                    }
                    #expect(centers.allSatisfy { $0 >= 18 && $0 <= width - 18 })
                    #expect(zip(centers, centers.dropFirst()).allSatisfy { $1 - $0 >= 44 })
                }
            }
        }
    }

    @Test func aLabelCrowdedByAMovedEndLabelIsDroppedButKeepsItsLine() {
        // 3 hours in 120 points, step 2: both labels fit once the last is moved inside.
        let roomy = ticks(1, 3, width: 120)
        #expect(roomy.map(\.offset) == [1, 3])
        #expect(roomy.map(\.labeled) == [true, true])
        // 2 hours in 100 points, step 1: the first label moves right to 18, too close to the middle one at 50.
        let crowded = ticks(0, 2, width: 100)
        #expect(crowded.map(\.offset) == [0, 1, 2])
        #expect(crowded.map(\.labeled) == [true, false, true])
    }
}
