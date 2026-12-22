import BugFilerUI
import CloudKit
import DeviceActivity
import FamilyControls
import Foundation
import Observation
import ThymeCore
import UIKit

/// App-wide state and actions. A singleton so the app and scene delegates (pushes, share links) can reach it.
@MainActor @Observable
final class AppModel {
    static let shared = AppModel()

    private(set) var config: SharedConfig
    let data = FamilyData()
    /// Family phones nearby, for when there's no internet (PLAN.md §17).
    let nearby = NearbyLink()
    /// This phone's reports of problems, and the family's as GitHub lists them (PLAN.md §18, `AppModel+BugReports`).
    let bugFiler = AppModel.makeBugFiler()
    /// The parent's Alerts screen: what this phone has shown, and the family's bug reports.
    let alertFeed = AlertFeedState()
    @ObservationIgnored var nearbyTicker: Task<Void, Never>?
    /// When the fetch under way kept its last page (or began), for the pace of a re-fetch.
    @ObservationIgnored private var lastPageAt: ContinuousClock.Instant?
    /// Kid, in the background: the time a parent's phone woke this app for (`AppModel+Nearby`).
    @ObservationIgnored var nearbyWake: (task: UIBackgroundTaskIdentifier, end: Task<Void, Never>)?
    /// Parent controls (`AppModel+Nearby`). Kid: unlocked by a parent's phone nearby, in memory only, so they lock
    /// when the app leaves the foreground. Parent: each kid phone's, unlocked until then, as it last said.
    var parentUnlock: ParentUnlock?
    @ObservationIgnored var parentUnlockEnd: Task<Void, Never>?
    var kidUnlocks: [UUID: Date] = [:]
    /// Parent: Face ID matched for policy changes since ScreenThyme came to the foreground (`PolicyEditLock`).
    @ObservationIgnored var policyEditsOpen = false
    @ObservationIgnored var policyEditsChecking: Task<Bool, Never>?
    var message: String?
    private(set) var isRefreshing = false
    @ObservationIgnored private var isLaunching = false
    var lastUploadAt: Date?
    /// The last family fetch that succeeded, kept across launches, and whether the latest one failed for want of a
    /// network: the Kids screen then says what it shows is from then (`OfflineNotice`).
    private(set) var lastSyncAt = UserDefaults.standard.object(forKey: "lastFamilySyncAt") as? Date {
        didSet { UserDefaults.standard.set(lastSyncAt, forKey: "lastFamilySyncAt") }
    }
    private(set) var isOffline = false
    /// A fetch is bringing more than one page of changes (a backlog): the Kids screen says so (`CatchUpNotice`), since
    /// what it shows fills in as each page arrives.
    private(set) var isCatchingUp = false
    /// True once a family fetch has succeeded in this launch. Not saved: until then the mirror is the last launch's copy,
    /// and what's worked out from it (the outdated-builds notice) may be stale.
    private(set) var hasFetchedThisLaunch = false
    var lastHeartbeatAt: Date?
    var authorizationStatus = AuthorizationCenter.shared.authorizationStatus

    private init() {
        config = SharedConfig.load()
        // Rewrites the extension's slim copy, which older installs don't have yet.
        try? config.save()
        setUpBugFiler()
    }

    var store: CloudStore? { config.family.map { CloudStore(family: $0) } }
    var isParent: Bool { config.role == .parent }
    var isKid: Bool { config.role == .kid }

    func update(_ change: (inout SharedConfig) -> Void) {
        var copy = config
        change(&copy)
        config = copy
        do { try copy.save() } catch { show(error) }
    }

    func show(_ error: any Error) {
        message = (error as? CKError).map { "iCloud: \($0.localizedDescription)" } ?? error.localizedDescription
    }

    /// For syncs that run by themselves (refreshes, uploads, heartbeats): offline is normal (PLAN.md §17), and they
    /// retry on their own.
    func showUnlessOffline(_ error: any Error) {
        if let error = error as? CKError, error.isOffline { return }
        show(error)
    }

    // MARK: - Lifecycle

    /// Called by both the launch task and the scene becoming active; only one runs at a time.
    func launched() async {
        // First, and with no network calls before it: the point is to work offline. A relaunch in the background
        // (for Bluetooth) runs this too, as the window appears: the link stays Bluetooth-only then.
        updateNearby(background: UIApplication.shared.applicationState == .background)
        guard !isLaunching else { return }
        isLaunching = true
        defer { isLaunching = false }
        BackgroundRefresh.schedule()
        DevicePermissions.prepare()
        await moveLegacySamples()
        await migrateToWakeAlarm()
        await ensureSubscriptions()
        switch config.role {
        case .kid:
            await ensureMonitoring()
            await sampleNow()
            refreshInventory()
            await Enforcer.offMain {
                Enforcer.reconcile()
                RetiredTokenMatcher.stop()
            }
            await flush()
            await sendHeartbeat(.launch)
            await refresh(.launch)
            await KidSync.refreshIfDue(config: config, force: true)
            await askForLimitWarnings()
            PlaceWatcher.shared.reloadFamilyPlaces()
        case .parent:
            await refresh(.launch)
            await moveLegacyHiddenApps()
            for kid in data.sortedKids {
                await setUpCustomCategories(for: kid, onlyStored: true)
            }
            await handleTestRuleArguments()
            handleSampleDataArguments()
            await handleCategoryPlanArgument()
            await PushDiagnostics.write(family: config.family, kids: data.sortedKids)
        case .unset:
            break
        }
        await publishBuild()
        await bugFiler.sync()
    }

    /// Moves an older build's single samples file into day files (`SampleStore.moveLegacy`), in either role: the
    /// monitor extension writes samples on any phone with a kid in its config (a parent's in test mode too), and leaves
    /// the move to the app, as reading a large old file whole would run it out of memory. Off the main thread: the file
    /// can be megabytes.
    func moveLegacySamples() async {
        await Task.detached(priority: .utility) { AppGroup.samples.moveLegacy() }.value
    }

    func handlePush() async {
        await refresh(.push)
        if isKid { await flush() }
    }

    func backgroundRefresh() async {
        await moveLegacySamples()
        if isKid {
            await sampleNow()
            refreshInventory()
            await flush()
            await sendHeartbeat(.backgroundRefresh)
            PlaceWatcher.shared.reloadFamilyPlaces()
            // A kid may not open the app for days.
            await publishBuild()
        }
        await refresh(.background)
        await bugFiler.sync()
    }

    /// Fetches zone changes and reacts: kids pick up rules and answer pings; parents notify and check health. Each
    /// fetch's timing goes to the sync log (`SyncLog`), with `reason`.
    func refresh(_ reason: SyncReason = .other) async {
        guard let store else { return }
        guard !isRefreshing else {
            SyncLog.shared.skipped(reason)
            return
        }
        isRefreshing = true
        defer {
            isRefreshing = false
            isCatchingUp = false
        }
        let log = SyncLog.shared
        let clock = ContinuousClock()
        let started = clock.now
        var fetchStarted: ContinuousClock.Instant?
        var fetchEnded: ContinuousClock.Instant?
        var kept: ContinuousClock.Instant?
        log.begin(reason, lastSyncAt: lastSyncAt)
        if isParent { await PendingSaves.retry(store: store) }
        do {
            // Where each kid's phone was is for parents only: a kid's phone keeps none, its own included.
            data.keepsPlaceEvents = isParent
            // A mirror of another format is rebuilt from the records it kept, else from the records outside day files
            // fetched again by name, keeping the change token, else fetched from scratch, keeping each page as it
            // comes (`FamilyData.isRebuilding`).
            if data.rebuildNeedsReset,
               await !data.rebuildLocally(token: ChangeFetcher.tokenData(for: store),
                                          adopt: { ChangeFetcher.setToken($0, for: store) }),
               try await !data.rebuildByName(hasToken: ChangeFetcher.tokenData(for: store) != nil,
                                             fetch: { try await ChangeFetcher.records(named: $0, store: store) }) {
                ChangeFetcher.resetToken(for: store)
                data.rebuildStarted()
            }
            let rebuilding = data.isRebuilding
            let known = Set(data.alerts.keys)
            // A parent's phone keeps each page as it arrives, as a re-fetch does: a backlog bigger than a background
            // launch has time for otherwise started over at every launch, and the Kids screen stayed on an old copy
            // until the app was open long enough to fetch all of it. A kid's phone acts on what the whole fetch
            // brought (grants, places, pings), so it keeps it only once the fetch ends.
            let pageWise = rebuilding || isParent
            // Each page's new alerts are posted as it's kept: past its saved token, they won't come again even if
            // iOS ends the app before the fetch does.
            let keep: @MainActor (IngestBatch, Data?, Bool) -> Void = { [self] page, token, moreComing in
                let ingestStarted = clock.now
                defer { log.noteIngest(clock.now - ingestStarted) }
                // From asking for this page (when the one before was kept) to now: the re-fetch's pace.
                let pageSeconds = lastPageAt.map { (ingestStarted - $0).seconds }
                defer { lastPageAt = clock.now }
                let newAlerts: [AlertRecord]
                if rebuilding {
                    data.ingestRebuildPage(page, seconds: pageSeconds)
                    newAlerts = page.alerts.filter { !known.contains($0.id) }
                } else {
                    newAlerts = data.ingest(page)
                }
                data.fetched(token: token)
                if isParent { postNew(newAlerts) }
                if moreComing { isCatchingUp = true }
            }
            fetchStarted = clock.now
            lastPageAt = fetchStarted
            let batch = try await ChangeFetcher.fetch(store: store, page: pageWise ? keep : nil,
                                                      timing: log.page(_:cloudKit:decode:keeping:))
            fetchEnded = clock.now
            if rebuilding { await data.rebuildDone() }
            if !pageWise { data.ingest(batch) }
            kept = clock.now
            data.fetched(token: ChangeFetcher.tokenData(for: store))
            lastSyncAt = Date()
            isCatchingUp = false
            isOffline = false
            // This phone's own build is current before the gate opens (`publishBuild` comes later in launch).
            if let build = phoneBuild { data.ingest(IngestBatch(phoneBuilds: [build])) }
            hasFetchedThisLaunch = true
            if data.linkKey == nil, let key = try? await LinkKeyService.fetchOrCreate(store: store) {
                data.ingest(IngestBatch(linkKeys: [key]))
                updateNearby()
            }
            if isKid, let kid = config.kid {
                // Rules from before `RuleSet` records; once this phone has a rule set, `KidSync` keeps it current.
                if AppGroup.loadRules()?.updatedAt == nil {
                    KidSync.saveRules(data.rules(for: kid.id), checkedAt: Date())
                }
                let policy = data.storedPolicy(for: kid.id)
                let grants = batch.grants.filter { $0.kidID == kid.id }
                let familyPolicies = Array(data.familyPolicies.all.values)
                await Enforcer.offMain {
                    if let policy { KidSync.savePolicy(policy) }
                    // After the policy: its schedule says which ones this phone keeps.
                    KidSync.saveFamilyPolicies(familyPolicies)
                    for grant in grants { Enforcer.apply(grant) }
                }
                // Parents see what arrived without waiting for the next upload.
                if let receipt = KidSync.pendingReceipt(kid: kid.id) {
                    do {
                        try await store.save([receipt])
                        KidSync.markReceiptUploaded(receipt)
                    } catch {
                        showUnlessOffline(error)
                    }
                }
                if let places = batch.familyPlaces.last {
                    KidSync.saveFamilyPlaces(places)
                    PlaceWatcher.shared.reloadFamilyPlaces()
                }
                if let names = batch.appNames.last { KidSync.saveAppNames(names) }
                if batch.pings.contains(where: { $0.kidID == kid.id && $0.at > (lastHeartbeatAt ?? .distantPast) }) {
                    await sendHeartbeat(.ping)
                }
            }
            if isParent {
                notifyHealthIssues()
                await publishParentPhone()
            }
            log.end("done", before: fetchStarted.map { $0 - started },
                    atEnd: kept.flatMap { kept in fetchEnded.map { kept - $0 } }, after: kept.map { clock.now - $0 })
        } catch {
            isOffline = (error as? CKError)?.isOffline == true
            showUnlessOffline(error)
            let reason = (error as? CKError).map { "CKError \($0.code.rawValue)" } ?? "\(type(of: error))"
            log.end("failed (\(reason))", before: fetchStarted.map { $0 - started },
                    atEnd: kept.flatMap { kept in fetchEnded.map { kept - $0 } }, after: kept.map { clock.now - $0 })
        }
    }

    /// Alerts a fetch brought, posted as notifications on a parent's phone that isn't the owner's: the owner's
    /// already got CloudKit's visible push for each.
    private func postNew(_ alerts: [AlertRecord]) {
        guard config.family?.isOwner == false else { return }
        alerts.filter { Date().timeIntervalSince($0.at) < 3600 }.forEach(Notifier.post)
    }

    // MARK: - Family

    func createFamily() async {
        do {
            let family = try await FamilyService.createFamily()
            update { $0.family = family }
            try await FamilyService.installSubscriptions(family: family, isParent: isParent)
            await publishKidIdentity()
        } catch {
            show(error)
        }
    }

    func acceptShare(_ metadata: CKShare.Metadata) async {
        do {
            let family = try await FamilyService.accept(metadata)
            update { $0.family = family }
            try await FamilyService.installSubscriptions(family: family, isParent: isParent)
            await publishKidIdentity()
            await refresh()
            message = "Joined the family."
        } catch {
            show(error)
        }
    }

    /// Once per process: the subscriptions this role needs. Saving them again is harmless; a phone that set up the
    /// family under another role (or whose earlier install failed) would otherwise miss alert banners.
    func ensureSubscriptions() async {
        guard !subscriptionsEnsured, let family = config.family else { return }
        do {
            try await FamilyService.installSubscriptions(family: family, isParent: isParent)
            subscriptionsEnsured = true
            PushDiagnostics.installError = nil
        } catch {
            PushDiagnostics.installError = "\(error)"
        }
    }

    /// Re-installs subscriptions, e.g. after switching roles in test mode.
    func reinstallSubscriptions() async {
        guard let family = config.family else { return }
        do { try await FamilyService.installSubscriptions(family: family, isParent: isParent) } catch { show(error) }
    }

    // MARK: - Roles (PLAN.md §7.1)

    func chooseRole(_ role: SharedConfig.Role, kidName: String? = nil) async {
        update { config in
            config.role = role
            if role == .kid, config.kid == nil {
                config.kid = Kid(displayName: kidName ?? "Kid", colorIndex: Int.random(in: 0..<6),
                                 deviceName: deviceName, isTest: config.testMode)
            }
        }
        if role == .parent { await Notifier.requestPermission() }
        await reinstallSubscriptions()
        await publishKidIdentity()
        await launched()
    }

    /// Switching identity stops monitoring and forgets this phone's apps, samples and day state: they belong to one kid.
    func switchKidIdentity(to kid: Kid) async {
        DeviceActivityCenter().stopMonitoring()
        update { config in
            config.kid = kid
            config.epoch = nil
            config.rules = []
        }
        for url in [AppGroup.itemsURL, AppGroup.rulesURL, AppGroup.snapshotURL, AppGroup.newItems.url] {
            try? FileManager.default.removeItem(at: url)
        }
        AppGroup.samples.removeAll()
        MonitorStateStore.save(MonitorDayState(day: DayKey(Date())))
        await publishKidIdentity()
    }

    /// The kid record, every app seen so far and the monitoring epoch, which parents need to name things and check
    /// health. Called on joining or creating a family and from "Upload now".
    func publishKidIdentity() async {
        guard isKid, let kid = config.kid, let store else { return }
        let epochs = config.epoch.map { [$0] } ?? []
        let items = AppGroup.loadItems()
        do {
            try await store.save([kid])
            try await store.save(items)
            try await store.save(epochs)
            try await Uploader.resendTrackingStarts(config: config)
        } catch {
            show(error)
        }
        data.ingest(IngestBatch(kids: [kid], items: items, epochs: epochs))
    }

    private var deviceName: String {
        #if targetEnvironment(simulator)
        "Simulator"
        #else
        "iPhone"
        #endif
    }
}

@MainActor private var subscriptionsEnsured = false
