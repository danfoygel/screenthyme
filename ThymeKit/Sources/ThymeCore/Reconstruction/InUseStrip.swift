import Foundation

/// A stretch of the Timeline's Phone in use row, and the share of it the phone was in use.
public struct InUseStretch: Sendable, Hashable {
    public var start: Date
    public var end: Date
    /// Between 0 and 1, in tenths.
    public var intensity: Double
}

/// The Timeline's Phone in use row: the sum of the app bars drawn below it, so it's filled wherever one of them is and
/// empty wherever none is.
public enum InUseStrip {
    /// The blocks' sum, in order: at each moment, their intensities added up, and never more than full. Stretches that
    /// touch and are equally strong are one. Apple counts a website's use in its browser's too, so `websites` add up
    /// apart from the apps, and the larger sum counts.
    public static func stretches(_ blocks: [UsageBlock], websites: Set<UUID> = []) -> [InUseStretch] {
        // Every start and end, with what it adds to how many blocks are drawn, to the apps' sum and to the websites'.
        var edges: [(at: Date, count: Int, app: Double, site: Double)] = []
        for block in blocks where block.end > block.start {
            let site = websites.contains(block.itemID)
            let app = site ? 0 : block.intensity, web = site ? block.intensity : 0
            edges.append((block.start, 1, app, web))
            edges.append((block.end, -1, -app, -web))
        }
        edges.sort { $0.at < $1.at }
        var stretches: [InUseStretch] = []
        var count = 0, app = 0.0, site = 0.0
        for (index, edge) in edges.enumerated() {
            count += edge.count
            app += edge.app
            site += edge.site
            guard count > 0, index + 1 < edges.count, edges[index + 1].at > edge.at else { continue }
            let intensity = (min(1, max(0, app, site)) * 10).rounded() / 10
            if let last = stretches.last, last.end == edge.at, last.intensity == intensity {
                stretches[stretches.count - 1].end = edges[index + 1].at
            } else {
                stretches.append(InUseStretch(start: edge.at, end: edges[index + 1].at, intensity: intensity))
            }
        }
        return stretches
    }
}
