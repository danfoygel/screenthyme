import Foundation

/// The day timeline's horizontal axis (PLAN.md §4.8): the active hours it spans, and how they're laid out across the
/// screen at a zoom scale. Pure and deterministic.
public struct TimelineSpan: Sendable, Hashable {
    /// Zoomed all the way in, this much of the day fills the screen.
    public static let narrowest: TimeInterval = 900
    /// Label steps the axis picks from, finest first.
    static let labelSteps: [TimeInterval] = [900, 1800, 3600, 7200, 10800, 21600, 43200]
    /// The least room between two labels' centres, in points.
    public static let labelSpacing: Double = 44

    public let span: DateInterval
    /// The viewport's width in points.
    public let width: Double
    /// Room at each end of the content, so the first and last labels aren't cut off.
    public let inset: Double
    /// 1 shows the whole span; 2 shows half of it, and so on.
    public let scale: Double

    public init(span: DateInterval, width: Double, inset: Double = 0, scale: Double = 1) {
        self.span = span
        self.width = width
        self.inset = inset
        self.scale = min(max(scale, 1), Self.maxScale(for: span))
    }

    /// Whole hours from the first use to the last, at least an hour, inside the day. With no use, the whole day.
    public static func activeHours(day: DateInterval, intervals: [DateInterval],
                                   calendar: Calendar = .current) -> DateInterval {
        guard let first = intervals.map(\.start).min(), let last = intervals.map(\.end).max() else { return day }
        let start = calendar.dateInterval(of: .hour, for: first)?.start ?? first
        let end = calendar.dateInterval(of: .hour, for: last)?.end ?? last
        let clampedStart = min(max(day.start, start), day.end)
        return DateInterval(start: clampedStart,
                            end: max(clampedStart, min(day.end, max(end, start.addingTimeInterval(3600)))))
    }

    /// The scale at which `narrowest` fills the screen.
    public static func maxScale(for span: DateInterval) -> Double {
        max(1, span.duration / narrowest)
    }

    /// The bars' width: the content's, less the insets.
    public var trackWidth: Double { max(0, width - 2 * inset) * scale }
    public var contentWidth: Double { trackWidth + 2 * inset }
    /// The farthest the content scrolls.
    public var maxOffset: Double { max(0, contentWidth - width) }
    public var pointsPerHour: Double { span.duration > 0 ? trackWidth / (span.duration / 3600) : 0 }

    /// `date`'s position in the content, clamped to the span.
    public func x(_ date: Date) -> Double {
        guard span.duration > 0 else { return inset }
        let fraction = min(max(date.timeIntervalSince(span.start) / span.duration, 0), 1)
        return inset + fraction * trackWidth
    }

    /// The time at a position in the content, clamped to the span.
    public func date(atX x: Double) -> Date {
        guard trackWidth > 0 else { return span.start }
        let fraction = min(max((x - inset) / trackWidth, 0), 1)
        return span.start.addingTimeInterval(fraction * span.duration)
    }

    public func clamp(offset: Double) -> Double { min(max(offset, 0), maxOffset) }

    /// What's on screen when the content is scrolled `offset` points.
    public func visible(offset: Double) -> DateInterval {
        let left = clamp(offset: offset)
        return DateInterval(start: date(atX: left), end: date(atX: left + width))
    }

    /// The scroll offset that puts `anchor` `screenX` points from the viewport's leading edge, as far as the content
    /// allows: a pinch keeps the time under the fingers there while the scale changes.
    public func anchoredOffset(anchor: Date, screenX: Double) -> Double {
        clamp(offset: x(anchor) - screenX)
    }

    /// The finest label step that leaves `labelSpacing` points between labels.
    public static func labelStride(pointsPerHour: Double) -> TimeInterval {
        labelSteps.first { $0 / 3600 * pointsPerHour >= labelSpacing } ?? labelSteps.last!
    }

    public var labelStride: TimeInterval { Self.labelStride(pointsPerHour: pointsPerHour) }

    /// Label times inside the span: whole multiples of the stride from `dayStart`.
    public func labels(dayStart: Date) -> [Date] {
        let stride = labelStride
        let first = (span.start.timeIntervalSince(dayStart) / stride).rounded(.up) * stride
        var labels: [Date] = []
        var at = dayStart.addingTimeInterval(first)
        while at <= span.end {
            labels.append(at)
            at = at.addingTimeInterval(stride)
        }
        return labels
    }
}
