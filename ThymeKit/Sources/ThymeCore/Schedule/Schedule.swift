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
    /// A favorite family policy a parent applied for a while in place of the schedule (PLAN.md "Overrides"); it stays
    /// here after it ends, doing nothing, until a parent applies or ends another.
    public var override: PolicyOverride?

    /// What a kid is in when no mode is.
    public static let defaultModeName = "Default"

    public init(modes: [ScheduleMode] = [], defaultPolicy: UUID? = nil, override: PolicyOverride? = nil) {
        self.modes = modes
        self.defaultPolicy = defaultPolicy
        self.override = override
    }

    /// Schedules saved before a field existed still load.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        modes = try container.decodeIfPresent([ScheduleMode].self, forKey: .modes) ?? []
        defaultPolicy = try container.decodeIfPresent(UUID.self, forKey: .defaultPolicy)
        self.override = try? container.decodeIfPresent(PolicyOverride.self, forKey: .override)
    }

    /// The mode with `id`.
    public func mode(_ id: UUID) -> ScheduleMode? { modes.first { $0.id == id } }

    /// The family policies the schedule uses: Default's, every mode's and an override's, so a mode starting finds its
    /// policy on the kid's phone without the internet.
    public var familyPolicyIDs: Set<UUID> {
        Set(modes.compactMap(\.policy) + [defaultPolicy, override?.policy].compactMap { $0 })
    }

    /// Whether reaching or leaving a place can change what's enforced: a mode has a geofence, and a family policy the
    /// schedule uses enforces something.
    public func switchesByPlace(policies: [UUID: FamilyPolicy]) -> Bool {
        modes.contains { $0.geofence != nil }
            && familyPolicyIDs.contains { policies[$0].map { !$0.isDeleted && $0.enforcesAnything } == true }
    }

    /// The override, while it's in effect at `date`.
    public func override(at date: Date) -> PolicyOverride? {
        override.flatMap { $0.isInEffect(at: date) ? $0 : nil }
    }

    /// The override, while it's in effect at `date` and its family policy is one `policies` has, not deleted: a
    /// deleted policy, or one this phone hasn't got yet, leaves the kid on the schedule rather than on no policy.
    public func override(at date: Date, policies: [UUID: FamilyPolicy]) -> PolicyOverride? {
        override(at: date).flatMap { policies[$0.policy].map(\.isDeleted) == false ? $0 : nil }
    }

    /// `now(at:location:places:)`, leaving out an override whose family policy `policies` lacks or has deleted
    /// (`override(at:policies:)`): what the kid's phone enforces, and what parents' phones say it does.
    public func now(at date: Date, location: KnownLocation?, places: [Place], policies: [UUID: FamilyPolicy],
                    calendar: Calendar = .current) -> ModeNow {
        var schedule = self
        if schedule.override(at: date) != nil, override(at: date, policies: policies) == nil { schedule.override = nil }
        return schedule.now(at: date, location: location, places: places, calendar: calendar)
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
    /// geofence, if it has one, holds the phone. The others scheduled then say why they aren't. While an override is in
    /// effect, it is, and no mode.
    public func now(at date: Date, location: KnownLocation?, places: [Place], calendar: Calendar = .current) -> ModeNow {
        var result = ModeNow(defaultPolicy: defaultPolicy)
        if let override = override(at: date) {
            result.override = override
            return result
        }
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
    /// themselves. Nil when nothing is scheduled until the end of tomorrow. During an override, its end (nil for none).
    public func nextChange(after date: Date, now: ModeNow, calendar: Calendar = .current) -> Date? {
        if let override = now.override { return override.end.flatMap { $0 > date ? $0 : nil } }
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

    /// Nil: the default mode (`Schedule.defaultModeName`), or an override.
    public var inEffect: ScheduledMode?
    /// Scheduled now, above the one in effect, but the phone isn't (or isn't known to be) where they apply.
    public var elsewhere: [Elsewhere] = []
    /// The schedule's `defaultPolicy`, for when no mode is in effect.
    public var defaultPolicy: UUID?
    /// A parent's override, in place of every mode and Default.
    public var override: PolicyOverride?

    public init(inEffect: ScheduledMode? = nil, elsewhere: [Elsewhere] = [], defaultPolicy: UUID? = nil,
                override: PolicyOverride? = nil) {
        self.inEffect = inEffect
        self.elsewhere = elsewhere
        self.defaultPolicy = defaultPolicy
        self.override = override
    }

    /// The mode's name, the override's policy's, or Default.
    public var name: String { override?.name ?? inEffect?.mode.name ?? Schedule.defaultModeName }
    /// The family policy that applies now: an override's, the mode in effect's (nil for a mode without one), or outside
    /// every mode the default policy (nil when there's none).
    public var policy: UUID? { override?.policy ?? inEffect.map { $0.mode.policy } ?? defaultPolicy }
}

/// A favorite family policy (`FamilyPolicy.isFavorite`) a parent applied to a kid for a while, in place of the
/// schedule (PLAN.md "Overrides"): from when it was applied for some time, until a time, or until a parent ends it. In
/// the kid's policy (`Schedule.override`), so it syncs and keeps history with it, and the kid's phone ends it by itself
/// at `end`, offline too.
public struct PolicyOverride: Codable, Sendable, Hashable {
    /// The family policy (`FamilyPolicy.id`).
    public var policy: UUID
    /// The policy's name when it was applied, for the kid's phone and the block page.
    public var name: String
    public var start: Date
    /// Nil: until a parent ends it.
    public var end: Date?
    /// The parent who applied it, or last changed its end.
    public var by: String

    public init(policy: UUID, name: String, start: Date, end: Date?, by: String) {
        self.policy = policy
        self.name = name
        self.start = start
        self.end = end
        self.by = by
    }

    /// Until its end, from whenever it was applied: the kid's phone's clock may be a little behind the parent's.
    public func isInEffect(at date: Date) -> Bool {
        end.map { date < $0 } ?? true
    }

    /// "until 20:00", "until Sat 9:00" (not today), or "until a parent ends it".
    public func untilText(now: Date, calendar: Calendar = .current) -> String {
        guard let end else { return "until a parent ends it" }
        return "until \(Self.time(end, now: now, calendar: calendar))"
    }

    /// "20:00", or "Sat 9:00" when it's not on `now`'s day.
    static func time(_ date: Date, now: Date, calendar: Calendar) -> String {
        let minute = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        let clock = RuleCondition.clock(minute)
        guard !calendar.isDate(date, inSameDayAs: now) else { return clock }
        return "\(calendar.shortWeekdaySymbols[calendar.component(.weekday, from: date) - 1]) \(clock)"
    }

    /// How long a parent applies an override for.
    public enum Length: Sendable, Hashable {
        /// For some minutes from now.
        case minutes(Int)
        /// Until a time of day (minutes past midnight): today's, or tomorrow's when that's passed.
        case until(minuteOfDay: Int)
        /// Until a parent ends it.
        case indefinitely

        /// The choices for "For".
        public static let minuteChoices = [30, 60, 90, 120, 180, 240, 360, 480]

        /// When an override applied at `now` ends; nil for never.
        public func end(from now: Date, calendar: Calendar = .current) -> Date? {
            switch self {
            case let .minutes(minutes):
                return now.addingTimeInterval(Double(max(minutes, 1)) * 60)
            case let .until(minuteOfDay):
                let today = calendar.date(byAdding: .minute, value: minuteOfDay, to: calendar.startOfDay(for: now))!
                return today > now ? today : calendar.date(byAdding: .day, value: 1, to: today)!
            case .indefinitely:
                return nil
            }
        }

        /// "30 min", "1 h 30 min", "2 h".
        public static func minutesText(_ minutes: Int) -> String {
            let (hours, rest) = (minutes / 60, minutes % 60)
            if hours == 0 { return "\(rest) min" }
            return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
        }
    }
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

    /// When a place the phone has left stops counting, which can change the mode with no crossing to say so: just past
    /// `recent`. Nil while the phone is still there.
    public func lapses(now: Date) -> Date? {
        at < now ? at.addingTimeInterval(Self.recent + 1) : nil
    }

    /// Where the phone is at `now`, from its geofence crossings and visits (`PlaceStays`): the latest stay, if it's still
    /// going or ended within `recent`. Nil when the phone is on the move or said nothing.
    public static func latest(events: [PlaceEvent], places: [Place], now: Date) -> KnownLocation? {
        let stays = PlaceStays.build(events, places: places, now: now)
        guard let stay = stays.last, stay.isOpen || now.timeIntervalSince(stay.end) <= recent else { return nil }
        return KnownLocation(stay: stay, at: stay.isOpen ? now : stay.end, visits: PlaceStays.visits(events),
                             places: places, now: now)
    }

    /// Where a stay says the phone was, as of `at`: a place's centre, or for a stay elsewhere the coordinates of the
    /// visit it came from (`visits`, one event each: `PlaceStays.visits`). Nil for one while moving.
    init?(stay: PlaceStay, at: Date, visits: [PlaceEvent], places: [Place], now: Date) {
        switch stay.whereabouts {
        case let .place(id):
            let place = places.first { $0.id == id }
            self.init(place: id, latitude: place?.latitude, longitude: place?.longitude, at: at)
        case .elsewhere:
            // The visit the stay came from: the latest one with coordinates that overlaps it.
            let visit = visits.last {
                $0.latitude != nil && $0.longitude != nil && $0.at <= stay.end && ($0.departure ?? now) >= stay.start
            }
            self.init(latitude: visit?.latitude, longitude: visit?.longitude, at: at)
        case .unknown:
            return nil
        }
    }
}
