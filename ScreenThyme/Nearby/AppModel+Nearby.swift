import Foundation
import ThymeCore
import UIKit

/// What goes over the nearby link (PLAN.md §17). Kid → parent: today's and yesterday's usage, a fresh heartbeat,
/// alerts and requests for more time. Parent → kid: that kid's rules, policy and answers. Received records go where
/// CloudKit's copies would, and CloudKit's copies overwrite them later (same ids).
extension AppModel {
    /// Runs the link while this phone is open, has a role and has the family's secret; a kid phone's Bluetooth side
    /// runs in the background too. `background`: iOS launched this kid app in the background.
    func updateNearby(background: Bool = false) {
        guard let key = data.linkKey, config.family != nil else { return stopNearby() }
        let configuration: NearbyLink.Configuration
        switch config.role {
        case .kid:
            guard let kid = config.kid else { return stopNearby() }
            configuration = .init(key: key, role: .kid, kidID: kid.id, name: kid.displayName)
        case .parent:
            configuration = .init(key: key, role: .parent, kidID: nil, name: senderName)
        case .unset:
            return stopNearby()
        }
        nearby.bundleFor = { [unowned self] peer in nearbyBundle(for: peer) }
        nearby.received = { [unowned self] bundle, peer in receivedNearby(bundle, from: peer) }
        nearby.woken = { [unowned self] in nearbyWoken() }
        nearby.idle = { [unowned self] in endNearbyWake("nothing left open") }
        nearby.start(configuration, background: background)
        if !background { endNearbyWake("foreground") }
        guard nearbyTicker == nil else { return }
        nearbyTicker = Task { [weak self] in
            var lastSample = Date.distantPast
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard let self, nearby.isRunning else { return }
                // Fresher numbers for a parent watching: the extension samples only every minute of use. Not in the
                // background, where Apple's data can take longer than the wake lasts.
                if isKid, !nearby.isBackground, !nearby.peers.isEmpty, Date().timeIntervalSince(lastSample) >= 60 {
                    lastSample = Date()
                    await sampleNow()
                }
                nearby.sendUpdates()
            }
        }
    }

    func stopNearby() {
        nearbyTicker?.cancel()
        nearbyTicker = nil
        endNearbyWake("stopped")
        nearby.stop()
    }

    /// The app left the foreground: a kid phone keeps Bluetooth, a parent phone stops (iOS suspends it anyway).
    func nearbyEnteredBackground() {
        guard isKid, nearby.isRunning else { return stopNearby() }
        nearby.enterBackground()
    }

    /// Kid, in the background: a parent's phone asked for the Bluetooth channel, which woke this app. It stays awake
    /// while the two trade bundles: its first says goodbye too, and the parent's answer closes the connection, which
    /// ends the wake (`NearbyLink.idle`), usually within seconds. The parent's next dial (it rescans every 15 s) wakes
    /// it again. 20 s at most, closing what's still open then.
    private func nearbyWoken() {
        guard nearby.isBackground else { return }
        let state = switch UIApplication.shared.applicationState {
        case .active: "active"
        case .inactive: "inactive"
        case .background: "background"
        @unknown default: "?"
        }
        nearby.log("woken by a parent's phone: app \(state), \(Int(min(UIApplication.shared.backgroundTimeRemaining, 999))) s left")
        guard nearbyWake == nil else { return }
        let task = UIApplication.shared.beginBackgroundTask(withName: "nearby") { [weak self] in
            MainActor.assumeIsolated { self?.endNearbyWake("out of background time", now: true) }
        }
        let end = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled else { return }
            self?.endNearbyWake("background wake over")
        }
        nearbyWake = (task, end)
    }

    /// Ends the wake. In the background the connections say bye and close; the app stays awake 2 s more for that,
    /// unless iOS is out of time for it (`now`).
    func endNearbyWake(_ reason: String, now: Bool = false) {
        guard let wake = nearbyWake else { return }
        nearbyWake = nil
        wake.end.cancel()
        guard nearby.isBackground else { return UIApplication.shared.endBackgroundTask(wake.task) }
        nearby.closeAll(reason)
        if now { return UIApplication.shared.endBackgroundTask(wake.task) }
        Task {
            try? await Task.sleep(for: .seconds(2))
            UIApplication.shared.endBackgroundTask(wake.task)
        }
    }

    private func nearbyBundle(for peer: LinkHello) -> LinkBundle {
        switch (config.role, peer.role) {
        case (.kid, .parent): kidBundle()
        case (.parent, .kid): peer.kidID.map(parentBundle) ?? LinkBundle()
        default: LinkBundle()
        }
    }

    private func kidBundle() -> LinkBundle {
        guard let kid = config.kid else { return LinkBundle() }
        let journal = AppGroup.journal
        let today = DayKey(Date(), calendar: journal.calendar)
        let days: Set = [today.adding(days: -1, calendar: journal.calendar), today]
        func recent(_ date: Date) -> Bool { days.contains(DayKey(date, calendar: journal.calendar)) }
        var bundle = LinkBundle()
        bundle.kids = [kid]
        bundle.items = AppGroup.loadItems()
        bundle.epochs = config.epoch.map { [$0] } ?? []
        bundle.fires = Uploader.fires(from: days.flatMap { journal.entries(on: $0) }, kid: kid, epochID: config.epoch?.id,
                                      calendar: journal.calendar)
        bundle.samples = AppGroup.samples.samples(on: days)
        bundle.heartbeats = makeHeartbeat(.nearby, backlog: Uploader.backlogCount()).map { [$0] } ?? []
        bundle.alerts = AppGroup.outbox.readAll().filter { recent($0.at) }
        bundle.requests = AppGroup.requests.readAll().filter { recent($0.at) }
        bundle.extraMinutes = AppGroup.extraMinuteUses.readAll().filter { recent($0.at) }
        bundle.limitsReached = AppGroup.limitsReached.readAll().filter { recent($0.at) }
        // Yesterday is judged today.
        bundle.limitGoalDays = AppGroup.limitGoalDays.readAll().filter { $0.day >= today.adding(days: -2, calendar: journal.calendar) }
        bundle.grants = AppGroup.selfGrants.readAll().filter { recent($0.at) }
        bundle.unlock = [unlockState]
        bundle.receipts = bundle.heartbeats.first?.receipt.map { [$0] }
        bundle.phoneBuilds = phoneBuild.map { [$0] }
        return bundle
    }

    private func parentBundle(kid: UUID) -> LinkBundle {
        var bundle = LinkBundle()
        // Only the rule set this phone published: an older one would be refused anyway, and a mirror still loading
        // has no rules to speak for.
        bundle.ruleSets = publishedRuleSet(kid: kid).map { [$0] } ?? []
        let policy = data.storedPolicy(for: kid)
        bundle.policies = policy.map { [$0] } ?? []
        bundle.familyPolicies = LinkBundle.familyPolicies(for: policy, from: data.familyPolicies.all)
        let since = DayKey(Date()).adding(days: -1).start()
        bundle.grants = data.grants.values.filter { $0.kidID == kid && $0.at >= since }
        return bundle
    }

    private func receivedNearby(_ bundle: LinkBundle, from peer: LinkHello) {
        for message in bundle.unlock ?? [] { receivedUnlock(message, from: peer) }
        var bundle = bundle
        bundle.unlock = nil
        guard !bundle.isEmpty else { return }
        switch (config.role, peer.role) {
        case (.parent, .kid):
            guard let kidID = peer.kidID else { return }
            let usage = bundle.only(kid: kidID)
            let newAlerts = data.ingest(IngestBatch(kids: usage.kids, items: usage.items, epochs: usage.epochs,
                                                    fires: usage.fires, samples: usage.samples,
                                                    heartbeats: usage.heartbeats, alerts: usage.alerts,
                                                    requests: usage.requests,
                                                    // A kid's phone answers only its own requests, when it self-approves.
                                                    grants: usage.grants.filter(\.isSelfApproved),
                                                    extraMinutes: usage.extraMinutes ?? [],
                                                    limitsReached: usage.limitsReached ?? [],
                                                    limitGoalDays: usage.limitGoalDays ?? [],
                                                    receipts: usage.receipts ?? [],
                                                    phoneBuilds: usage.phoneBuilds ?? []))
            // Offline there's no CloudKit push; "asks for more time" is one of these. Once ingested, a later fetch
            // doesn't notify again (the owner's CloudKit push may still come when the kid's phone uploads).
            newAlerts.filter { Date().timeIntervalSince($0.at) < 3600 }.forEach(Notifier.post)
            notifyHealthIssues()
        case (.kid, .parent):
            guard let kid = config.kid else { return }
            let answers = bundle.only(kid: kid.id)
            let familyPolicies = answers.familyPolicies ?? []
            data.ingest(IngestBatch(policies: answers.policies, grants: answers.grants, familyPolicies: familyPolicies))
            Task {
                await Enforcer.offMain {
                    for set in answers.ruleSets { KidSync.saveRules(set) }
                    for policy in answers.policies { KidSync.savePolicy(policy) }
                    // After the policy: its schedule says which ones this phone keeps.
                    if !familyPolicies.isEmpty { KidSync.saveFamilyPolicies(familyPolicies) }
                    for grant in answers.grants { Enforcer.apply(grant) }
                    // Noted now, so the next bundle tells the parent's phone it arrived.
                    _ = KidSync.pendingReceipt(kid: kid.id)
                }
            }
        default:
            break
        }
    }

    // MARK: - Parent controls (`ParentUnlock`)

    /// Kid: whether the scan, choosing ScreenThyme, starting monitoring and Debug are open now.
    var parentControlsOpen: Bool {
        ParentControls.areOpen(hasLinkKey: data.linkKey != nil, testMode: config.testMode, unlock: parentUnlock,
                               now: Date())
    }

    /// Kid: a parent's phone nearby unlocked them.
    private func unlockParentControls(minutes: Int, by name: String) {
        let unlock = ParentUnlock(by: name, at: Date(), minutes: minutes)
        parentUnlock = unlock
        UserDefaults.standard.set(try? JSONEncoder.thyme.encode(unlock), forKey: "lastParentUnlock")
        try? AppGroup.journal.append(.note("parent controls unlocked by \(name) for \(minutes) min"))
        parentUnlockEnd?.cancel()
        parentUnlockEnd = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, unlock.until.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            self?.lockParentControls()
        }
        nearby.send([unlockState]) { $0.role == .parent }
    }

    /// Kid: ends an unlock (its time is up, a parent locked them, or the app left the foreground).
    func lockParentControls() {
        guard isKid, parentUnlock != nil else { return }
        parentUnlock = nil
        parentUnlockEnd?.cancel()
        parentUnlockEnd = nil
        try? AppGroup.journal.append(.note("parent controls locked"))
        nearby.send([unlockState]) { $0.role == .parent }
    }

    /// Kid: what to tell parents' phones.
    private var unlockState: LinkUnlock {
        .state(until: parentUnlock.flatMap { $0.isActive(at: Date()) ? $0.until : nil })
    }

    /// Kid: the last unlock, for heartbeats.
    var lastParentUnlock: ParentUnlock? {
        UserDefaults.standard.data(forKey: "lastParentUnlock").flatMap { try? JSONDecoder.thyme.decode(ParentUnlock.self, from: $0) }
    }

    /// Parent: unlocks a kid phone's parent controls, after Face ID (`unlockPolicyEdits`), or locks them again.
    func setParentControls(unlocked: Bool, on kid: UUID) async {
        if unlocked {
            let name = data.kids[kid]?.displayName ?? "your kid"
            guard await unlockPolicyEdits(kidName: name,
                                          reason: "Confirm it's you to unlock parent controls on \(name)'s phone.")
            else { return }
        }
        let message: LinkUnlock = unlocked ? .unlock(minutes: ParentUnlock.minutes, by: senderName) : .lock
        nearby.send([message]) { $0.role == .kid && $0.kidID == kid }
    }

    private func receivedUnlock(_ message: LinkUnlock, from peer: LinkHello) {
        switch (config.role, peer.role, message) {
        case let (.kid, .parent, .unlock(minutes, name)):
            // Parent controls open only on a phone in use; they'd lock again in the foreground's absence anyway.
            guard !nearby.isBackground else { return }
            unlockParentControls(minutes: minutes, by: name)
        case (.kid, .parent, .lock):
            lockParentControls()
        case let (.parent, .kid, .state(until)):
            guard let kid = peer.kidID else { return }
            kidUnlocks[kid] = until
        default:
            break
        }
    }

    // MARK: - Rule sets this phone published

    func rememberPublished(_ set: RuleSet) {
        UserDefaults.standard.set(try? JSONEncoder.thyme.encode(set), forKey: "publishedRuleSet.\(set.kidID)")
    }

    private func publishedRuleSet(kid: UUID) -> RuleSet? {
        UserDefaults.standard.data(forKey: "publishedRuleSet.\(kid)").flatMap { try? JSONDecoder.thyme.decode(RuleSet.self, from: $0) }
    }
}
