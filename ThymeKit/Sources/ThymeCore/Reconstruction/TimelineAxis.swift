import Foundation

/// The day timeline's hour axis, left to right: which hours get a dotted line and which get a label, so the labels
/// never run together however many hours the span has and however narrow the card is. Pure and deterministic.
public enum TimelineAxis {
    public struct Tick: Sendable, Hashable {
        /// Hours from the span's start.
        public var offset: Int
        /// Whether this hour's label is drawn: an end label is moved inside the card, and one left too close to its
        /// neighbour is dropped (its line stays).
        public var labeled: Bool
    }

    /// The steps the axis picks from, finest first. Each divides the day, so ticks fall on the same clock hours.
    static let steps = [1, 2, 3, 4, 6, 12]

    /// The finest step whose labels are at least `labelWidth + minGap` apart in `width` points; 12 when none is.
    public static func step(hours: Int, width: Double, labelWidth: Double, minGap: Double) -> Int {
        guard hours > 0 else { return 1 }
        let perHour = width / Double(hours)
        return steps.first { Double($0) * perHour >= labelWidth + minGap } ?? steps.last!
    }

    /// The span runs `hours` hours from clock hour `startHour` (0–23) across `width` points. Ticks fall on clock
    /// hours divisible by the step (6 AM, 9 AM, 12 PM… rather than 5 AM, 8 AM…).
    public static func ticks(startHour: Int, hours: Int, width: Double, labelWidth: Double,
                             minGap: Double) -> [Tick] {
        guard hours > 0, width > 0 else { return [] }
        let step = step(hours: hours, width: width, labelWidth: labelWidth, minGap: minGap)
        let first = (step - startHour % step) % step
        var ticks: [Tick] = []
        var lastLabel: Double?
        for offset in stride(from: first, through: hours, by: step) {
            let center = labelX(offset: offset, hours: hours, width: width, labelWidth: labelWidth)
            let fits = lastLabel.map { center - $0 >= labelWidth + minGap } ?? true
            if fits { lastLabel = center }
            ticks.append(Tick(offset: offset, labeled: fits))
        }
        return ticks
    }

    /// Where an hour's line is drawn.
    public static func x(offset: Int, hours: Int, width: Double) -> Double {
        hours > 0 ? Double(offset) / Double(hours) * width : 0
    }

    /// Where an hour's label is centred: on its line, but kept inside the card.
    public static func labelX(offset: Int, hours: Int, width: Double, labelWidth: Double) -> Double {
        let half = min(labelWidth / 2, width / 2)
        return min(max(x(offset: offset, hours: hours, width: width), half), width - half)
    }
}
