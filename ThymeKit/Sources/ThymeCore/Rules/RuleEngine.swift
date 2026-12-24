import Foundation

/// What the monitor extension saw at one wake: the total fire that woke it (if any) and Apple's per-app numbers.
public struct WakeObservation: Sendable {
    public var at: Date
    /// Today's total-use minutes, when a total threshold woke the extension.
    public var totalMinute: Int?
    /// Apple's cumulative seconds today, per item.
    public var itemSeconds: [UUID: Double]
    /// Seconds per item since the previous fetch.
    public var intervalSeconds: [UUID: Double]
    /// Items seen for the first time on this phone.
    public var newItems: [UUID]

    public init(at: Date, totalMinute: Int?, itemSeconds: [UUID: Double] = [:], intervalSeconds: [UUID: Double] = [:],
                newItems: [UUID] = []) {
        self.at = at
        self.totalMinute = totalMinute
        self.itemSeconds = itemSeconds
        self.intervalSeconds = intervalSeconds
        self.newItems = newItems
    }
}

/// What the monitor extension remembers between wakes, for the rolling ladder and rules. Reset at each new day.
public struct MonitorDayState: Codable, Sendable, Equatable {
    public var day: DayKey
    public var totalMinute = 0
    public var lastTotalFireAt: Date?
    /// Start of the current run of use, from total fires.
    public var runStart: Date?
    /// Seconds per item within the current run, to name the dominant app.
    public var runSeconds: [UUID: Double] = [:]
    /// Apple's cumulative seconds today, per item.
    public var itemSeconds: [UUID: Double] = [:]
    /// One-shot alert keys already sent today.
    public var fired: Set<String> = []
    /// Last send time of repeating alerts.
    public var lastAlertAt: [String: Date] = [:]
    /// The last wake that did the wake's work (`classifyFire`). Optional, as are the fields after it: a state saved by
    /// an older build lacks them, and a decoding failure would start the day over.
    public var lastWakeAt: Date?
    /// Fires today that repeated a minute already seen (`FireVerdict`).
    public var repeatFires: Int?
    /// The highest minute classified new today, ahead of `totalMinute` while its wake samples.
    public var classifiedMinute: Int?
    /// Repeat wakes since the last new minute, and whether today's note of them was made (`onlyRepeats`).
    public var repeatWakesSinceNew: Int?
    public var onlyRepeatsNoted: Bool?
    /// Total-use minutes in the current run, from its first fire, and the clock minutes of today's earlier runs (each
    /// capped at its length) with the minutes a run's first fire jumped by, replayed ones (`Reconstructor.replayGap`)
    /// and ones delivered late (`Reconstructor.lateMinutes`): `inUseMinutes`. Nil in a state from an older build, which
    /// counts its total so far as it is.
    public var runMinutes: Int?
    public var inUseBeforeRun: Double?

    /// Today's use in clock minutes, as the parent's "Phone in use" counts it (`DayTimeline.clockMinutes`): iOS's count
    /// can run faster than the clock (an app showing an ad in a web view counts about twice), so each run counts its
    /// minutes but never more than it lasted.
    public var inUseMinutes: Double {
        guard let runMinutes else { return Double(totalMinute) }
        let run = Double(runMinutes)
        guard let runStart, let lastTotalFireAt else { return (inUseBeforeRun ?? 0) + run }
        return (inUseBeforeRun ?? 0) + min(run, lastTotalFireAt.timeIntervalSince(runStart) / 60)
    }

    public init(day: DayKey) {
        self.day = day
    }

    /// Updates the state with a wake, starting over on a new day.
    public mutating func record(_ wake: WakeObservation, calendar: Calendar = .current) {
        let today = DayKey(wake.at, calendar: calendar)
        if day != today {
            self = MonitorDayState(day: today)
        }
        lastWakeAt = wake.at
        if let minute = wake.totalMinute, minute > totalMinute {
            let added = minute - totalMinute
            if runMinutes == nil, totalMinute > 0 {
                // A state from an older build: what it counted so far stays as it was.
                inUseBeforeRun = Double(totalMinute)
                runMinutes = 0
            }
            if lastTotalFireAt.map({ wake.at.timeIntervalSince($0) > Reconstructor.runGap + 60 }) ?? true {
                // A new run: the last one counts at most its length. A first fire's jump is minutes from before it
                // (a pause in the wakes, or before tracking), counted as they are.
                inUseBeforeRun = inUseMinutes + Double(added - 1)
                runMinutes = 1
                runStart = wake.at.addingTimeInterval(-60)
                runSeconds = [:]
            } else if lastTotalFireAt.map({ wake.at.timeIntervalSince($0) < Reconstructor.replayGap }) ?? false {
                // iOS replaying minutes (a registration's catch-up): they took no time here, so the run can't hold
                // them; they count as they are.
                inUseBeforeRun = (inUseBeforeRun ?? 0) + Double(added)
            } else {
                // Minutes iOS delivered late are from before this run, as far as today has time for them there.
                let span = lastTotalFireAt.map { wake.at.timeIntervalSince($0) } ?? 0
                let before = (runStart ?? wake.at).timeIntervalSince(today.start(in: calendar)) / 60 - (inUseBeforeRun ?? 0)
                let late = min(Reconstructor.lateMinutes(added, in: span), max(0, Int(before)))
                inUseBeforeRun = (inUseBeforeRun ?? 0) + Double(late)
                runMinutes = (runMinutes ?? 0) + added - late
            }
            lastTotalFireAt = wake.at
            totalMinute = minute
        }
        for (item, seconds) in wake.itemSeconds {
            itemSeconds[item] = max(itemSeconds[item] ?? 0, seconds)
        }
        for (item, seconds) in wake.intervalSeconds {
            runSeconds[item, default: 0] += seconds
        }
    }
}

/// Evaluates kid-side rules at each wake (PLAN.md §4.6). Pure: the extension persists `MonitorDayState`.
public struct RuleEngine: Sendable {
    /// How a "New app used" alert's body starts ("First time using example.com."), which tells one apart once its rule
    /// is deleted (`AlertFeed.isNewApp`).
    public static let firstUse = "First time using "

    public var kidID: UUID
    public var kidName: String
    public var items: [UUID: TrackedItem]
    /// The kid's resolved policy, whose Uncounted apps the phone's daily total leaves out.
    public var policy: Policy?
    /// Apps whose use is Safari's on their website (`WebMirror`).
    public var mirrored: Set<UUID>
    public var calendar: Calendar

    public init(kidID: UUID, kidName: String, items: [UUID: TrackedItem], policy: Policy? = nil,
                mirrored: Set<UUID> = [], calendar: Calendar = .current) {
        self.kidID = kidID
        self.kidName = kidName
        self.items = items
        self.policy = policy
        self.mirrored = mirrored
        self.calendar = calendar
    }

    public func process(_ wake: WakeObservation, state: inout MonitorDayState, rules: [Rule]) -> [AlertRecord] {
        state.record(wake, calendar: calendar)
        var alerts: [AlertRecord] = []
        for rule in rules where rule.enabled && rule.kidID == kidID {
            alerts += evaluate(rule, wake: wake, state: &state)
        }
        return alerts
    }

    func evaluate(_ rule: Rule, wake: WakeObservation, state: inout MonitorDayState) -> [AlertRecord] {
        let at = wake.at
        switch rule.condition {
        case let .quietHours(windowName, start, end, weekdays, repeatEvery):
            guard let window = quietWindowStart(at: at, start: start, end: end, weekdays: weekdays) else { return [] }
            let key = "q.\(rule.id).\(Int(window.timeIntervalSince1970))"
            var alerts: [AlertRecord] = []
            for (item, seconds) in wake.intervalSeconds.sorted(by: { $0.value > $1.value }) where seconds >= 30 {
                let itemKey = key + ".\(item)"
                guard !state.fired.contains(itemKey) else { continue }
                state.fired.insert(itemKey)
                alerts.append(alert(rule, item: item, at: at, title: "\(kidName): \(windowName)",
                                    body: "\(name(of: item)) is open (\(minutes(state.itemSeconds[item])) min today)."))
            }
            guard wake.totalMinute != nil else { return alerts }
            if let last = state.lastAlertAt[key] {
                guard at.timeIntervalSince(last) >= Double(repeatEvery) * 60 else { return alerts }
                state.lastAlertAt[key] = at
                return alerts + [alert(rule, item: nil, at: at, title: "\(kidName): still on the phone",
                                       body: "Still in use during \(windowName) (\(clock(at))).")]
            }
            state.lastAlertAt[key] = at
            return [alert(rule, item: nil, at: at, title: "\(kidName): phone in use",
                          body: "In use during \(windowName) (\(clock(at))).")] + alerts

        case let .dailyThreshold(itemID, limit):
            let used = itemID.map { minutes(state.itemSeconds[$0]) } ?? countedMinutes(state)
            guard used >= limit else { return [] }
            let key = "d.\(rule.id)"
            guard !state.fired.contains(key) else { return [] }
            state.fired.insert(key)
            let what = itemID.map(name(of:))
            return [alert(rule, item: itemID, at: at, title: "\(kidName): \(what ?? "phone") over \(limit) min",
                          body: "\(used) min on \(what ?? "the phone") today.")]

        case let .longSession(limit):
            guard wake.totalMinute != nil, let runStart = state.runStart,
                  at.timeIntervalSince(runStart) >= Double(limit) * 60 else { return [] }
            let key = "l.\(rule.id).\(Int(runStart.timeIntervalSince1970))"
            guard !state.fired.contains(key) else { return [] }
            state.fired.insert(key)
            let length = Int(at.timeIntervalSince(runStart) / 60)
            let dominant = state.runSeconds.max { $0.value < $1.value }?.key
            let mostly = dominant.map { ", mostly \(name(of: $0))" } ?? ""
            return [alert(rule, item: dominant, at: at, title: "\(kidName): long session",
                          body: "On the phone for \(length) min straight\(mostly).")]

        case .newApp:
            return wake.newItems.map { item in
                alert(rule, item: item, at: at,
                      title: "\(kidName): new \(items[item]?.kind == .domain ? "website" : "app")",
                      body: "\(Self.firstUse)\(name(of: item)).")
            }

        case .staleness:
            return []
        }
    }

    /// Not a parent's rule: the phone lost data access (Apple's Screen Time can take it back, PLAN.md §16), so wakes
    /// get no per-app numbers. One alert per loss and day; a fetch that works re-arms it. `hasAccess` is nil when the
    /// fetch said neither (a timeout).
    public func accessAlert(hasAccess: Bool?, at: Date, state: inout MonitorDayState) -> AlertRecord? {
        let key = "access-lost"
        switch hasAccess {
        case true?:
            state.fired.remove(key)
            return nil
        case false? where !state.fired.contains(key):
            state.fired.insert(key)
            return AlertRecord(kidID: kidID, ruleID: nil, itemID: nil, at: at,
                               title: "\(kidName): ScreenThyme lost usage data",
                               body: "Apple's Screen Time took it back on \(kidName)'s phone. Open ScreenThyme there and allow usage data access; Screen Time limits for \(kidName) in Settings can take it again.")
        default:
            return nil
        }
    }

    /// The start of the quiet window containing `at`, or nil if `at` is outside every window.
    func quietWindowStart(at: Date, start: Int, end: Int, weekdays: Set<Int>) -> Date? {
        DailyWindow(startMinute: start, endMinute: end, weekdays: weekdays).occurrence(containing: at, calendar: calendar)?.start
    }

    func name(of itemID: UUID) -> String {
        items[itemID]?.displayName ?? "an app"
    }

    func minutes(_ seconds: Double?) -> Int {
        Int(((seconds ?? 0) / 60).rounded(.down))
    }

    /// Today's use in clock minutes (`MonitorDayState.inUseMinutes`), less what Uncounted apps and apps in the Hidden
    /// category held (`DayTotal`).
    func countedMinutes(_ state: MonitorDayState) -> Int {
        guard let policy else { return max(0, Int(state.inUseMinutes.rounded())) }
        // Moved apps count with their custom category (Hidden among them), as `DayTotal` counts them.
        let items = CustomCategories(policy: policy, items: items).categorizing(items)
        let uncounted = policy.uncountedSeconds(items: items, usage: state.itemSeconds, mirrored: mirrored)
        let hidden = EnforcementPlanner.hiddenSeconds(items: items, usage: state.itemSeconds, excluding: mirrored)
        return max(0, Int(state.inUseMinutes.rounded()) - Int((uncounted / 60).rounded()) - Int((hidden / 60).rounded()))
    }

    func clock(_ date: Date) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return RuleCondition.clock(parts.hour! * 60 + parts.minute!)
    }

    func alert(_ rule: Rule, item: UUID?, at: Date, title: String, body: String) -> AlertRecord {
        AlertRecord(kidID: kidID, ruleID: rule.id, itemID: item, at: at, title: title, body: body)
    }
}
