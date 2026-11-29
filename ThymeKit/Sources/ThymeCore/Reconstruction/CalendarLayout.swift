import Foundation

/// A block on the calendar-style timeline, drawn whole in swim lane `column` of `columns`: as many lanes as its group
/// of overlapping blocks needs.
public struct CalendarPiece: Sendable, Hashable, Identifiable {
    public var block: UsageBlock
    public var column: Int
    public var columns: Int

    public var id: String { block.id }
}

/// Lays out the day's blocks like events in a calendar, each a rectangle: a block alone is full width; blocks that
/// overlap (in use in the same fetch interval, at least) go in swim lanes side by side, all of one group of
/// overlapping blocks the same width. Apps keep the order they started in, and an app keeps its lane in a group while
/// it's free. Pure and deterministic.
public enum CalendarLayout {
    /// An app's blocks closer together than this are joined: a pause shorter than one step of the wake alarm.
    public static let joinGap: TimeInterval = 120
    /// Blocks with less use than this (after joining) are brief switches between apps, hidden by default.
    public static let shortUse: TimeInterval = 120

    /// The blocks the calendar shows: each app's blocks joined across short pauses, then those under `minimum`
    /// left out. Two blocks join when they're under `joinGap` apart, both placed or both guessed, and no other app's
    /// block that's shown lies in the pause between them (a short one that's left out doesn't count). A website's
    /// use that a browser's or web app's block named after it (`site`) already covers is left out: it's the same
    /// use, already drawn under the site's name (`withoutNamedSites`).
    public static func visible(_ blocks: [UsageBlock], minimum: TimeInterval = 0) -> [UsageBlock] {
        let blocks = withoutNamedSites(blocks)
        // What's shown depends on the joining, and the joining on what's shown: judge the pauses by the blocks that
        // would be shown if every app were joined freely.
        let shownFreely = join(blocks) { _, _ in true }.filter { $0.seconds >= minimum }
        let joined = join(blocks) { before, after in
            !shownFreely.contains { $0.itemID != before.itemID && $0.start < after.start && $0.end > before.end }
        }
        return joined.filter { $0.seconds >= minimum }
    }

    /// A website's block at least this share of which lies inside blocks named after it is left out whole.
    static let namedCover = 0.8

    /// The blocks without each website's use that blocks named after it already show (Apple counts that time
    /// twice): a site's block mostly inside them (`namedCover`) is left out, and one sticking out of them is cut to
    /// the parts outside, its seconds shared out by length. Blocks that only touch don't overlap.
    static func withoutNamedSites(_ blocks: [UsageBlock]) -> [UsageBlock] {
        let named = blocks.filter { $0.site != nil }
        return blocks.flatMap { block -> [UsageBlock] in
            let covers = named
                .filter { $0.site == block.itemID && $0.start < block.end && block.start < $0.end }
                .map { (max($0.start, block.start), min($0.end, block.end)) }
                .sorted { $0.0 < $1.0 }
            guard !covers.isEmpty else { return [block] }
            // The parts of the block outside every named block.
            var parts: [(Date, Date)] = []
            var from = block.start
            for (start, end) in covers {
                if start > from { parts.append((from, start)) }
                from = max(from, end)
            }
            if from < block.end { parts.append((from, block.end)) }
            let span = block.end.timeIntervalSince(block.start)
            let outside = parts.reduce(0) { $0 + $1.1.timeIntervalSince($1.0) }
            guard span > 0, outside > span * (1 - namedCover) else { return [] }
            return parts.map { start, end in
                var part = block
                part.start = start
                part.end = end
                part.seconds = block.seconds * end.timeIntervalSince(start) / span
                return part
            }
        }
    }

    static func join(_ blocks: [UsageBlock], allowed: (UsageBlock, UsageBlock) -> Bool) -> [UsageBlock] {
        var result: [UsageBlock] = []
        for (_, itemBlocks) in Dictionary(grouping: blocks, by: \.itemID) {
            var current: UsageBlock?
            for block in itemBlocks.sorted(by: { $0.start < $1.start }) {
                if var run = current, (run.somewhereIn == nil) == (block.somewhereIn == nil),
                   block.start.timeIntervalSince(run.end) < joinGap, allowed(run, block) {
                    run.end = max(run.end, block.end)
                    run.seconds += block.seconds
                    if let window = block.somewhereIn, let earlier = run.somewhereIn {
                        run.somewhereIn = DateInterval(start: min(earlier.start, window.start),
                                                       end: max(earlier.end, window.end))
                    }
                    current = run
                } else {
                    if let current { result.append(current) }
                    current = block
                }
            }
            if let current { result.append(current) }
        }
        return result.sorted { ($0.start, $0.end, $0.seconds) < ($1.start, $1.end, $1.seconds) }
    }

    public static func place(_ blocks: [UsageBlock]) -> [CalendarPiece] {
        let blocks = blocks.filter { $0.end > $0.start }.sorted {
            ($0.start, $0.itemID.uuidString) < ($1.start, $1.itemID.uuidString)
        }
        var pieces: [CalendarPiece] = []
        var group: [CalendarPiece] = []
        /// When each lane of the group comes free, and the lane each app was last in.
        var lanes: [Date] = []
        var lastLane: [UUID: Int] = [:]
        func close() {
            pieces += group.map { CalendarPiece(block: $0.block, column: $0.column, columns: lanes.count) }
            group = []
            lanes = []
            lastLane = [:]
        }
        for block in blocks {
            if let groupEnd = lanes.max(), block.start >= groupEnd { close() }
            let lane = lastLane[block.itemID].flatMap { lanes[$0] <= block.start ? $0 : nil }
                ?? lanes.firstIndex { $0 <= block.start }
                ?? lanes.count
            if lane == lanes.count { lanes.append(block.end) } else { lanes[lane] = block.end }
            lastLane[block.itemID] = lane
            group.append(CalendarPiece(block: block, column: lane, columns: 0))
        }
        close()
        return pieces
    }
}
