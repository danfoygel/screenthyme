import AppKit
import Observation
import ThymeCore

/// Watches the Mac (PLAN.md §20): the front app on every switch, and every few seconds whether someone's there and
/// which website a browser shows. Closed spans go to `MacStore`; every minute, everything new goes to CloudKit.
@MainActor @Observable
final class MacTracker {
    /// No input for this long, and nothing holding the display awake, is away.
    static let idleAfter: TimeInterval = 120
    /// The away time that still counts: the use ends this long after the last input, as a phone's screen locks.
    static let idleGrace: TimeInterval = 30
    static let pollEvery: TimeInterval = 5
    static let uploadEvery: TimeInterval = 60

    private(set) var front: ForegroundState?
    private(set) var reason = ""
    private(set) var lastUpload: (at: Date, result: String)?
    private(set) var todaySpans: [ForegroundSpan] = []

    private var tracker = ForegroundTracker()
    private var displayAsleep = false
    private var timers: [Timer] = []
    private var lastPresent: Bool?
    private var browserFailures: [String: Int] = [:]
    /// Since when every poll has seen the display held awake. It counts after 10 s: Chrome's wake lock for a video in a
    /// background tab, or behind a sleeping display, comes and goes for seconds at a time and isn't watching.
    private var heldAwakeSince: Date?
    private var holdsAwake = false
    /// The last poll with the display held awake (as it counts): use up to then was counted (and maybe uploaded), so an
    /// idle close after a video never ends before it.
    private var heldAwake: Date?

    func start() {
        MacStore.log("started")
        // Spans open when the app last stopped without closing them (a crash, a force quit, power lost): already
        // uploaded up to their last save, so kept as they were then.
        let lost = MacStore.takeOpen()
        if !lost.isEmpty {
            MacStore.append(lost)
            MacStore.log("recovered \(lost.count) open span(s) from the last run")
        }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.sessionDidBecomeActiveNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.didWakeNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.poll() }
            }
        }
        center.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.displayAsleep = true; self?.poll() }
        }
        center.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.displayAsleep = false; self?.poll() }
        }
        // Sleep: close the spans now, before the Mac stops.
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close(reason: "sleep") }
        }
        for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            DistributedNotificationCenter.default().addObserver(forName: .init(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.poll() }
            }
        }
        timers = [
            Timer.scheduledTimer(withTimeInterval: Self.pollEvery, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.poll() }
            },
            Timer.scheduledTimer(withTimeInterval: Self.uploadEvery, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.upload() }
            },
        ]
        refreshToday()
        poll()
        upload()
    }

    /// Closes the open spans (sleep, quit) where the use ended: a Mac left idle before it sleeps or quits stopped being
    /// used 30 s after the last input.
    func close(reason: String) {
        let end = useEnd(Presence.read(), at: .now)
        record(tracker.update(ForegroundState(app: nil, present: false), at: end), at: end)
        lastPresent = false
        self.reason = reason
        MacStore.log("away: \(reason)")
    }

    func poll() {
        let now = Date.now
        let reading = Presence.read()
        heldAwakeSince = reading.displayAssertions.isEmpty ? nil : heldAwakeSince ?? now
        holdsAwake = heldAwakeSince.map { now.timeIntervalSince($0) >= 10 } ?? false
        let (present, reason) = reading.verdict(idleAfter: Self.idleAfter, displayAsleep: displayAsleep, heldAwake: holdsAwake)
        let app = NSWorkspace.shared.frontmostApplication.flatMap { app in
            app.bundleIdentifier.map { ForegroundState.Front(identifier: $0, name: app.localizedName) }
        }
        let site = present ? app.flatMap { website(in: $0.identifier) } : nil
        let state = ForegroundState(app: app, site: site, present: present)
        // Idle: the use ended a little after the last input, not when it was noticed.
        let end = useEnd(reading, at: now)
        let at = !present && reason.hasPrefix("idle") ? end : now
        record(tracker.update(state, at: at), at: at)
        // Each change, and which processes start holding the display awake.
        if present != lastPresent || (reason.hasPrefix("held awake") && reason != self.reason) {
            MacStore.log("\(present ? "present" : "away"): \(reason)")
            lastPresent = present
        }
        if state != front, present {
            MacStore.log("front: \(app?.identifier ?? "none")\(site.map { " · \($0.identifier)" } ?? "")")
        }
        front = state
        self.reason = reason
    }

    func upload() {
        let open = tracker.open(at: useEnd(Presence.read(), at: .now))
        MacStore.saveOpen(open)
        Task {
            do {
                let result = try await MacCloud.upload(open: open)
                lastUpload = (.now, "\(result.samples) samples, \(result.fires) fires, \(result.items) items")
                if result.samples + result.fires + result.items > 0 { MacStore.log("uploaded \(lastUpload!.result)") }
            } catch {
                let result = "failed: \(error.localizedDescription)"
                // Once per kind of failure, not every minute.
                if result != lastUpload?.result { MacStore.log("upload failed: \(error)") }
                lastUpload = (.now, result)
            }
        }
    }

    /// Today's spans, the open ones included.
    var today: [ForegroundSpan] {
        todaySpans + tracker.open(at: .now)
    }

    private func record(_ closed: [ForegroundSpan], at: Date) {
        guard !closed.isEmpty else { return }
        MacStore.append(closed)
        MacStore.saveOpen(tracker.open(at: at))
        refreshToday()
    }

    /// Where the use seen so far ends (`MacUsage.useEnd`), with the display held awake as the last poll counted it.
    private func useEnd(_ reading: Presence.Reading, at now: Date) -> Date {
        if holdsAwake { heldAwake = now }
        return MacUsage.useEnd(now: now, secondsSinceInput: reading.secondsSinceInput, grace: Self.idleGrace,
                               heldAwakeNow: holdsAwake, heldAwake: heldAwake)
    }

    private func refreshToday() {
        todaySpans = MacStore.spans(on: DayKey(.now))
    }

    private func website(in bundleID: String) -> ForegroundState.Front? {
        switch BrowserURL.frontURL(bundleID: bundleID) {
        case nil: return nil
        case .success(let url): return url.flatMap(MacUsage.domain(fromURL:)).map { ForegroundState.Front(identifier: $0) }
        case .failure(let failure):
            browserFailures[bundleID, default: 0] += 1
            // Log the first failure and then every 100th, not every poll.
            if browserFailures[bundleID]! % 100 == 1 { MacStore.log("\(bundleID) address failed: \(failure)") }
            return nil
        }
    }
}
