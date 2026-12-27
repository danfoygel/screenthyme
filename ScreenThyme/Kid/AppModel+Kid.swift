import DeviceActivity
import FamilyControls
import Foundation
import ThymeCore
import UIKit

/// Kid-side actions: authorization, the wake alarm, sampling, uploads, heartbeats (PLAN.md §4.7, §13).
extension AppModel {
    func requestAuthorization() async {
        var failure: (any Error)?
        do {
            let member: FamilyControlsMember = config.authMode == .child ? .child : .individual
            try await AuthorizationCenter.shared.requestAuthorization(for: member)
        } catch {
            failure = error
        }
        authorizationStatus = AuthorizationCenter.shared.authorizationStatus
        // iOS can report authorizationConflict (another Screen Time app on the phone) yet still approve us.
        if let failure, !isAuthorized {
            show(failure)
        }
        // A new grant (e.g. upgrading to data access) makes iOS stop every activity (PLAN.md §13): start again.
        if isAuthorized, config.epoch != nil {
            await startMonitoring()
        }
        await flush(.manual)
    }

    var isAuthorized: Bool {
        authorizationStatus == .approved || authorizationStatus == .approvedWithDataAccess
    }

    /// Capture needs Apple's per-app data (iOS 26.4's data access), not just plain approval.
    var hasDataAccess: Bool {
        authorizationStatus == .approvedWithDataAccess
    }

    var authorizationLabel: String {
        switch authorizationStatus {
        case .approvedWithDataAccess: "approved with data access"
        case .approved: "approved"
        case .denied: "denied"
        case .notDetermined: "notDetermined"
        @unknown default: "unknown"
        }
    }

    var monitoringLabel: String {
        guard let epoch = config.epoch else { return "not started" }
        let active = Set(DeviceActivityCenter().activities.map(\.rawValue))
        return epoch.activityNames.allSatisfy(active.contains) ? "on" : "stopped (open the app to restart)"
    }

    /// Registers the wake alarm for a (new or current) epoch and publishes it. Off the main thread: iOS can take
    /// seconds to register.
    func startMonitoring() async {
        guard let kid = config.kid else { return }
        // A kid switching away mid-registration suspended the app once, leaving the alarm with no state.
        let background = UIApplication.shared.beginBackgroundTask(withName: "register wake alarm")
        defer { UIApplication.shared.endBackgroundTask(background) }
        let epochID = config.epoch?.id ?? UUID()
        do {
            let epoch = try await Task.detached(priority: .userInitiated) {
                try Roller.registerAll(epochID: epochID, kid: kid)
            }.value
            update { $0.epoch = epoch }
            Task {
                do { try await store?.save([epoch]) } catch { show(error) }
                data.ingest(IngestBatch(epochs: [epoch]))
            }
        } catch {
            try? AppGroup.journal.append(.note("registration failed: \(error)"))
            show(error)
        }
    }

    /// Re-registers if iOS dropped the alarm (PLAN.md §4.7). At most every 10 minutes: each registration replays
    /// today's passed thresholds.
    func ensureMonitoring() async {
        guard let epoch = config.epoch else { return }
        let active = Set(DeviceActivityCenter().activities.map(\.rawValue))
        // Running without its state, the alarm never rolls or restarts at midnight. A state from an earlier day means
        // the midnight restart didn't happen: the alarm is at yesterday's thresholds.
        guard !Set(epoch.activityNames).isSubset(of: active) || Roller.load()?.day != DayKey(Date()) else { return }
        let key = "lastEnsureMonitoring"
        if let last = UserDefaults.standard.object(forKey: key) as? Date, Date().timeIntervalSince(last) < 600 { return }
        UserDefaults.standard.set(Date(), forKey: key)
        try? AppGroup.journal.append(.note("re-registering: alarm or its state missing, or from an earlier day"))
        await startMonitoring()
    }

    /// Phones registered with per-app ladders (before §13) move to the single wake alarm.
    func migrateToWakeAlarm() async {
        guard let epoch = config.epoch,
              epoch.activityNames != [RollingLadder.activityName(epochID: epoch.id)] else { return }
        await startMonitoring()
    }

    func stopMonitoring() {
        DeviceActivityCenter().stopMonitoring()
        update { $0.epoch = nil }
    }

    /// Takes a sample from the app as well (on launch, background refresh, Upload now): fresher data between wakes.
    func sampleNow() async {
        guard isKid, hasDataAccess, let kid = config.kid else { return }
        do { _ = try await Sampler.sample(kid: kid) } catch { show(error) }
    }

    /// New apps, websites and categories get tokens and matches from Apple's lists (`InventoryRefresh`, PLAN.md §15.3).
    /// Not awaited: Apple's lists can take a minute or not answer, and launch mustn't wait on them.
    func refreshInventory(websites force: Bool = false) {
        guard isKid, let kid = config.kid else { return }
        authorizationStatus = AuthorizationCenter.shared.authorizationStatus  // read at launch, before iOS knows
        guard hasDataAccess else { return }
        let background = BackgroundTask("list apps and websites")
        Task {
            defer { background.end() }
            var changed = await InventoryRefresh.appsAndCategories(kid: kid)
            if force || InventoryRefresh.websitesDue() {
                changed = await InventoryRefresh.websites(kid: kid) || changed
            }
            guard changed else { return }
            await Enforcer.offMain { Enforcer.reconcile() }
            await flush()
        }
    }

    /// Limit warnings are the kid phone's own notifications (`LimitWarning`): asked for once a limit has them, with
    /// the app open, where iOS can ask. A no-op once answered.
    func askForLimitWarnings() async {
        guard isKid, AppGroup.load(Policy.self, from: AppGroup.policyURL)?.hasLimitWarnings == true else { return }
        await Notifier.requestPermission()
    }

    /// Uploads what waits, with a heartbeat. `source`: what calls for a heartbeat even when nothing waits; a parent
    /// asking (a ping, Upload now) gets the day's numbers up to now too.
    func flush(_ source: HeartbeatSource? = nil) async {
        guard isKid, config.family != nil else { return }
        EnergyMeter.record(.app, isCallback: false)
        let extent: Uploader.Extent = switch source {
        case nil: .waiting
        case .ping, .manual: .everything
        default: .heartbeat
        }
        do {
            let result = try await Uploader.flush(config: config, caller: .app, extent: extent,
                                                  heartbeat: heartbeatMaker(source ?? .fire))
            if let at = result.heartbeatAt { lastHeartbeatAt = at }
            lastUploadAt = Date()
            if result.fires > 0 || result.samples > 0 || result.alerts > 0 {
                await refresh()
            }
        } catch {
            showUnlessOffline(error)
        }
    }

    /// Checks for the parents' rules, policy and answers (`KidSync`), and tells parents at once what arrived.
    func syncRules(force: Bool = false) async {
        await KidSync.refreshIfDue(config: config, force: force)
        await sendReceiptIfNew()
    }

    /// Uploads when this phone took in a policy or an answer parents weren't told of yet: the heartbeat says so.
    func sendReceiptIfNew() async {
        guard isKid, let kid = config.kid, KidSync.pendingReceipt(kid: kid.id) != nil else { return }
        await flush()
    }

    /// Makes an upload's heartbeat here, where everything in it can be read.
    func heartbeatMaker(_ source: HeartbeatSource) -> Uploader.HeartbeatMaker {
        { [weak self] backlog in
            await DevicePermissions.refresh()
            return await self?.makeHeartbeat(source, backlog: backlog)
        }
    }

    /// This phone's state now (`KidHeartbeat`), kept for the extension's heartbeats to copy from. One record per kid,
    /// overwritten: parents only need the latest.
    func makeHeartbeat(_ source: HeartbeatSource, backlog: Int) -> Heartbeat? {
        guard isKid, let kid = config.kid else { return nil }
        authorizationStatus = AuthorizationCenter.shared.authorizationStatus
        var heartbeat = KidHeartbeat.readable(kid: kid, config: config, source: source, backlog: backlog,
                                              activities: DeviceActivityCenter().activities)
        // What only the app can read: `Heartbeat.copyAppFields` copies each of these.
        heartbeat.authStatus = authorizationLabel
        heartbeat.backgroundRefresh = DevicePermissions.backgroundRefresh
        heartbeat.cellularData = DevicePermissions.cellularData
        heartbeat.bluetooth = DevicePermissions.bluetooth
        heartbeat.localNetwork = DevicePermissions.localNetwork
        heartbeat.iCloud = DevicePermissions.iCloud
        heartbeat.location = DevicePermissions.location
        heartbeat.notifications = DevicePermissions.limitWarnings
        heartbeat.lastParentUnlock = lastParentUnlock
        heartbeat.wife360Fetch = Wife360PlaceFetch.report
        heartbeat.appAt = heartbeat.at
        KidHeartbeat.keep(app: heartbeat)
        return heartbeat
    }

    /// A day of this phone's capture as a trace file, for the replay tool and test fixtures (PLAN.md §7.2).
    func exportTrace(day: DayKey) throws -> URL {
        guard let kid = config.kid else { throw CocoaError(.featureUnsupported) }
        let trace = Trace(kid: kid, day: day, items: AppGroup.loadItems(), epoch: config.epoch,
                          entries: AppGroup.journal.entries(on: day),
                          samples: AppGroup.samples.samples(on: day))
        let url = URL.temporaryDirectory.appending(path: "trace-\(kid.displayName)-\(day).json")
        try trace.encoded().write(to: url, options: .atomic)
        return url
    }
}

extension Enforcer {
    /// Enforcing registers DeviceActivity schedules: synchronous calls into Apple's usage-tracking service that can
    /// hang for more than 10 s. On the app's main thread iOS then kills the app (watchdog 0x8badf00d, twice on the kid's
    /// phone on Nov 15, 2026), so the app enforces through this. The App Group lock makes it safe on any thread.
    static func offMain(_ work: @escaping @Sendable () -> Void) async {
        await Task.detached(priority: .userInitiated, operation: work).value
    }
}

/// Keeps the app running in the background for work that may outlast iOS's allowance: ended by `end()` or, when time
/// runs out, by iOS's expiration call (a task still open then gets the app killed).
@MainActor final class BackgroundTask {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(_ name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in self?.end() }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
