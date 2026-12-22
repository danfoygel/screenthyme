import Foundation

/// A kid's schedule (PLAN.md "Schedule and modes"): modes like Swimming or Skiing, each in effect at its times, and
/// only somewhere if it has a geofence (inside a family place, or within some miles of one). One per kid, in the kid's
/// policy (`Policy.schedule`), so it syncs, saves and keeps history with it. Outside every mode the kid is in Default,
/// which can have a family policy of its own (`defaultPolicy`). The kid's phone enforces the policy of the one in effect
/// (its utilization and prohibited categories); parents see the mode in effect on the Kids screen and today's schedule
/// on the kid's page. On screen, modes are "scheduled policies".
public struct Schedule: Codable, Sendable, Hashable {
    /// Top first: when two modes' times overlap, the higher one is in effect.
    public var modes: [ScheduleMode]
    /// The family policy (`FamilyPolicy.id`) that applies when no mode is in effect; none when nil. Like a mode's, a
    /// deleted one stays named until a parent chooses another.
    public var defaultPolicy: UUID?

    /// What a kid is in when no mode is.
    public static let defaultModeName = "Default"

    public init(modes: [ScheduleMode] = [], defaultPolicy: UUID? = nil) {
        self.modes = modes
        self.defaultPolicy = defaultPolicy
    }

    /// Schedules saved before a field existed still load.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        modes = try container.decodeIfPresent([ScheduleMode].self, forKey: .modes) ?? []
        defaultPolicy = try container.decodeIfPresent(UUID.self, forKey: .defaultPolicy)
    }

    /// The mode with `id`.
    public func mode(_ id: UUID) -> ScheduleMode? { modes.first { $0.id == id } }

    /// The family policies the schedule uses: Default's and every mode's, so a mode starting finds its policy on the
    /// kid's phone without the internet.
    public var familyPolicyIDs: Set<UUID> {
        Set(modes.compactMap(\.policy) + [defaultPolicy].compactMap { $0 })
    }

    /// The modes scheduled at `date`, top first, with the occurrence of their times containing it. When two of a mode's
    /// times overlap, the one ending last.
    public func scheduled(at date: Date, calendar: Calendar = .current) -> [ScheduledMode] {
        modes.compactMap { mode in
            mode.times.compactMap { $0.daily.occurrence(containing: date, calendar: calendar) }
                .max { $0.end < $1.end }
                .map { ScheduledMode(mode: mode, start: $0.start, end: $0.end) }
        }
    }

    /// The mode in effect at `date` where the phone is (`location`, nil when unknown): the top one scheduled then whose
    /// geofence, if it has one, holds the phone. The others scheduled then say why they aren't.
    public func now(at date: Date, location: KnownLocation?, places: [Place], calendar: Calendar = .current) -> ModeNow {
        var result = ModeNow(defaultPolicy: defaultPolicy)
        for scheduled in scheduled(at: date, calendar: calendar) {
            let verdict = scheduled.mode.geofence.map { $0.contains(location, places: places) } ?? true
            if result.inEffect == nil, verdict == true {
                result.inEffect = scheduled
            } else if result.inEffect == nil {
                result.elsewhere.append(ModeNow.Elsewhere(scheduled: scheduled, locationUnknown: verdict == nil))
            }
        }
        return result
    }

    /// The first moment after `date` when the clock can change which mode is in effect (`now`, the one at `date`): the
    /// end of the one in effect, or the start of a mode above it (outside every mode, of any mode), today or tomorrow.
    /// Geofences aren't checked: a mode starting where the phone isn't changes nothing, and crossings come by
    /// themselves. Nil when nothing is scheduled until the end of tomorrow.
    public func nextChange(after date: Date, now: ModeNow, calendar: Calendar = .current) -> Date? {
        let above = now.inEffect.flatMap { current in modes.firstIndex { $0.id == current.mode.id } } ?? modes.count
        let ids = Set(modes.prefix(above).map(\.id))
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: date)!
        let starts = (slots(on: date, calendar: calendar) + slots(on: tomorrow, calendar: calendar))
            .filter { ids.contains($0.mode.id) && $0.start > date }.map(\.start)
        return (starts + [now.inEffect?.end].compactMap { $0 }.filter { $0 > date }).min()
    }

    /// Every time a mode is scheduled on the day starting at `day`'s midnight, by start: those starting that day, and
    /// those from the day before running past midnight into it. Geofences aren't checked.
    public func slots(on day: Date, calendar: Calendar = .current) -> [ScheduledMode] {
        let start = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: 1, to: start)!
        let yesterday = calendar.date(byAdding: .day, value: -1, to: start)!
        var slots: [ScheduledMode] = []
        for mode in modes {
            for time in mode.times {
                for from in [yesterday, start] {
                    guard let interval = time.occurrence(startingOn: from, calendar: calendar),
                          interval.end > start, interval.start < end else { continue }
                    slots.append(ScheduledMode(mode: mode, start: interval.start, end: interval.end))
                }
            }
        }
        return slots.sorted { ($0.start, $0.end) < ($1.start, $1.end) }
    }

    /// "Swimming, Skiing", or "No scheduled policies".
    public var summary: String {
        modes.isEmpty ? "No scheduled policies" : modes.map(\.name).joined(separator: ", ")
    }
}

/// One of a kid's modes: a name, when it's scheduled and, optionally, where it applies and the family policy it uses.
public struct ScheduleMode: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var name: String
    /// When it's scheduled; empty: never.
    public var times: [ModeTime]
    /// Only there, when set.
    public var geofence: ModeGeofence?
    /// The family policy (`FamilyPolicy.id`, shared by every kid) that applies in this mode; none when nil.
    public var policy: UUID?

    public init(id: UUID = UUID(), name: String, times: [ModeTime] = [], geofence: ModeGeofence? = nil,
                policy: UUID? = nil) {
        self.id = id
        self.name = name
        self.times = times
        self.geofence = geofence
        self.policy = policy
    }

    /// Modes saved before a field existed still load.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        times = try container.decodeIfPresent([ModeTime].self, forKey: .times) ?? []
        geofence = try container.decodeIfPresent(ModeGeofence.self, forKey: .geofence)
        policy = try container.decodeIfPresent(UUID.self, forKey: .policy)
    }

    /// "Tue–Fri 15:30–16:45; Sat Sun 9:00–15:00", or "Never scheduled".
    public func timesText(calendar: Calendar = .current) -> String {
        times.isEmpty ? "Never scheduled" : times.map { $0.text(calendar: calendar) }.joined(separator: "; ")
    }
}

/// A time a mode is scheduled: from `startMinute` to `endMinute` (minutes of the day; past midnight when the end is
/// earlier) on some weekdays, of the day it starts. As Downtime windows: no weekdays means every day.
public struct ModeTime: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var startMinute: Int
    public var endMinute: Int
    /// Calendar numbering (1 = Sunday); empty means every day.
    public var weekdays: Set<Int>

    public init(id: UUID = UUID(), startMinute: Int, endMinute: Int, weekdays: Set<Int> = []) {
        self.id = id
        self.startMinute = startMinute
        self.endMinute = endMinute
        self.weekdays = weekdays
    }

    public var daily: DailyWindow { DailyWindow(startMinute: startMinute, endMinute: endMinute, weekdays: weekdays) }

    /// Starting and ending at the same minute: never in effect.
    public var isEmpty: Bool { startMinute == endMinute }

    /// Its occurrence starting on the day of midnight `day`, if it has one that day.
    func occurrence(startingOn day: Date, calendar: Calendar) -> DateInterval? {
        guard !isEmpty, weekdays.isEmpty || weekdays.contains(calendar.component(.weekday, from: day)) else { return nil }
        let start = calendar.date(byAdding: .minute, value: startMinute, to: day)!
        let endDay = daily.wraps ? calendar.date(byAdding: .day, value: 1, to: day)! : day
        return DateInterval(start: start, end: calendar.date(byAdding: .minute, value: endMinute, to: endDay)!)
    }

    /// "Tue–Fri 15:30–16:45".
    public func text(calendar: Calendar = .current) -> String {
        "\(Self.days(weekdays, calendar: calendar)) \(RuleCondition.clock(startMinute))–\(RuleCondition.clock(endMinute))"
    }

    /// "Every day", "Mon–Fri", "Fri–Sun" or "Tue Thu": Monday first, as a week reads, with three or more days in a row
    /// as a range.
    public static func days(_ weekdays: Set<Int>, calendar: Calendar = .current) -> String {
        if weekdays.isEmpty || weekdays.count == 7 { return "Every day" }
        let order = [2, 3, 4, 5, 6, 7, 1]
        var runs: [[Int]] = []
        for weekday in order where weekdays.contains(weekday) {
            if let last = runs.last?.last, order.firstIndex(of: last)! + 1 == order.firstIndex(of: weekday)! {
                runs[runs.count - 1].append(weekday)
            } else {
                runs.append([weekday])
            }
        }
        let name = { (weekday: Int) in calendar.shortWeekdaySymbols[weekday - 1] }
        return runs.map { run in
            run.count >= 3 ? "\(name(run.first!))–\(name(run.last!))" : run.map(name).joined(separator: " ")
        }.joined(separator: " ")
    }
}

/// Where a mode applies: inside a family place's fence, or within some miles of the place.
public struct ModeGeofence: Codable, Sendable, Hashable {
    public static let metersPerMile = 1609.344
    /// The choices for "within": up to 50 miles.
    public static let mileChoices: [Double] = [0.5, 1, 2, 5, 10, 25, 50]

    public var place: UUID
    /// Nil: inside the place's own fence.
    public var miles: Double?

    public init(place: UUID, miles: Double? = nil) {
        self.place = place
        self.miles = miles
    }

    /// Whether the phone is where the mode applies; nil when that can't be told: where the phone is isn't known, or the
    /// place was removed.
    public func contains(_ location: KnownLocation?, places: [Place]) -> Bool? {
        guard let target = places.first(where: { $0.id == place }), let location else { return nil }
        guard let miles else {
            if location.place == place { return true }
            guard let latitude = location.latitude, let longitude = location.longitude else { return false }
            return target.contains(latitude: latitude, longitude: longitude)
        }
        guard let latitude = location.latitude, let longitude = location.longitude else { return nil }
        return Place.distance(target.latitude, target.longitude, latitude, longitude) <= miles * Self.metersPerMile
    }

    /// "at Rec Center" or "within 2 mi of Home"; `name` names the place.
    public func text(name: String) -> String {
        guard let miles else { return "at \(name)" }
        return "within \(Self.miles(miles)) of \(name)"
    }

    /// "½ mi", "2 mi".
    public static func miles(_ miles: Double) -> String {
        miles == 0.5 ? "½ mi" : miles == miles.rounded() ? "\(Int(miles)) mi" : String(format: "%.1f mi", miles)
    }
}

/// A mode at one of its scheduled times.
public struct ScheduledMode: Sendable, Hashable {
    public var mode: ScheduleMode
    public var start: Date
    public var end: Date

    public init(mode: ScheduleMode, start: Date, end: Date) {
        self.mode = mode
        self.start = start
        self.end = end
    }
}

/// The mode in effect now (`Schedule.now`), and the modes scheduled now that aren't, because the phone is elsewhere.
public struct ModeNow: Sendable, Hashable {
    public struct Elsewhere: Sendable, Hashable {
        public var scheduled: ScheduledMode
        /// Where the phone is isn't known, so its geofence couldn't be checked.
        public var locationUnknown: Bool
    }

    /// Nil: the default mode (`Schedule.defaultModeName`).
    public var inEffect: ScheduledMode?
    /// Scheduled now, above the one in effect, but the phone isn't (or isn't known to be) where they apply.
    public var elsewhere: [Elsewhere] = []
    /// The schedule's `defaultPolicy`, for when no mode is in effect.
    public var defaultPolicy: UUID?

    public init(inEffect: ScheduledMode? = nil, elsewhere: [Elsewhere] = [], defaultPolicy: UUID? = nil) {
        self.inEffect = inEffect
        self.elsewhere = elsewhere
        self.defaultPolicy = defaultPolicy
    }

    public var name: String { inEffect?.mode.name ?? Schedule.defaultModeName }
    /// The family policy that applies now: the mode in effect's (nil for a mode without one), or outside every mode
    /// the default policy (nil when there's none).
    public var policy: UUID? { inEffect.map { $0.mode.policy } ?? defaultPolicy }
}

/// Where the kid's phone last was, for modes' geofences: a family place it's inside, and its coordinates (the
/// place's centre, or a visit's).
public struct KnownLocation: Sendable, Hashable {
    public var place: UUID?
    public var latitude: Double?
    public var longitude: Double?
    /// When the phone was last known to be there: now while it still is.
    public var at: Date

    public init(place: UUID? = nil, latitude: Double? = nil, longitude: Double? = nil, at: Date) {
        self.place = place
        self.latitude = latitude
        self.longitude = longitude
        self.at = at
    }

    /// A stay that ended this recently still says where the phone is: iOS reports leaving a visit 1–5 minutes late,
    /// and the next stay only once the phone stops again.
    public static let recent: TimeInterval = 10 * 60

    /// Where the phone is at `now`, from its geofence crossings and visits (`PlaceStays`): the latest stay, if it's still
    /// going or ended within `recent`. Nil when the phone is on the move or said nothing.
    public static func latest(events: [PlaceEvent], places: [Place], now: Date) -> KnownLocation? {
        let stays = PlaceStays.build(events, places: places, now: now)
        guard let stay = stays.last, stay.isOpen || now.timeIntervalSince(stay.end) <= recent else { return nil }
        let at = stay.isOpen ? now : stay.end
        switch stay.whereabouts {
        case let .place(id):
            let place = places.first { $0.id == id }
            return KnownLocation(place: id, latitude: place?.latitude, longitude: place?.longitude, at: at)
        case .elsewhere:
            // The visit the stay came from: the latest one with coordinates that overlaps it.
            let visit = PlaceStays.visits(events).last {
                $0.latitude != nil && $0.longitude != nil && $0.at <= stay.end && ($0.departure ?? now) >= stay.start
            }
            return KnownLocation(latitude: visit?.latitude, longitude: visit?.longitude, at: at)
        case .unknown:
            return nil
        }
    }
}
