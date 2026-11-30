import Foundation

/// One parent's phone as it last told the family (PLAN.md §4.8): saved by that phone under its own id, so every save
/// overwrites the last, and shown on the other parent's Settings. Kids' phones never read it.
public struct ParentPhone: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    /// The parent's name from Settings; empty when they haven't set one.
    public var name: String
    /// `hw.machine`, e.g. "iPhone18,3".
    public var deviceModel: String
    public var appVersion: String
    /// When the phone saved this.
    public var at: Date
    /// The phone's charge, 0–1; nil if iOS didn't say.
    public var batteryLevel: Double?
    public var lowPowerMode: Bool?
    /// The phone's last family fetch that succeeded. It saves this only after one, so `at` says as much for others.
    public var lastSyncAt: Date?
    /// Changes made on the phone that wait for the internet (`PendingSaves`).
    public var pendingSaves: Int
    /// Kids whose phone was connected to it nearby (PLAN.md §17).
    public var nearbyKids: [UUID]
    /// Whether ScreenThyme may show alert banners on it.
    public var notifications: PermissionState?
    /// Saved in single-phone test mode.
    public var isTest: Bool
    /// Apple Intelligence is on, so it can write the family's app and website summaries (`AppSummaries.isWriter`).
    public var writesSummaries: Bool

    public init(id: UUID, name: String, deviceModel: String, appVersion: String, at: Date, batteryLevel: Double? = nil,
                lowPowerMode: Bool? = nil, lastSyncAt: Date? = nil, pendingSaves: Int = 0,
                nearbyKids: [UUID] = [], notifications: PermissionState? = nil, isTest: Bool = false,
                writesSummaries: Bool = false) {
        self.id = id
        self.name = name
        self.deviceModel = deviceModel
        self.appVersion = appVersion
        self.at = at
        self.batteryLevel = batteryLevel
        self.lowPowerMode = lowPowerMode
        self.lastSyncAt = lastSyncAt
        self.pendingSaves = pendingSaves
        self.nearbyKids = nearbyKids
        self.notifications = notifications
        self.isTest = isTest
        self.writesSummaries = writesSummaries
    }

    /// Fields added later still decode when missing.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        deviceModel = try container.decodeIfPresent(String.self, forKey: .deviceModel) ?? ""
        appVersion = try container.decodeIfPresent(String.self, forKey: .appVersion) ?? "?"
        at = try container.decode(Date.self, forKey: .at)
        batteryLevel = try container.decodeIfPresent(Double.self, forKey: .batteryLevel)
        lowPowerMode = try container.decodeIfPresent(Bool.self, forKey: .lowPowerMode)
        lastSyncAt = try container.decodeIfPresent(Date.self, forKey: .lastSyncAt)
        pendingSaves = try container.decodeIfPresent(Int.self, forKey: .pendingSaves) ?? 0
        nearbyKids = try container.decodeIfPresent([UUID].self, forKey: .nearbyKids) ?? []
        notifications = try container.decodeIfPresent(PermissionState.self, forKey: .notifications)
        isTest = try container.decodeIfPresent(Bool.self, forKey: .isTest) ?? false
        writesSummaries = try container.decodeIfPresent(Bool.self, forKey: .writesSummaries) ?? false
    }

    /// Its name, or "A parent" when none was set.
    public var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "A parent" : trimmed
    }

    public var battery: BatteryReading? { batteryLevel.map { BatteryReading(level: $0, at: at) } }

    /// A phone not heard from in this long is left off the list: likely an old install (each install has its own id)
    /// or a phone no longer used.
    public static let listedFor: TimeInterval = 14 * 24 * 3600

    /// The phones to list besides `thisPhone`, by name.
    public static func others(_ phones: some Collection<ParentPhone>, thisPhone: UUID, now: Date) -> [ParentPhone] {
        phones.filter { $0.id != thisPhone && now.timeIntervalSince($0.at) < listedFor }
            .sorted { ($0.displayName, $0.id.uuidString) < ($1.displayName, $1.id.uuidString) }
    }

    /// How often a phone saves its status when nothing shown has changed.
    public static let resaveInterval: TimeInterval = 10 * 60

    /// Whether this status is worth saving after `saved`, the last one saved: when something the other parent sees
    /// changed, or `resaveInterval` has passed. The sync time alone changes at every refresh, every 30 s while the app is
    /// open, so it waits for the interval; the battery counts in steps of 5 %.
    public func needsSave(after saved: ParentPhone?) -> Bool {
        guard let saved else { return true }
        if at.timeIntervalSince(saved.at) >= Self.resaveInterval { return true }
        func step(_ level: Double?) -> Int? { level.map { Int(($0 * 20).rounded(.down)) } }
        return name != saved.name || deviceModel != saved.deviceModel || appVersion != saved.appVersion
            || step(batteryLevel) != step(saved.batteryLevel) || lowPowerMode != saved.lowPowerMode
            || pendingSaves != saved.pendingSaves
            || Set(nearbyKids) != Set(saved.nearbyKids) || notifications != saved.notifications || isTest != saved.isTest
            || writesSummaries != saved.writesSummaries
            || (lastSyncAt == nil) != (saved.lastSyncAt == nil)
    }
}
