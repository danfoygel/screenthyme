import Foundation

// A Mac's use, from the app in front (PLAN.md §20, a spike): macOS has no Screen Time API for other apps, but any app
// can see which app is in front and how long since the last key press. Spans of front apps and websites become the same
// fires and samples a kid's phone uploads, so parents' phones show a Mac with no changes.

/// One stretch of an app (or a browser's website) in front while someone was at the Mac.
public struct ForegroundSpan: Codable, Sendable, Hashable {
    public var kind: ItemKind
    /// Bundle ID or domain.
    public var identifier: String
    public var name: String?
    public var start: Date
    public var end: Date

    public init(kind: ItemKind, identifier: String, name: String? = nil, start: Date, end: Date) {
        self.kind = kind
        self.identifier = identifier
        self.name = name
        self.start = start
        self.end = end
    }

    public var seconds: Double { end.timeIntervalSince(start) }
}

/// What's in front: an app, and the website it shows when it's a browser.
public struct ForegroundState: Sendable, Hashable {
    public struct Front: Sendable, Hashable {
        public var identifier: String
        public var name: String?

        public init(identifier: String, name: String? = nil) {
            self.identifier = identifier
            self.name = name
        }
    }

    public var app: Front?
    public var site: Front?
    /// Someone's at the Mac: awake, unlocked, and recent input (or a video holding the display awake).
    public var present: Bool

    public init(app: Front?, site: Front? = nil, present: Bool) {
        self.app = app
        self.site = site
        self.present = present
    }
}

/// Turns a stream of `ForegroundState`s into spans. Feed it every change and every poll.
public struct ForegroundTracker: Sendable {
    private var app: (front: ForegroundState.Front, since: Date)?
    private var site: (front: ForegroundState.Front, since: Date)?

    public init() {}

    /// Spans that closed at `at`. Spans shorter than a second are dropped.
    public mutating func update(_ state: ForegroundState, at: Date) -> [ForegroundSpan] {
        var closed: [ForegroundSpan] = []
        let app = state.present ? state.app : nil
        let site = app == nil ? nil : state.site
        if self.app?.front.identifier != app?.identifier {
            if let open = self.app { closed.append(span(.app, open, until: at)) }
            self.app = app.map { ($0, at) }
        } else if let app, self.app?.front.name == nil {
            self.app?.front.name = app.name
        }
        if self.site?.front.identifier != site?.identifier {
            if let open = self.site { closed.append(span(.domain, open, until: at)) }
            self.site = site.map { ($0, at) }
        }
        return closed.filter { $0.seconds >= 1 }
    }

    /// The spans still open, as if they ended at `at`.
    public func open(at: Date) -> [ForegroundSpan] {
        [app.map { span(.app, $0, until: at) }, site.map { span(.domain, $0, until: at) }]
            .compactMap { $0 }.filter { $0.seconds >= 1 }
    }

    private func span(_ kind: ItemKind, _ open: (front: ForegroundState.Front, since: Date), until end: Date) -> ForegroundSpan {
        ForegroundSpan(kind: kind, identifier: open.front.identifier, name: open.front.name, start: open.since,
                       end: max(open.since, end))
    }
}

public enum MacUsage {
    /// Where the use seen so far ends: `now` while something holds the display awake; otherwise `grace` after the last
    /// input once that's longer ago, as a phone's screen would lock, but never before `heldAwake`, the last time the
    /// display was held awake (a video that has just ended). Idle use is closed there and uploads stop there, so
    /// nothing uploaded is later cut back.
    public static func useEnd(now: Date, secondsSinceInput: TimeInterval, grace: TimeInterval, heldAwakeNow: Bool,
                              heldAwake: Date?) -> Date {
        guard !heldAwakeNow else { return now }
        let afterInput = now.addingTimeInterval(-max(0, secondsSinceInput - grace))
        return min(now, max(afterInput, heldAwake ?? .distantPast))
    }

    /// Each span cut at hour boundaries and at every fire, as samples reported at their own ends: as a phone fetches at
    /// each wake, so the reconstruction places every minute of use, even when it's uploaded late. A piece's id comes from
    /// its item and start, so the open span's last piece is the same record each upload, growing until it closes.
    public static func samples(_ spans: [ForegroundSpan], kid: UUID, calendar: Calendar = .current) -> [UsageSample] {
        let days = Set(spans.flatMap { [DayKey($0.start, calendar: calendar), DayKey($0.end, calendar: calendar)] })
        let fireTimes = days.flatMap { fires(spans, kid: kid, day: $0, calendar: calendar).map(\.firedAt) }.sorted()
        return spans.flatMap { span -> [UsageSample] in
            var pieces: [UsageSample] = []
            var start = span.start
            while start < span.end {
                let hour = calendar.dateInterval(of: .hour, for: start)!
                let fire = fireTimes.first { $0 > start } ?? span.end
                let end = min(hour.end, span.end, fire)
                let itemID = TrackedItem.id(kid: kid, kind: span.kind, identifier: span.identifier)
                pieces.append(UsageSample(id: Replay.stableUUID("mac-sample", kid.uuidString, itemID.uuidString,
                                                                "\(start.timeIntervalSince1970)"),
                                          kidID: kid, itemID: itemID, day: DayKey(start, calendar: calendar),
                                          start: start, end: end, seconds: end.timeIntervalSince(start), reportedAt: end))
                start = end
            }
            return pieces
        }
    }

    /// Total-use fires for one day: minute `n` when the `n`th minute of app use (websites aside) was reached, as the
    /// phone's wake alarm would fire. Ids come from the kid, day and minute, so uploads are idempotent.
    public static func fires(_ spans: [ForegroundSpan], kid: UUID, day: DayKey, calendar: Calendar = .current) -> [UsageFire] {
        let dayStart = day.start(in: calendar)
        let dayEnd = day.adding(days: 1, calendar: calendar).start(in: calendar)
        let pieces = spans.filter { $0.kind == .app }
            .map { (max($0.start, dayStart), min($0.end, dayEnd)) }
            .filter { $0.0 < $0.1 }
            .sorted { $0.0 < $1.0 }
        var fires: [UsageFire] = []
        var used = 0.0
        var covered = dayStart
        for (start, end) in pieces {
            // Only one app is in front at a time, but don't count an overlap twice.
            let from = max(start, covered)
            guard from < end else { continue }
            var minute = Int(used / 60) + 1
            while used + end.timeIntervalSince(from) >= Double(minute * 60) {
                let firedAt = from.addingTimeInterval(Double(minute * 60) - used)
                fires.append(UsageFire(id: Replay.stableUUID("mac-fire", kid.uuidString, day.description, "\(minute)"),
                                       kidID: kid, itemID: nil, minute: minute, firedAt: firedAt, day: day, epochID: nil))
                minute += 1
            }
            used += end.timeIntervalSince(from)
            covered = end
        }
        return fires
    }

    /// Apple's activity category for a Mac app's `LSApplicationCategoryType`, by the names a phone's Screen Time data
    /// uses. Nil when the app declares none.
    public static func category(forApplicationCategory type: String?) -> String? {
        guard let type, type.hasPrefix("public.app-category.") else { return nil }
        let name = type.dropFirst("public.app-category.".count)
        if name.hasSuffix("games") { return "Games" }
        switch name {
        case "social-networking": return "Social"
        case "entertainment", "video", "music": return "Entertainment"
        case "productivity", "business", "finance": return "Productivity & Finance"
        case "graphics-design", "photography": return "Creativity"
        case "education", "kids": return "Education"
        case "news", "reference", "books", "magazines-and-newspapers", "weather": return "Information & Reading"
        case "healthcare-fitness", "medical", "sports": return "Health & Fitness"
        case "travel", "navigation": return "Travel"
        case "food-and-drink", "shopping": return "Shopping & Food"
        case "developer-tools", "utilities": return "Utilities"
        default: return "Other"
        }
    }

    /// A browser's address as the domain Apple's data would name ("www.youtube.com" → "youtube.com"). Nil for pages
    /// that aren't websites (new tab, settings, files).
    public static func domain(fromURL string: String) -> String? {
        guard let url = URL(string: string), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              var host = url.host()?.lowercased(), !host.isEmpty else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host
    }
}
