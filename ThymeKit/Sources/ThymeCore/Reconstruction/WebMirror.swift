import Foundation

/// Apps Apple's data reports for time on their website in Safari. On a kid's phone, Depop, Urban Outfitters, Amazon and
/// two New York Times apps had use though none was installed: every minute of theirs fell inside Safari's in the same
/// interval, and Apple listed no website for those shops. So that time counts twice in Apple's per-app numbers, as
/// Safari and as the app. All-apps totals leave these apps out; category limits still count them (Safari isn't in the
/// shop's category, and it's the only record of what was browsed). No scan lists them: they aren't installed.
/// An app's in-app browser does it too: Amazon's minutes later fell inside Libby's (which opens amazon.com for Kindle
/// books), not Safari's. Inside another app's time is weaker evidence (a real app used a few seconds beside a busier one
/// looks the same), so it takes `minimumElsewhere` seconds in the week as well.
/// A surer test needs Apple's apps list (`FamilyInventory`), which lists every installed app: an app with use in the
/// week that was seen before the last import and that no import has matched isn't installed
/// (`TokenMatching.Unmatched.toScan`), so its time was its website's, wherever it fell. The overlap tests are for apps
/// seen since the last import, and for a phone with no import yet.
public struct WebMirror: Codable, Sendable, Equatable {
    public static let browser = "com.apple.mobilesafari"
    /// The share of an app's seconds inside Safari's that makes it a website's.
    public static let share = 0.95
    /// The days that count, today included.
    public static let days = 7
    /// Seconds in the week an app needs before time inside other apps' makes it a website's: Find My, Files and Clock,
    /// used a few seconds at a time beside busier apps, had 25 to 40.
    public static let minimumElsewhere = 120.0

    /// An app's seconds in a day, and how many of them fell inside Safari's, or inside another app's, in the same
    /// interval. A tally saved before `inApp` was added fails to decode, and the Sampler starts it again.
    public struct Seconds: Codable, Sendable, Equatable {
        public var all = 0.0
        public var inSafari = 0.0
        public var inApp = 0.0
    }

    /// Day → app item → its seconds.
    public var byDay: [DayKey: [UUID: Seconds]] = [:]

    public init() {}

    /// Adds samples from Apple's data. A fetch's samples for one hour share their interval, so an app's sample is
    /// compared with Safari's of the same day, start and end.
    public mutating func add(_ samples: some Sequence<UsageSample>, items: [UUID: TrackedItem]) {
        let byInterval = Dictionary(grouping: samples) { Interval(day: $0.day, start: $0.start, end: $0.end) }
        for (interval, samples) in byInterval {
            var seconds: [UUID: Double] = [:]
            for sample in samples { seconds[sample.itemID, default: 0] += sample.seconds }
            for (id, used) in seconds {
                guard let item = items[id], item.kind == .app, !item.isScanned, item.identifier != Self.browser else { continue }
                let safari = seconds[TrackedItem.id(kid: item.kidID, kind: .app, identifier: Self.browser)] ?? 0
                // The busiest other app, Safari included.
                let busiest = seconds.filter { $0.key != id }.values.max() ?? 0
                byDay[interval.day, default: [:]][id, default: Seconds()].all += used
                // A second and a half of slack: the two are fetched together but rounded apart.
                if used <= safari + 1.5 { byDay[interval.day, default: [:]][id, default: Seconds()].inSafari += used }
                if used <= busiest + 1.5 { byDay[interval.day, default: [:]][id, default: Seconds()].inApp += used }
            }
        }
    }

    private struct Interval: Hashable {
        var day: DayKey
        var start: Date
        var end: Date
    }

    /// Forgets days before the last `days`.
    public mutating func prune(today: DayKey) {
        let first = today.adding(days: 1 - Self.days)
        byDay = byDay.filter { $0.key >= first }
    }

    /// The apps used over the last `days`, as far as this tally has seen; with `items`, not those whose use was their
    /// website's (`mirrored`).
    public func used(today: DayKey, items: [UUID: TrackedItem]? = nil, lastImport: Date? = nil) -> Set<UUID> {
        let first = today.adding(days: 1 - Self.days)
        let used = Set(byDay.filter { $0.key >= first && $0.key <= today }.values.flatMap { apps in
            apps.filter { $0.value.all > 0 }.keys
        })
        return items.map { used.subtracting(mirrored(items: $0, today: today, lastImport: lastImport)) } ?? used
    }

    /// The apps whose use over the last `days` (the week unless given) was their website's: not installed by the last import of Apple's apps
    /// list (`lastImport`, nil before the first), or with their time inside Safari's or another app's. An app a scanned
    /// item with a token is matched to is installed, so it never is.
    public func mirrored(items: [UUID: TrackedItem], today: DayKey, lastImport: Date? = nil,
                         days: Int = WebMirror.days) -> Set<UUID> {
        let first = today.adding(days: 1 - days)
        var total: [UUID: Seconds] = [:]
        for (day, apps) in byDay where day >= first && day <= today {
            for (id, seconds) in apps {
                total[id, default: Seconds()].all += seconds.all
                total[id, default: Seconds()].inSafari += seconds.inSafari
                total[id, default: Seconds()].inApp += seconds.inApp
            }
        }
        let matched = TokenMatching.matchedIDs(Array(items.values))
        let overlapping = Set(total.filter { id, seconds in
            guard seconds.all > 0, !matched.contains(id) else { return false }
            return seconds.inSafari >= Self.share * seconds.all
                || seconds.all >= Self.minimumElsewhere && seconds.inApp >= Self.share * seconds.all
        }.keys)
        // `add` never tallies Safari, so it can't be one; the guard is for a tally saved by an older build.
        let used = Set(total.filter { $0.value.all > 0 && items[$0.key]?.identifier != Self.browser }.keys)
        let notInstalled = TokenMatching.unmatched(Array(items.values), lastImport: lastImport, used: used).toScan.map(\.id)
        return overlapping.union(notInstalled)
    }
}
