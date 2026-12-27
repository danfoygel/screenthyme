import Foundation

// The synced record types (PLAN.md §4.4). Each maps 1:1 to a CloudKit record type in Shared/Sync.

public struct Kid: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var displayName: String
    public var colorIndex: Int
    public var deviceName: String
    /// Fake kids created by single-phone test mode or the replay tool (PLAN.md §7.1).
    public var isTest: Bool

    public init(id: UUID = UUID(), displayName: String, colorIndex: Int = 0, deviceName: String = "", isTest: Bool = false) {
        self.id = id
        self.displayName = displayName
        self.colorIndex = colorIndex
        self.deviceName = deviceName
        self.isTest = isTest
    }
}

public enum ItemKind: String, Codable, Sendable, CaseIterable {
    case app, domain
    /// One of Apple's activity categories ("Social"), a target for limits and Always Allowed.
    case category

    public var title: String {
        switch self {
        case .app: "App"
        case .domain: "Website"
        case .category: "Category"
        }
    }
}

/// An app, website or category seen in Apple's activity data on a kid's phone (discovered automatically), or chosen in
/// the app scan there (`isScanned`: a token, no bundle ID).
public struct TrackedItem: Codable, Sendable, Hashable, Identifiable {
    /// Derived from kid and `identifier` (see `TrackedItem.id(kid:kind:identifier:)`), so every device agrees.
    public var id: UUID
    public var kidID: UUID
    public var kind: ItemKind
    /// Bundle ID ("com.burbn.instagram"), domain ("www.youtube.com") or category name ("Social").
    public var identifier: String
    /// Apple's display name, when the data includes one.
    public var name: String?
    /// JSON-encoded ApplicationToken / WebDomainToken / ActivityCategoryToken, for `Label` (icon and name) on parent
    /// phones and for shields on the kid's phone.
    public var tokenData: Data?
    /// For apps and websites: the identifier of their category item, so category limits count them.
    public var category: String?
    public var nickname: String?
    public var firstSeen: Date
    /// For a scanned item: the item from Apple's data for the same app, learned from Apple's lists (`FamilyInventory`, `TokenMatching`). One
    /// that lost its token (a later scan gave its app a new one) keeps it, to say what it was.
    public var match: UUID?

    public init(kidID: UUID, kind: ItemKind, identifier: String, name: String? = nil, tokenData: Data? = nil,
                category: String? = nil, nickname: String? = nil, firstSeen: Date) {
        self.id = Self.id(kid: kidID, kind: kind, identifier: identifier)
        self.kidID = kidID
        self.kind = kind
        self.identifier = identifier
        self.name = name
        self.tokenData = tokenData
        self.category = category
        self.nickname = nickname
        self.firstSeen = firstSeen
    }

    /// Identifier prefix of items from the app scan on the kid's phone (`FamilyActivityPicker`), which gives a token
    /// but no bundle ID or name; the rest of the identifier is a hash of the token.
    public static let scannedPrefix = "token:"

    /// From the app scan: has a token for shields, but no usage in Apple's data (that has bundle IDs, no tokens).
    public var isScanned: Bool { identifier.hasPrefix(Self.scannedPrefix) }

    /// One of iOS's sheets over another app (`BuiltInApps.isOverlay`), whose time that app's already holds.
    public var isOverlay: Bool { kind == .app && BuiltInApps.isOverlay(identifier) }

    /// The match of a scanned item that still has its token: only those stand for their app. Others are left over from
    /// an earlier scan (`Policy.followingNewTokens`).
    public var liveMatch: UUID? { isScanned && tokenData != nil ? match : nil }

    /// How many apps, websites and categories a kid's phone has reported, each once: only the items from Apple's data
    /// count. A scanned item is the other half of its match, and one with no token is left over from an earlier scan.
    public static func seenCounts(_ items: some Sequence<TrackedItem>) -> [ItemKind: Int] {
        var counts: [ItemKind: Int] = [:]
        for item in items where !item.isScanned { counts[item.kind, default: 0] += 1 }
        return counts
    }

    /// `seenCounts` in words, for the parent's "Seen" row: "12 apps · 3 sites · 1 category", leaving out kinds with
    /// none.
    public static func seenSummary(_ items: some Sequence<TrackedItem>) -> String {
        let counts = seenCounts(items)
        let parts = ItemKind.allCases.compactMap { kind -> String? in
            guard let count = counts[kind], count > 0 else { return nil }
            let noun = switch kind {
            case .app: count == 1 ? "app" : "apps"
            case .domain: count == 1 ? "site" : "sites"
            case .category: count == 1 ? "category" : "categories"
            }
            return "\(count) \(noun)"
        }
        return parts.isEmpty ? "none yet" : parts.joined(separator: " · ")
    }

    public static func id(kid: UUID, kind: ItemKind, identifier: String) -> UUID {
        Replay.stableUUID("item", kid.uuidString, kind.rawValue, identifier)
    }

    /// Nickname, Apple's name, or a readable form of the identifier ("com.burbn.instagram" → "instagram",
    /// "ai.perplexity.app" → "perplexity").
    public var displayName: String {
        if let nickname { return nickname }
        if let name { return name }
        if isScanned { return kind.title }
        switch kind {
        case .app: return BuiltInApps.names[identifier] ?? Self.bundleIDName(identifier)
        case .domain: return identifier.hasPrefix("www.") ? String(identifier.dropFirst(4)) : identifier
        case .category: return identifier
        }
    }

    /// Last parts of bundle IDs that name the platform, not the app ("ai.perplexity.app", "com.spotify.client").
    static let genericBundleIDParts: Set<String> = ["app", "ios", "iosapp", "iphone", "ipad", "mobile", "client"]

    /// The bundle ID's last part that isn't generic, or its last part if every part is.
    static func bundleIDName(_ identifier: String) -> String {
        let parts = identifier.split(separator: ".").map(String.init)
        return parts.last { !genericBundleIDParts.contains($0.lowercased()) } ?? parts.last ?? identifier
    }

    /// A website's address, to open in Safari: nil for apps and categories, and for an identifier that isn't a bare
    /// host name.
    public var webURL: URL? {
        guard kind == .domain, !identifier.isEmpty,
              identifier.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" }) else { return nil }
        return URL(string: "https://\(identifier)")
    }
}

/// One monitoring registration (start, re-register, midnight). Heartbeats compare its activities with iOS's.
public struct LadderEpoch: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var kidID: UUID
    public var startedAt: Date
    public var activityNames: [String]

    public init(id: UUID = UUID(), kidID: UUID, startedAt: Date, activityNames: [String]) {
        self.id = id
        self.kidID = kidID
        self.startedAt = startedAt
        self.activityNames = activityNames
    }
}

/// "Item was used `seconds` seconds between `start` and `end`": the difference between two of Apple's activity
/// fetches, within one hour segment. A day's samples for an item add up to Apple's exact total.
public struct UsageSample: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var kidID: UUID
    public var itemID: UUID
    public var day: DayKey
    public var start: Date
    public var end: Date
    public var seconds: Double
    /// When the fetch that found this use ran. Nil on samples saved before it was recorded; `end` is then the fetch
    /// time, unless the use fell in an earlier hour.
    public var reportedAt: Date?

    public init(id: UUID, kidID: UUID, itemID: UUID, day: DayKey, start: Date, end: Date, seconds: Double,
                reportedAt: Date? = nil) {
        self.id = id
        self.kidID = kidID
        self.itemID = itemID
        self.day = day
        self.start = start
        self.end = end
        self.seconds = seconds
        self.reportedAt = reportedAt
    }
}

/// A total-use threshold crossing: "the phone reached `minute` minutes of use today at `firedAt`". Minute 0 marks a
/// tracking start. `itemID` is only set on records from the old per-app ladders, which are ignored.
public struct UsageFire: Codable, Sendable, Hashable, Identifiable {
    /// Equal to the journal entry's id, so uploads are idempotent.
    public var id: UUID
    public var kidID: UUID
    public var itemID: UUID?
    public var minute: Int
    public var firedAt: Date
    public var day: DayKey
    public var epochID: UUID?

    public init(id: UUID, kidID: UUID, itemID: UUID?, minute: Int, firedAt: Date, day: DayKey, epochID: UUID?) {
        self.id = id
        self.kidID = kidID
        self.itemID = itemID
        self.minute = minute
        self.firedAt = firedAt
        self.day = day
        self.epochID = epochID
    }

    public var isTotal: Bool { itemID == nil }
}

public enum HeartbeatSource: String, Codable, Sendable {
    /// `fire`: with an upload, the extension's at a wake or one the app makes for no other reason here. A new case would
    /// make the whole heartbeat unreadable to parents' phones on builds that don't know it.
    case fire, backgroundRefresh, ping, launch, manual
    /// Sent to a parent phone nearby, over the local link (PLAN.md §17).
    case nearby
}

/// A kid phone's status, and the sign that it's alive: the one record parents' phones read either from. One per kid,
/// overwritten. Every upload carries one, the monitor extension's too, which copies what only the app can read from the
/// app's last (`copyAppFields`).
public struct Heartbeat: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var kidID: UUID
    public var at: Date
    public var source: HeartbeatSource
    /// "approved", "denied", "notDetermined". Only the app can tell: `authorizationStatus` is unreliable in the extension.
    public var authStatus: String
    /// Every DeviceActivity activity registered on the phone.
    public var activeActivities: [String]
    /// The ones that should be: the wake alarm's and (from newer builds) the Enforcer's (`ScheduleStatus`).
    public var expectedActivities: [String]
    public var appVersion: String
    public var backlogCount: Int
    public var lastFireAt: Date?
    /// The phone's charge, 0–1, when the heartbeat was sent; nil if iOS didn't say.
    public var batteryLevel: Double?
    /// Switches in Settings the kid can turn off for ScreenThyme and the app can't lock (`DevicePermission`); nil from
    /// older builds, and when the phone couldn't tell (CoreTelephony hadn't said, iCloud was busy, the nearby link
    /// hadn't run yet).
    public var backgroundRefresh: PermissionState?
    public var cellularData: PermissionState?
    public var bluetooth: PermissionState?
    /// As the nearby link last found it: iOS says only when the link tries, while the app is open.
    public var localNetwork: PermissionState?
    public var iCloud: PermissionState?
    /// Always and Precise Location, while the location test watches places (PLAN.md §19); nil when it doesn't.
    public var location: PermissionState?
    /// For limit warnings (`LimitWarning`), while some limit has them; nil when none does.
    public var notifications: PermissionState?
    public var lowPowerMode: Bool?
    /// When the phone last matched scanned apps to Apple's data, from Apple's lists (`FamilyInventory`): parents tell
    /// apps not installed from those that turned up since (`TokenMatching.unmatched`). Nil before the first import, and
    /// from older builds.
    public var lastTokenPairing: Date?
    /// The last time a parent's phone unlocked this phone's parent controls (`ParentUnlock`), so the other parent
    /// sees it. Nil before the first, and from older builds.
    public var lastParentUnlock: ParentUnlock?
    /// How many of the family's places the phone has from Wife360 (PLAN.md §19): a parent's phone moves the kid's
    /// schedule to Wife360's places only once it has them. Nil before the first fetch worked, and from older builds.
    public var wife360Places: Int?
    /// The phone's last fetch of Wife360's places, and since when it has had none: parents are told when that lasts
    /// (`HealthIssue.noWife360Places`). Nil before the phone first asked, and from older builds, which is how a phone
    /// whose `wife360Places` is nil because its build is too old to say is told from one that has none.
    public var wife360Fetch: Wife360FetchReport?
    /// When the app read what only it can (`copyAppFields`): `at` for its own heartbeats, its last one's for the
    /// extension's. Nil from older builds, whose uploads carried no heartbeat (`isWithEveryUpload`).
    public var appAt: Date?
    /// What the phone has taken in, for `PolicyDelivery`. Nil from older builds, which send it only as a record of its
    /// own.
    public var receipt: PolicyReceipt?

    public init(id: UUID = UUID(), kidID: UUID, at: Date, source: HeartbeatSource, authStatus: String,
                activeActivities: [String], expectedActivities: [String], appVersion: String,
                backlogCount: Int, lastFireAt: Date?, batteryLevel: Double? = nil,
                backgroundRefresh: PermissionState? = nil, cellularData: PermissionState? = nil,
                bluetooth: PermissionState? = nil, localNetwork: PermissionState? = nil, iCloud: PermissionState? = nil,
                location: PermissionState? = nil, notifications: PermissionState? = nil, lowPowerMode: Bool? = nil,
                lastTokenPairing: Date? = nil, lastParentUnlock: ParentUnlock? = nil, wife360Places: Int? = nil,
                wife360Fetch: Wife360FetchReport? = nil, appAt: Date? = nil, receipt: PolicyReceipt? = nil) {
        self.id = id
        self.kidID = kidID
        self.at = at
        self.source = source
        self.authStatus = authStatus
        self.activeActivities = activeActivities
        self.expectedActivities = expectedActivities
        self.appVersion = appVersion
        self.backlogCount = backlogCount
        self.lastFireAt = lastFireAt
        self.batteryLevel = batteryLevel
        self.backgroundRefresh = backgroundRefresh
        self.cellularData = cellularData
        self.bluetooth = bluetooth
        self.localNetwork = localNetwork
        self.iCloud = iCloud
        self.location = location
        self.notifications = notifications
        self.lowPowerMode = lowPowerMode
        self.lastTokenPairing = lastTokenPairing
        self.lastParentUnlock = lastParentUnlock
        self.wife360Places = wife360Places
        self.wife360Fetch = wife360Fetch
        self.appAt = appAt
        self.receipt = receipt
    }

    /// The phone's build sends a heartbeat with every upload, so this one alone says when it was last heard from and its
    /// battery. False from older builds, whose use and energy reports came without one.
    public var isWithEveryUpload: Bool { appAt != nil }

    /// For a heartbeat the extension makes: takes what only the app can read (the Screen Time access, the Settings
    /// switches and what the app keeps for itself) from `app`, the app's own last heartbeat.
    public mutating func copyAppFields(from app: Heartbeat) {
        authStatus = app.authStatus
        // In Low Power Mode iOS says it's off whatever the switch says, and that mode may have ended since: without
        // `lowPowerMode` beside it, "off" would alert parents to a switch nobody touched.
        backgroundRefresh = app.lowPowerMode == true && app.backgroundRefresh == .denied ? nil : app.backgroundRefresh
        cellularData = app.cellularData
        bluetooth = app.bluetooth
        localNetwork = app.localNetwork
        iCloud = app.iCloud
        location = app.location
        notifications = app.notifications
        lastParentUnlock = app.lastParentUnlock
        wife360Fetch = app.wife360Fetch
        appAt = app.appAt ?? app.at
    }
}

/// The kid phone's heartbeats, shared by the app and the extension (App Group `heartbeat.json`, under a lock).
public struct HeartbeatFile: Codable, Sendable {
    /// The app's last own one, sent or not, for the extension's to copy from (`Heartbeat.copyAppFields`).
    public var app: Heartbeat?
    /// When iCloud last got one, from either.
    public var sentAt: Date?

    /// How long the phone may go without sending one while something keeps waking it with nothing else to upload
    /// (`isDue`). Each save wakes the family's other phones with a push, kids' too, so an answer to every push would have
    /// two kids' phones waking each other without end.
    public static let interval: TimeInterval = 15 * 60

    public init(app: Heartbeat? = nil, sentAt: Date? = nil) {
        self.app = app
        self.sentAt = sentAt
    }

    /// How many of `samples`, about to go up right behind a heartbeat, it should say wait (`Heartbeat.backlogCount`): the
    /// ones an earlier upload left behind. The latest minute's own always go this way, and would never read 0.
    public func leftBehind(_ samples: [UsageSample]) -> Int {
        guard let sentAt else { return samples.count }
        return samples.filter { ($0.reportedAt ?? $0.end) < sentAt }.count
    }

    /// Whether an upload with nothing else to send sends a heartbeat. Also when the clock was set back since the last.
    public func isDue(now: Date) -> Bool {
        guard let sentAt else { return true }
        return !(0..<Self.interval).contains(now.timeIntervalSince(sentAt))
    }
}

/// A permission as the kid's app last saw it.
public enum PermissionState: String, Codable, Sendable, Hashable {
    case allowed, denied, notAsked
}

public struct AlertRecord: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var kidID: UUID
    public var ruleID: UUID?
    public var itemID: UUID?
    public var at: Date
    public var title: String
    public var body: String

    public init(id: UUID = UUID(), kidID: UUID, ruleID: UUID?, itemID: UUID?, at: Date, title: String, body: String) {
        self.id = id
        self.kidID = kidID
        self.ruleID = ruleID
        self.itemID = itemID
        self.at = at
        self.title = title
        self.body = body
    }

    /// The title without a leading ⚠️, for lists that mark the alert in their own way (a self-approval's caption).
    /// The title itself keeps it, since it's also the push notification's.
    public var listTitle: String {
        var scalars = Substring(title).unicodeScalars
        guard scalars.first == "\u{26A0}" else { return title }
        scalars.removeFirst()
        if scalars.first == "\u{FE0F}" { scalars.removeFirst() }
        return String(String.UnicodeScalarView(scalars).drop { $0 == " " })
    }

    /// Where the body names this app or website, the first of `names` found (as `namesItem` finds it) in the app's own
    /// words, before the kid's quoted note or reason: the part a list can make a link. Nil when it names none of them.
    public func rangeNaming(_ names: [String]) -> Range<String.Index>? {
        names.lazy.compactMap { wholeRange(of: $0) }.first
    }

    /// Whether the body already names this app or website, so a list needn't show its name again. Only the app's own
    /// words count, before the kid's quoted note or reason (“…”), and only the whole name: "X" isn't in "exam".
    /// Case, spaces and punctuation inside the name don't matter: "DigiKey" is named by "Digi-Key", since Apple's
    /// lists and the alert can spell one app differently.
    public func namesItem(_ name: String) -> Bool {
        wholeRange(of: name) != nil
    }

    /// The first place the body's own words (before the kid's quoted note or reason) hold `name` as whole words: not
    /// inside a longer word ("art" isn't in "Started"). Case, spaces and punctuation inside the name don't matter, so
    /// "DigiKey" is found as "Digi-Key"; the range covers the body's own spelling.
    private func wholeRange(of name: String) -> Range<String.Index>? {
        let wanted = name.filter { $0.isLetter || $0.isNumber }.map { String($0).lowercased() }
        guard !wanted.isEmpty else { return nil }
        let own = body.prefix { $0 != "\u{201C}" }
        let at = Array(own.indices)
        func isWord(_ offset: Int) -> Bool { at.indices.contains(offset) && (own[at[offset]].isLetter || own[at[offset]].isNumber) }
        // The body's letters and digits, each with its offset and whether a word starts before it and ends after it.
        var letters: [(char: String, offset: Int, starts: Bool, ends: Bool)] = []
        for offset in at.indices where isWord(offset) {
            letters.append((String(own[at[offset]]).lowercased(), offset, !isWord(offset - 1), !isWord(offset + 1)))
        }
        guard letters.count >= wanted.count else { return nil }
        for start in 0...(letters.count - wanted.count) where letters[start].starts {
            let end = start + wanted.count - 1
            if letters[end].ends && zip(letters[start...end], wanted).allSatisfy({ $0.char == $1 }) {
                return at[letters[start].offset]..<own.index(after: at[letters[end].offset])
            }
        }
        return nil
    }
}

/// A parent-initiated liveness check; the kid device answers with a `Heartbeat`.
public struct Ping: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var kidID: UUID
    public var at: Date
    public var from: String

    public init(id: UUID = UUID(), kidID: UUID, at: Date, from: String) {
        self.id = id
        self.kidID = kidID
        self.at = at
        self.from = from
    }
}

/// What one of our processes used in a day, from the kernel's per-process counters.
public struct EnergyUsage: Codable, Sendable, Hashable {
    public var energyNanojoules: UInt64 = 0
    public var cpuNanoseconds: UInt64 = 0
    /// CPU wake-ups from idle and interrupts, as the kernel counts them for our process.
    public var wakeups: UInt64 = 0
    /// Extension callbacks (threshold fires, interval starts and ends).
    public var callbacks = 0
    /// Processes iOS started for us.
    public var launches = 0

    public init() {}

    public var joules: Double { Double(energyNanojoules) / 1e9 }
    public var milliwattHours: Double { joules / 3.6 }
    public var cpuSeconds: Double { Double(cpuNanoseconds) / 1e9 }

    mutating func add(_ delta: EnergyCounters) {
        energyNanojoules += delta.energyNanojoules
        cpuNanoseconds += delta.cpuNanoseconds
        wakeups += delta.wakeups
    }

    public static func + (lhs: EnergyUsage, rhs: EnergyUsage) -> EnergyUsage {
        var sum = lhs
        sum.energyNanojoules += rhs.energyNanojoules
        sum.cpuNanoseconds += rhs.cpuNanoseconds
        sum.wakeups += rhs.wakeups
        sum.callbacks += rhs.callbacks
        sum.launches += rhs.launches
        return sum
    }
}

/// Energy our own code used on a kid's phone in one day. It leaves out work iOS does for us in its own processes:
/// Screen Time's usage tracking, and CloudKit's network transfers (made by the system's sync daemon).
public struct EnergyReport: Codable, Sendable, Hashable, Identifiable {
    /// One record per kid per day, overwritten as the day goes on.
    public var id: UUID
    public var kidID: UUID
    public var day: DayKey
    public var updatedAt: Date
    /// `hw.machine`, e.g. "iPhone14,6".
    public var deviceModel: String
    public var monitor: EnergyUsage
    public var app: EnergyUsage
    /// The phone's charge, 0–1, at `updatedAt`, from older builds only: heartbeats carry it now (`BatteryReading`).
    public var batteryLevel: Double?

    public init(kidID: UUID, day: DayKey, updatedAt: Date, deviceModel: String, monitor: EnergyUsage, app: EnergyUsage) {
        self.id = Replay.stableUUID("energy", kidID.uuidString, day.description)
        self.kidID = kidID
        self.day = day
        self.updatedAt = updatedAt
        self.deviceModel = deviceModel
        self.monitor = monitor
        self.app = app
    }

    public var total: EnergyUsage { monitor + app }

    /// Share of a full charge, for phones whose battery capacity we know.
    public var batteryFraction: Double? {
        BatteryCapacity.wattHours[deviceModel].map { total.joules / ($0 * 3600) }
    }
}

/// A kid phone's charge as parents last heard it, from its heartbeat.
public struct BatteryReading: Sendable, Hashable {
    public var level: Double
    public var at: Date

    public init(level: Double, at: Date) {
        self.level = level
        self.at = at
    }

    /// The heartbeat's. A phone on an older build also sent it in its energy reports, between heartbeats: then the newer.
    public static func latest(heartbeat: Heartbeat?, reports: [EnergyReport]) -> BatteryReading? {
        let fromHeartbeat = heartbeat.flatMap { beat in beat.batteryLevel.map { BatteryReading(level: $0, at: beat.at) } }
        if heartbeat?.isWithEveryUpload == true { return fromHeartbeat }
        let fromReports = reports.compactMap { report in report.batteryLevel.map { BatteryReading(level: $0, at: report.updatedAt) } }
        return ([fromHeartbeat].compactMap { $0 } + fromReports).max { $0.at < $1.at }
    }

    /// Recent enough to show without its age; a phone left idle sends nothing.
    public func isRecent(now: Date, within: TimeInterval = 2 * 3600) -> Bool {
        now.timeIntervalSince(at) < within
    }

    public var isLow: Bool { level <= 0.2 }
}

public enum BatteryCapacity {
    /// Rated capacity in watt-hours by model identifier (`hw.machine`), for iPhones that run iOS 26.4+; unknown models
    /// show energy alone. From the rated capacity printed on the cell (regulatory filings and EU energy labels, or
    /// teardowns where Apple published none); where a model comes with and without a SIM tray, the eSIM-only (US) one.
    public static let wattHours: [String: Double] = [
        "iPhone12,1": 11.91,  // iPhone 11: 3,110 mAh at 3.83 V
        "iPhone12,3": 11.67,  // iPhone 11 Pro: 3,046 mAh at 3.83 V
        "iPhone12,5": 15.04,  // iPhone 11 Pro Max: 3,969 mAh at 3.79 V
        "iPhone12,8": 6.96,   // iPhone SE (2nd generation): 1,821 mAh at 3.82 V
        "iPhone13,1": 8.57,   // iPhone 12 mini: 2,227 mAh at 3.85 V
        "iPhone13,2": 10.78,  // iPhone 12: 2,815 mAh at 3.83 V
        "iPhone13,3": 10.78,  // iPhone 12 Pro: 2,815 mAh at 3.83 V
        "iPhone13,4": 14.13,  // iPhone 12 Pro Max: 3,687 mAh at 3.83 V
        "iPhone14,2": 11.97,  // iPhone 13 Pro: 3,095 mAh at 3.87 V
        "iPhone14,3": 16.75,  // iPhone 13 Pro Max: 4,352 mAh at 3.85 V
        "iPhone14,4": 9.34,   // iPhone 13 mini: 2,406 mAh at 3.88 V
        "iPhone14,5": 12.41,  // iPhone 13: 3,227 mAh at 3.85 V
        "iPhone14,6": 7.82,   // iPhone SE (3rd generation): 2,018 mAh at 3.88 V
        "iPhone14,7": 12.68,  // iPhone 14: 3,279 mAh at 3.87 V
        "iPhone14,8": 16.68,  // iPhone 14 Plus: 4,325 mAh at 3.86 V
        "iPhone15,2": 12.38,  // iPhone 14 Pro: 3,200 mAh at 3.87 V
        "iPhone15,3": 16.68,  // iPhone 14 Pro Max: 4,323 mAh at 3.86 V
        "iPhone15,4": 12.98,  // iPhone 15: 3,349 mAh at 3.88 V
        "iPhone15,5": 16.95,  // iPhone 15 Plus: 4,383 mAh at 3.87 V
        "iPhone16,1": 12.70,  // iPhone 15 Pro: 3,274 mAh at 3.88 V
        "iPhone16,2": 17.11,  // iPhone 15 Pro Max: 4,422 mAh at 3.87 V
        "iPhone17,1": 13.94,  // iPhone 16 Pro: 3,582 mAh at 3.89 V
        "iPhone17,2": 18.17,  // iPhone 16 Pro Max: 4,685 mAh at 3.88 V
        "iPhone17,3": 13.85,  // iPhone 16: 3,561 mAh at 3.89 V
        "iPhone17,4": 18.09,  // iPhone 16 Plus: 4,674 mAh at 3.87 V
        "iPhone17,5": 15.50,  // iPhone 16e: 4,005 mAh at 3.87 V
        "iPhone18,1": 16.56,  // iPhone 17 Pro: 4,252 mAh at 3.89 V (3,988 mAh with a SIM tray)
        "iPhone18,2": 19.77,  // iPhone 17 Pro Max: 5,088 mAh at 3.89 V (4,823 mAh with a SIM tray)
        "iPhone18,3": 14.35,  // iPhone 17: 3,692 mAh at 3.89 V
        "iPhone18,4": 12.26,  // iPhone Air: 3,149 mAh at 3.89 V
        "iPhone18,5": 15.56,  // iPhone 17e: 4,005 mAh at 3.89 V
    ]
}
