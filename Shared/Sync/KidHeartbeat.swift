import DeviceActivity
import Foundation
import ThymeCore

/// Makes a kid phone's `Heartbeat`, which goes with every upload (`Uploader`): the app's own ones in full
/// (`AppModel.makeHeartbeat`), the monitor extension's with what only the app can read copied from the app's last.
enum KidHeartbeat {
    /// What either process can read. The rest is for the app to fill in, or `copyAppFields`.
    /// - Parameters:
    ///   - backlog: how much use still waits to go up, without what goes with this heartbeat.
    ///   - activities: the DeviceActivity activities registered now.
    static func readable(kid: Kid, config: SharedConfig, source: HeartbeatSource, backlog: Int,
                         activities: [DeviceActivityName], now: Date = Date()) -> Heartbeat {
        Heartbeat(id: Replay.stableUUID("heartbeat", kid.id.uuidString), kidID: kid.id, at: now,
                  source: source, authStatus: "",
                  activeActivities: activities.map(\.rawValue),
                  expectedActivities: (config.epoch?.activityNames ?? []) + Enforcer.desiredActivities(),
                  appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?",
                  backlogCount: backlog,
                  lastFireAt: AppGroup.journal.lastThresholdAt(),
                  batteryLevel: EnergyMeter.batteryLevel(),
                  lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
                  lastTokenPairing: AppGroup.lastAppsImport,
                  wife360Places: AppGroup.load(FamilyPlaces.self, from: AppGroup.wife360PlacesURL)?.places.count,
                  receipt: KidSync.notedReceipt(kid: kid.id, now: now))
    }

    /// The monitor extension's. Nil until the app has made one of its own for this kid (after an update, it runs at the
    /// next push or background refresh): a heartbeat that couldn't say whether Screen Time access is on would alert
    /// parents.
    static func fromExtension(kid: Kid, config: SharedConfig, backlog: Int, now: Date = Date()) -> Heartbeat? {
        guard let app = load().app, app.kidID == kid.id else { return nil }
        // Wakes can overlap: another one may be re-registering the alarm, which takes milliseconds under this lock. Read
        // in the middle of that, the alarm would look stopped to parents.
        let activities = AppGroup.withLock("roll") { DeviceActivityCenter().activities }
        var heartbeat = readable(kid: kid, config: config, source: .fire, backlog: backlog, activities: activities, now: now)
        heartbeat.copyAppFields(from: app)
        return heartbeat
    }

    static func load() -> HeartbeatFile {
        AppGroup.load(HeartbeatFile.self, from: AppGroup.heartbeatURL) ?? HeartbeatFile()
    }

    /// The app's own, just made: the extension copies from it until the next.
    static func keep(app heartbeat: Heartbeat) {
        change { $0.app = heartbeat }
    }

    /// iCloud has it.
    static func markSent(_ heartbeat: Heartbeat) {
        change { $0.sentAt = heartbeat.at }
    }

    private static func change(_ change: (inout HeartbeatFile) -> Void) {
        AppGroup.withLock("heartbeat") {
            var file = load()
            change(&file)
            AppGroup.save(file, to: AppGroup.heartbeatURL)
        }
    }
}
