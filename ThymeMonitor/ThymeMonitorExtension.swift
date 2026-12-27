import DeviceActivity
import Foundation
import ThymeCore

/// Capture (PLAN.md §13). Each total-use threshold wakes the extension: journal the fire, fetch Apple's per-app
/// data and record what changed, evaluate rules, keep the alarm registered, enforce (§15), then a short best-effort
/// upload (and a policy and rules check). Downtime intervals, limit fires and the end of a "one more minute" also
/// enforce; token-match fires learn which app a scanned token is (§15.6).
/// Anything not uploaded here is sent by the app. Each callback ends by metering this process's energy use
/// (`EnergyMeter`), so parents can see what capture costs the kid's battery.
final class ThymeMonitorExtension: DeviceActivityMonitor {
    /// The extension's process may be suspended as soon as a callback returns.
    static let uploadWait: TimeInterval = 3

    override func eventDidReachThreshold(_ event: DeviceActivityEvent.Name, activity: DeviceActivityName) {
        defer { EnergyMeter.record(.monitor, isCallback: true) }
        // Limit fires mean use too: if the alarm missed its midnight restart, restart it now.
        Roller.startDayIfNeeded()
        if activity.rawValue.hasPrefix(Enforcer.limitPrefix) {
            try? AppGroup.journal.append(.note("limit reached: \(event.rawValue)"))
            Enforcer.limitFired(event.rawValue)
            return
        }
        // By the event's name too: the first `tm` fires on a phone went the wake alarm's way (cause unknown).
        if RetiredTokenMatcher.owns(activity: activity.rawValue, event: event.rawValue) { return }
        let at = Date()
        let minute: Int
        switch Roller.observe(event.rawValue, at: at) {
        case let .use(ours):
            minute = ours
        case .calibration:
            return
        case .unknown:
            // A leftover registration from the old per-app ladders.
            try? AppGroup.journal.append(JournalEntry(kind: .threshold, activity: activity.rawValue, event: event.rawValue, at: at))
            return
        }
        // iOS can deliver a minute already seen today again and again (PLAN.md §16): such a repeat isn't journaled, so
        // it isn't uploaded, and its wake's work runs at most once a minute.
        let (verdict, repeats, onlyRepeats, total) = AppGroup.withLock("monitor-state") { () -> (FireVerdict, Int, Bool, Int) in
            var state = MonitorStateStore.load(day: DayKey(at))
            let verdict = state.classifyFire(minute: minute, at: at)
            let onlyRepeats = verdict == .repeatWithWake && state.onlyRepeats()
            if verdict == .new {
                // Journaled before the state that calls it seen is saved: ended between the two, the next repeat is
                // journaled again (which the reconstruction drops), never not at all. In our minutes, which differ
                // from the event's after iOS restarted today's count lower (PLAN.md §16).
                try? AppGroup.journal.append(JournalEntry(kind: .threshold, activity: activity.rawValue,
                                                          event: EventName.total(minute: minute), at: at))
            }
            MonitorStateStore.save(state)
            return (verdict, state.repeatFires ?? 0, onlyRepeats, state.totalMinute)
        }
        if verdict != .new, repeats == 1 {
            try? AppGroup.journal.append(.note("wake alarm: iOS repeated minute \(minute); repeats aren't journaled "
                                               + "(today's count is in monitor-state.json)"))
        }
        if onlyRepeats {
            try? AppGroup.journal.append(.note("wake alarm: \(MonitorDayState.onlyRepeatsNote) repeat wakes and no new "
                                               + "minute (this one \(minute), today's total \(total)): is the total stuck?"))
        }
        if verdict == .repeatSkipped { return }
        let config = SharedConfig.load()

        // No authorization check: `authorizationStatus` is unreliable in the extension (sampling never ran behind
        // it). A phone without data access fails the fetch, which `sampleBlocking` reports.
        let sample = config.kid.map { Sampler.sampleBlocking(kid: $0) }
        let sampled = sample?.result
        let wake = WakeObservation(at: at, totalMinute: minute,
                                   itemSeconds: sampled?.itemSeconds ?? [:],
                                   intervalSeconds: sampled?.intervalSeconds ?? [:],
                                   newItems: sampled?.newItems.map(\.id) ?? [])
        // Wakes can overlap in separate processes: one read-modify-write of the day state at a time.
        let state = AppGroup.withLock("monitor-state") {
            var state = MonitorStateStore.load(day: DayKey(at))
            if let kid = config.kid {
                let items = Dictionary(AppGroup.loadNamedItems().map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                // Uncounted and hidden apps leave the phone's daily total; the web mirror is read only when some are.
                let policy = AppGroup.loadPolicy(now: at)?.resolved(items: items)
                let mirrored = policy.map { !$0.uncounted.isEmpty || $0.hidesAnything } == true
                    ? Enforcer.webMirrored(items, now: at) : []
                let engine = RuleEngine(kidID: kid.id, kidName: kid.displayName, items: items, policy: policy,
                                        mirrored: mirrored)
                var alerts = engine.process(wake, state: &state, rules: config.currentRules)
                let hasAccess: Bool? = sampled != nil ? true : sample?.unauthorized == true ? false : nil
                if let lost = engine.accessAlert(hasAccess: hasAccess, at: at, state: &state) {
                    alerts.append(lost)
                    try? AppGroup.journal.append(.note("alert: no data access"))
                }
                try? AppGroup.outbox.append(contentsOf: alerts)
            } else {
                state.record(wake)
            }
            MonitorStateStore.save(state)
            return state
        }
        Roller.roll(after: minute, state: state)
        Enforcer.reconcile(now: at)
        upload(config)
    }

    override func intervalDidStart(for activity: DeviceActivityName) {
        defer { EnergyMeter.record(.monitor, isCallback: true) }
        let name = activity.rawValue
        if RetiredTokenMatcher.owns(activity: name) { return }
        if Enforcer.owns(name) {
            try? AppGroup.journal.append(.note("interval start: \(name)"))
        } else {
            try? AppGroup.journal.append(JournalEntry(kind: .intervalStart, activity: name, at: Date()))
        }
        // Any of our intervals, not only the alarm's: a missed or failed midnight restart gets another chance.
        Roller.startDayIfNeeded()
        // Downtime starting, or a new day for limits.
        Enforcer.reconcile()
    }

    /// The extra-minute and break-end alarms are end warnings (schedules last at least 15 minutes).
    override func intervalWillEndWarning(for activity: DeviceActivityName) {
        defer { EnergyMeter.record(.monitor, isCallback: true) }
        switch activity.rawValue {
        case Enforcer.extraMinuteActivity:
            try? AppGroup.journal.append(.note("one more minute is up"))
            Enforcer.endExtraMinutes()
        case Enforcer.breakEndActivity:
            try? AppGroup.journal.append(.note("break is over"))
            Enforcer.endBreak()
        case Enforcer.modeChangeActivity:
            try? AppGroup.journal.append(.note("scheduled policy changes"))
            Enforcer.modeChanged()
        default:
            break
        }
    }

    override func intervalDidEnd(for activity: DeviceActivityName) {
        defer { EnergyMeter.record(.monitor, isCallback: true) }
        let name = activity.rawValue
        if name.hasPrefix(Enforcer.downtimePrefix) {
            try? AppGroup.journal.append(.note("interval end: \(name)"))
            Enforcer.reconcile(endingWindows: Enforcer.endingWindow(for: name).map { [$0] } ?? [])
        } else if name == Enforcer.extraMinuteActivity {
            Enforcer.endExtraMinutes()
        } else if name == Enforcer.breakEndActivity {
            Enforcer.endBreak()
        } else if name == Enforcer.modeChangeActivity {
            Enforcer.modeChanged()
        } else if !Enforcer.owns(name), !RetiredTokenMatcher.owns(activity: name) {
            try? AppGroup.journal.append(JournalEntry(kind: .intervalEnd, activity: name, at: Date()))
        }
    }

    private func upload(_ config: SharedConfig) {
        guard config.family != nil else { return }
        let done = DispatchSemaphore(value: 0)
        let progress = UploadProgress()
        Task.detached {
            async let rules: Void = KidSync.refreshIfDue(config: config)
            // Failures go in the journal (`UploadHealth`).
            let uploaded = try? await Uploader.flush(config: config, days: 2, caller: .extension, progress: progress)
            await rules
            // Parents learn at once what arrived. After the upload, never beside it: two heartbeats at once could land
            // in the wrong order. When the upload failed, this one would too: the next wake's says it.
            if uploaded != nil, let kid = config.kid, KidSync.pendingReceipt(kid: kid.id) != nil {
                _ = try? await Uploader.flush(config: config, days: 2, caller: .extension)
            }
            done.signal()
        }
        guard done.wait(timeout: .now() + Self.uploadWait) == .timedOut else { return }
        // Only an upload still going is noted (a slow rules check is KidSync's to note).
        Uploader.noteTimeout(progress, after: Self.uploadWait)
    }
}
