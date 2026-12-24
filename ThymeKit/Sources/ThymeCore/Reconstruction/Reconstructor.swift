import Foundation

/// One in-use minute from the total ladder.
public struct InUseMinute: Sendable, Hashable {
    public var start: Date
    public var end: Date
    /// Spread out from a burst of fires, or put back where a late delivery left empty time, rather than observed directly.
    public var inferred: Bool
}

/// An app's usage today, from Apple's numbers.
public struct ItemUsage: Sendable, Hashable {
    public var seconds: Double
    public var firstAt: Date
    public var lastAt: Date

    public var minutes: Int { Int((seconds / 60).rounded()) }
}

/// A stretch on an item's timeline lane: `seconds` of use somewhere between `start` and `end`.
public struct UsageBlock: Sendable, Hashable, Identifiable {
    public var itemID: UUID
    public var start: Date
    public var end: Date
    public var seconds: Double
    /// Set when no on-time check-in places this use: it happened sometime in this window, and the block is drawn
    /// at a best guess.
    public var somewhereIn: DateInterval?
    /// For a browser or Home Screen web app: the website it most likely showed, the one whose time matches its own.
    public var site: UUID?
    /// Each website's use, in this block's check-ins, that the browser's own time can account for.
    var siteSeconds: [UUID: Double] = [:]

    /// The block's seconds as lists count them: a browser's, less its time on websites (theirs, in their own blocks).
    public var ownSeconds: Double {
        max(0, seconds - siteSeconds.values.reduce(0, +))
    }

    public var id: String { "\(itemID)-\(start.timeIntervalSince1970)" }
    /// The share of the stretch the item was in use: 1 when it filled it.
    public var intensity: Double {
        min(1, seconds / max(end.timeIntervalSince(start), 1))
    }
}

public struct DayTimeline: Sendable {
    public var inUse: [InUseMinute]
    /// How well each stretch of the day can be placed in time, from the check-ins.
    public var coverage: [CoverageSpan]
    /// Stretches of continuous use (gaps of at most `Reconstructor.runGap`).
    public var runs: [DateInterval]
    public var blocks: [UsageBlock]
    /// Apple's numbers, each app's and website's (the call screen's as Phone's, `ItemAliases`).
    public var items: [UUID: ItemUsage]
    /// Each app's and website's use as lists show it: a browser's time on a website is the site's, a website's time
    /// inside another app (an ad) is the app's (`BrowserSites`), iOS's sheets over an app are gone (`DayInput.overlays`),
    /// and so is anything left with under a second.
    public var attributed: [UUID: ItemUsage] = [:]
    /// From the total ladder.
    public var totalMinutes: Int
    /// Total-ladder minutes replayed at a registration: counted, but their times are unknown.
    public var preTrackingMinutes: Int
    /// Fires dropped as impossible.
    public var suspectFires: Int
    public var lastTotalFireAt: Date?
    /// How long the phone was in use, in clock minutes: each run of use counts its ladder minutes but never more than
    /// the run lasted, plus the minutes before tracking. iOS's count can run faster than the clock (an app showing an
    /// ad in a web view counts about twice), so `totalMinutes` can be far above the time that passed
    /// (`Reconstructor.clockMinutes`).
    public var clockMinutes: Int = 0

    /// `inUse` as stretches to draw: minutes that touch, and are equally sure, are one. Drawn minute by minute, a
    /// zoomed-out day's bars overlap (each has a least width), and faint ones would add up to solid.
    public var inUseStretches: [InUseMinute] {
        var stretches: [InUseMinute] = []
        for minute in inUse {
            if let last = stretches.last, last.inferred == minute.inferred, minute.start.timeIntervalSince(last.end) < 1 {
                stretches[stretches.count - 1].end = max(last.end, minute.end)
            } else {
                stretches.append(minute)
            }
        }
        return stretches
    }

    /// Apple's total over apps and websites (websites also count toward Safari, so this can double count).
    public var appMinutes: Int {
        Int((items.values.reduce(0) { $0 + $1.seconds } / 60).rounded())
    }
}

/// Builds a day from total fires (when the phone was in use) and Apple's per-app samples (what was used, exactly).
/// Pure and deterministic.
public enum Reconstructor {
    /// A pause longer than this ends a run of use.
    public static let runGap: TimeInterval = 120
    /// Fires may run this far ahead of wall-clock time before they count as impossible.
    static let tolerance: TimeInterval = 90
    /// Catch-up fires keep arriving this long after a registration.
    static let catchUpWindow: TimeInterval = 900
    /// Samples this close together are one stretch on a lane.
    static let blockGap: TimeInterval = 5
    /// Total fires closer together than this are iOS replaying minutes already counted (a registration's catch-up, a
    /// chain of rolls), not use as it happens: even a count running twice as fast as the clock fires only about every
    /// 30 s. Their minutes count as they are, never capped by the time they took (`clockMinutes`).
    public static let replayGap: TimeInterval = 5

    public static func build(_ input: DayInput) -> DayTimeline {
        var input = input
        // Refetches before aliases: an alias's samples share their fetch's start with its target's.
        input.samples = ItemAliases.apply(input.aliases, to: UsageSample.latestPerStart(input.samples))
        let apple = input.samples
        // iOS's sheets over an app are in its time already.
        input.samples.removeAll { input.overlays.contains($0.itemID) }
        let total = clean(input.total, dayStart: input.dayStart)
        let (inUse, preTracking, replays) = inUseMinutes(total.points, dayStart: input.dayStart,
                                                trackingStarts: input.trackingStarts)
        let stretches = CheckIns.stretches(input)
        let pieces = CheckIns.pieces(stretches, websites: input.websites, browsers: input.browsers)
        var timeline = DayTimeline(inUse: inUse,
                                   coverage: CheckIns.coverage(stretches),
                                   runs: mergeRuns(inUse),
                                   blocks: merge(pieces).map(withSite),
                                   items: usage(apple),
                                   totalMinutes: total.points.last?.minute ?? 0,
                                   preTrackingMinutes: preTracking,
                                   suspectFires: total.suspects,
                                   lastTotalFireAt: total.points.last?.at)
        timeline.clockMinutes = clockMinutes(timeline.inUse, runs: timeline.runs, preTracking: preTracking,
                                             replays: replays)
        timeline.attributed = usage(BrowserSites.attributed(input.samples, websites: input.websites, browsers: input.browsers))
            .filter { $0.value.seconds >= 1 }
        return timeline
    }

    /// Each item's seconds in the samples, and when they were.
    static func usage(_ samples: [UsageSample]) -> [UUID: ItemUsage] {
        var items: [UUID: ItemUsage] = [:]
        for sample in samples where sample.seconds > 0 {
            var usage = items[sample.itemID] ?? ItemUsage(seconds: 0, firstAt: sample.start, lastAt: sample.end)
            usage.seconds += sample.seconds
            usage.firstAt = min(usage.firstAt, sample.start)
            usage.lastAt = max(usage.lastAt, sample.end)
            items[sample.itemID] = usage
        }
        return items
    }

    /// Each item's pieces, with back-to-back ones (both placed, or both guessed) merged into one stretch.
    static func merge(_ pieces: [UsageBlock]) -> [UsageBlock] {
        var blocks: [UsageBlock] = []
        for (_, itemPieces) in Dictionary(grouping: pieces, by: \.itemID) {
            var current: UsageBlock?
            for piece in itemPieces.sorted(by: { $0.start < $1.start }) {
                if var block = current, (block.somewhereIn == nil) == (piece.somewhereIn == nil),
                   piece.start.timeIntervalSince(block.end) <= blockGap {
                    block.end = max(block.end, piece.end)
                    block.seconds += piece.seconds
                    block.siteSeconds.merge(piece.siteSeconds, uniquingKeysWith: +)
                    if let window = piece.somewhereIn, let earlier = block.somewhereIn {
                        block.somewhereIn = DateInterval(start: min(earlier.start, window.start),
                                                         end: max(earlier.end, window.end))
                    }
                    current = block
                } else {
                    if let current { blocks.append(current) }
                    current = piece
                }
            }
            if let current { blocks.append(current) }
        }
        return blocks.sorted { ($0.start, $0.end, $0.seconds) < ($1.start, $1.end, $1.seconds) }
    }

    /// A browser's or web app's block takes the website that accounts for at least half its time. Apple counts their
    /// use twice: under the app's bundle ID (one shared by every Home Screen web app), and under the site's domain.
    static func withSite(_ block: UsageBlock) -> UsageBlock {
        var block = block
        let best = block.siteSeconds.max { ($0.value, $1.key.uuidString) < ($1.value, $0.key.uuidString) }
        if let best, best.value >= block.seconds / 2 { block.site = best.key }
        return block
    }

    static func inCatchUp(_ date: Date, starts: [Date]) -> Bool {
        starts.contains { date >= $0 && date.timeIntervalSince($0) <= catchUpWindow }
    }

    // MARK: - Cleaning

    struct Series {
        var points: [FirePoint]
        var suspects: Int
        /// Indices into `points` that arrived faster than wall-clock time allows (catch-up or misfire).
        var bursts: Set<Int>
    }

    /// Fires closer together than this are one delivery. iOS delivers catch-up fires (after a registration) in
    /// random order, sometimes throttled to ~2 per second.
    static let burstGap: TimeInterval = 2

    static func clean(_ raw: [FirePoint], dayStart: Date) -> Series {
        let sorted = orderBursts(raw)
        var points: [FirePoint] = []
        var suspects = 0
        var bursts = Set<Int>()
        var lastMinute = 0
        var lastAt = dayStart
        for point in sorted {
            // Already seen: a duplicate, or a catch-up replay after re-registration.
            if point.minute <= lastMinute { continue }
            if Double(point.minute) * 60 > point.at.timeIntervalSince(dayStart) + tolerance {
                suspects += 1
                continue
            }
            if Double(point.minute - lastMinute) * 60 > point.at.timeIntervalSince(lastAt) + tolerance {
                bursts.insert(points.count)
            }
            points.append(point)
            lastMinute = point.minute
            lastAt = point.at
        }
        return Series(points: points, suspects: suspects, bursts: bursts)
    }

    /// Sorts by time, then gives every fire in a burst the burst's last time and sorts the burst by minute.
    static func orderBursts(_ raw: [FirePoint]) -> [FirePoint] {
        let byTime = raw.sorted { ($0.at, $0.minute) < ($1.at, $1.minute) }
        var result: [FirePoint] = []
        var burst: [FirePoint] = []
        func close() {
            guard let end = burst.last?.at else { return }
            result += burst.map { FirePoint(minute: $0.minute, at: end) }.sorted { $0.minute < $1.minute }
            burst = []
        }
        for point in byTime {
            if let last = burst.last, point.at.timeIntervalSince(last.at) >= burstGap { close() }
            burst.append(point)
        }
        close()
        return result
    }

    // MARK: - In-use minutes

    /// Total fires closer together than this are one delivery (a catch-up), not separate minutes.
    static let coalesce: TimeInterval = 30

    /// The minutes of a delivery of `count` that must be from before the delivery ahead of it, `span` earlier. iOS can
    /// fall many minutes behind during steady use, then deliver them all at once. None while the count could just be
    /// running fast (up to twice the clock, `DayTimeline.clockMinutes`): those minutes took the time they took.
    static func lateMinutes(_ count: Int, in span: TimeInterval) -> Int {
        guard Double(count) * 60 > 2 * span + tolerance else { return 0 }
        return count - max(1, Int(span / 60))
    }

    /// Up to `count` whole minutes in the time before `limit` that `minutes` leave empty, latest first.
    static func emptyMinutes(_ count: Int, before limit: Date, among minutes: [InUseMinute], dayStart: Date) -> [InUseMinute] {
        var found: [InUseMinute] = []
        var end = limit
        func fill(from start: Date) {
            while found.count < count, end.timeIntervalSince(start) >= 60 {
                let next = end.addingTimeInterval(-60)
                found.append(InUseMinute(start: next, end: end, inferred: true))
                end = next
            }
        }
        for minute in minutes.sorted(by: { $0.start > $1.start }) where found.count < count {
            fill(from: minute.end)
            end = min(end, minute.start)
        }
        fill(from: dayStart)
        return found
    }

    /// Each total fire ends one in-use minute. A jump of n minutes is spread back from the fire. Minutes delivered late
    /// (`lateMinutes`) go in the empty time before the previous delivery, nearest first; any that find none are
    /// squeezed in after it. A registration's catch-up is different: its minutes happened before tracking and are only
    /// counted.
    static func inUseMinutes(_ points: [FirePoint], dayStart: Date,
                             trackingStarts: [Date] = [])
        -> (minutes: [InUseMinute], preTracking: Int, replays: [(at: Date, minutes: Int)]) {
        var deliveries: [FirePoint] = []
        // Each delivery's replayed minutes: fires within `replayGap` of the one before (always the same delivery).
        var replayed: [Int] = []
        // Each delivery's late minutes, from each jump and the pause before it: a delivery can also be a long chain of
        // fires from a fast count. Fires within `replayGap` are one jump.
        var lates: [Int] = []
        var before = FirePoint(minute: 0, at: dayStart)
        var last = before
        for (index, point) in points.enumerated() {
            if point.at.timeIntervalSince(last.at) >= replayGap { before = last }
            last = point
            let jumpEnds = index + 1 == points.count || points[index + 1].at.timeIntervalSince(point.at) >= replayGap
            let late = jumpEnds ? lateMinutes(point.minute - before.minute, in: point.at.timeIntervalSince(before.at)) : 0
            if let last = deliveries.last, point.at.timeIntervalSince(last.at) < coalesce {
                if point.at.timeIntervalSince(last.at) < replayGap { replayed[replayed.count - 1] += point.minute - last.minute }
                deliveries[deliveries.count - 1] = point
                lates[lates.count - 1] += late
            } else {
                deliveries.append(point)
                replayed.append(0)
                lates.append(late)
            }
        }
        var minutes: [InUseMinute] = []
        var preTracking = 0
        var replays: [(at: Date, minutes: Int)] = []
        var previous = FirePoint(minute: 0, at: dayStart)
        for (index, point) in deliveries.enumerated() {
            var count = point.minute - previous.minute
            var replay = replayed[index]
            // A registration's catch-up: more minutes than have passed since tracking started. Only the excess is
            // before tracking; minutes that fit in the elapsed time are real use.
            if count > 1, let start = trackingStarts.last(where: { $0 <= point.at }), inCatchUp(point.at, starts: [start]) {
                let elapsed = point.at.timeIntervalSince(max(previous.at, start))
                let excess = count - Int((elapsed / 60).rounded())
                if excess > 0 {
                    preTracking += excess
                    count -= excess
                    // The replays counted before tracking are counted there, not again as their run's.
                    replay = max(0, replay - excess)
                }
            }
            guard count > 0 else {
                previous = point
                continue
            }
            let span = point.at.timeIntervalSince(previous.at)
            // The whole delivery's too: minutes counted before tracking are gone from `count`.
            let late = min(lates[index], lateMinutes(count, in: span))
            if late > 0 {
                let earlier = emptyMinutes(late, before: previous.at, among: minutes, dayStart: dayStart)
                minutes += earlier
                count -= earlier.count
            }
            let width = min(60, span / Double(count))
            // Several minutes per wake is normal (one wake per `RollingLadder.step`); faster than real time isn't.
            let inferred = Double(count) * 60 > span + tolerance
            // Replayed minutes raise their run's cap only as far as the delivery squeezed them: those that still fit
            // in the time since the delivery before are in the run's length already.
            let squeezed = Int(((Double(count) * 60 - span) / 60).rounded(.up))
            let credit = min(replay, count, max(0, squeezed))
            if credit > 0 { replays.append((point.at, credit)) }
            for offset in 0..<count {
                let end = point.at.addingTimeInterval(-Double(offset) * width)
                minutes.append(InUseMinute(start: end.addingTimeInterval(-width), end: end, inferred: inferred))
            }
            previous = point
        }
        return (minutes.sorted { $0.start < $1.start }, preTracking, replays)
    }

    /// The in-use minutes in clock time: each run counts its minutes, capped at the run's own length, so a count
    /// running faster than the clock can't add more time than passed. Capping by run rather than by fire lets a late
    /// wake's minute and an early one's even out. Replayed minutes still among the in-use ones and squeezed into less
    /// time than they count (`inUseMinutes`'s `replays`, at their delivery's fire) raise their run's cap by as many
    /// minutes, and the minutes before tracking count as they are.
    static func clockMinutes(_ minutes: [InUseMinute], runs: [DateInterval], preTracking: Int,
                             replays: [(at: Date, minutes: Int)] = []) -> Int {
        var replayed = [Int](repeating: 0, count: runs.count)
        for replay in replays {
            if let run = runs.firstIndex(where: { $0.start <= replay.at && replay.at <= $0.end }) {
                replayed[run] += replay.minutes
            }
        }
        var seconds = 0.0
        var index = 0
        for (run, interval) in runs.enumerated() {
            var count = 0
            while index < minutes.count, minutes[index].start <= interval.end {
                count += 1
                index += 1
            }
            seconds += min(Double(count) * 60, interval.duration + Double(replayed[run]) * 60)
        }
        return Int((seconds / 60).rounded()) + preTracking
    }

    static func mergeRuns(_ minutes: [InUseMinute], gap: TimeInterval = runGap) -> [DateInterval] {
        var runs: [DateInterval] = []
        for minute in minutes {
            if let last = runs.last, minute.start.timeIntervalSince(last.end) <= gap {
                runs[runs.count - 1] = DateInterval(start: last.start, end: max(last.end, minute.end))
            } else {
                runs.append(DateInterval(start: minute.start, end: minute.end))
            }
        }
        return runs
    }

}
