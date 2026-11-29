import Foundation
import Testing
@testable import ThymeCore

struct TimelineSpanTests {
    let day = DateInterval(start: at(0, 0), end: at(24, 0))

    func used(_ start: Date, _ end: Date) -> DateInterval { DateInterval(start: start, end: end) }

    @Test func activeHoursRoundOutToWholeHours() {
        let span = TimelineSpan.activeHours(day: day, intervals: [used(at(9, 12), at(9, 40)), used(at(14, 5), at(14, 20))],
                                            calendar: utc)
        #expect(span == used(at(9, 0), at(15, 0)))
    }

    @Test func activeHoursStayInsideTheDay() {
        let span = TimelineSpan.activeHours(day: day, intervals: [used(at(-1, 30), at(0, 20)), used(at(23, 30), at(24, 10))],
                                            calendar: utc)
        #expect(span == day)
    }

    @Test func activeHoursSpanAtLeastAnHour() {
        let span = TimelineSpan.activeHours(day: day, intervals: [used(at(10, 0), at(10, 0))], calendar: utc)
        #expect(span == used(at(10, 0), at(11, 0)))
    }

    @Test func anEmptyDayIsTheWholeDay() {
        #expect(TimelineSpan.activeHours(day: day, intervals: [], calendar: utc) == day)
    }

    @Test func unzoomedShowsTheWholeSpan() {
        let span = used(at(9, 0), at(15, 0))
        let axis = TimelineSpan(span: span, width: 300, inset: 10)
        #expect(axis.contentWidth == 300 && axis.maxOffset == 0)
        #expect(axis.visible(offset: 0) == span)
        #expect(axis.visible(offset: 50) == span)
        #expect(axis.x(at(9, 0)) == 10 && axis.x(at(15, 0)) == 290 && axis.x(at(12, 0)) == 150)
    }

    @Test func zoomingInShowsLessOfTheSpan() {
        let axis = TimelineSpan(span: used(at(9, 0), at(15, 0)), width: 300, scale: 2)
        #expect(axis.contentWidth == 600 && axis.maxOffset == 300)
        #expect(axis.visible(offset: 0) == used(at(9, 0), at(12, 0)))
        #expect(axis.visible(offset: 300) == used(at(12, 0), at(15, 0)))
    }

    @Test func offsetsAreClampedAtBothEnds() {
        let axis = TimelineSpan(span: used(at(9, 0), at(15, 0)), width: 300, scale: 3)
        #expect(axis.clamp(offset: -40) == 0)
        #expect(axis.clamp(offset: 10_000) == 600)
        #expect(axis.visible(offset: 10_000) == used(at(13, 0), at(15, 0)))
        // Anchoring a time near an edge can't scroll past it.
        #expect(axis.anchoredOffset(anchor: at(9, 10), screenX: 200) == 0)
        #expect(axis.anchoredOffset(anchor: at(14, 50), screenX: 20) == 600)
    }

    @Test func anchoredZoomKeepsThePinchedTimeUnderTheFingers() {
        let span = used(at(9, 0), at(15, 0))
        let before = TimelineSpan(span: span, width: 300, inset: 10, scale: 1.5)
        let screenX = 120.0
        let offset = 40.0
        let anchor = before.date(atX: offset + screenX)
        let after = TimelineSpan(span: span, width: 300, inset: 10, scale: 4)
        let newOffset = after.anchoredOffset(anchor: anchor, screenX: screenX)
        #expect(abs(after.date(atX: newOffset + screenX).timeIntervalSince(anchor)) < 0.001)
    }

    @Test func zoomStopsAtAQuarterHourAcrossTheScreen() {
        let span = used(at(9, 0), at(15, 0))
        #expect(TimelineSpan.maxScale(for: span) == 24)
        let axis = TimelineSpan(span: span, width: 300, scale: 100)
        #expect(axis.scale == 24)
        #expect(axis.visible(offset: 0).duration == 900)
        #expect(TimelineSpan(span: span, width: 300, scale: 0.2).scale == 1)
        #expect(TimelineSpan.maxScale(for: used(at(9, 0), at(9, 10))) == 1)
    }

    @Test func labelsNeverCrowd() {
        for pointsPerHour in stride(from: 5.0, through: 2000, by: 7) {
            let step = TimelineSpan.labelStride(pointsPerHour: pointsPerHour)
            if step < 43200 { #expect(step / 3600 * pointsPerHour >= 40) }
        }
        #expect(TimelineSpan.labelStride(pointsPerHour: 50) == 3600)
        #expect(TimelineSpan.labelStride(pointsPerHour: 30) == 7200)
        #expect(TimelineSpan.labelStride(pointsPerHour: 400) == 900)
    }

    @Test func labelsFallOnRoundTimesInsideTheSpan() {
        // 300 points over 10 hours: 30 per hour, so every 2 hours, counted from midnight.
        let axis = TimelineSpan(span: used(at(9, 0), at(19, 0)), width: 300)
        #expect(axis.labels(dayStart: at(0, 0)) == [at(10, 0), at(12, 0), at(14, 0), at(16, 0), at(18, 0)])
        let zoomed = TimelineSpan(span: used(at(9, 0), at(10, 0)), width: 300, scale: 2)
        #expect(zoomed.labels(dayStart: at(0, 0)) == [at(9, 0), at(9, 15), at(9, 30), at(9, 45), at(10, 0)])
    }
}
