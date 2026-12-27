import CloudKit
import Foundation
import ThymeCore

/// Sends journaled fires, samples, new items and queued alerts to CloudKit, then marks them uploaded. A `Heartbeat` goes
/// in the same request as the fires, so parents hear from the phone with every upload (`KidHeartbeat`), and so do the
/// energy and pickup reports, once an hour: they cost no extra network round trip. Safe to run from the app and the
/// extension at once: record names are the entry ids, so a double upload overwrites.
enum Uploader {
    struct Result: Sendable {
        var fires = 0
        var samples = 0
        var alerts = 0
        /// When the heartbeat it sent was made; nil when it sent none.
        var heartbeatAt: Date?
    }

    /// What an upload sends besides what waits to go up.
    enum Extent {
        /// A heartbeat when something waits, else only when the last one is `HeartbeatFile.interval` old.
        case waiting
        /// A heartbeat whatever waits: the app launched, say.
        case heartbeat
        /// And the day's numbers up to now, however recently they went: a parent asked.
        case everything
    }

    /// Makes the heartbeat an upload sends, given how much use still waits behind it (`Heartbeat.backlogCount`): nil
    /// when this process can't make one.
    typealias HeartbeatMaker = @Sendable (_ backlog: Int) async -> Heartbeat?

    /// - Parameters:
    ///   - caller: which process is uploading, for the journal's note when it fails (`UploadHealth`).
    ///   - heartbeat: makes the heartbeat; the extension's by default.
    ///   - progress: where the upload is; the extension reads it when it stops waiting.
    static func flush(config: SharedConfig, days: Int = 7, caller: UploadHealth.Caller, extent: Extent = .waiting,
                      heartbeat: HeartbeatMaker? = nil,
                      progress: UploadProgress = UploadProgress()) async throws -> Result {
        guard let family = config.family, let kid = config.kid else {
            progress.finish()
            return Result()
        }
        do {
            let make = heartbeat ?? { KidHeartbeat.fromExtension(kid: kid, config: config, backlog: $0) }
            let result = try await send(family: family, kid: kid, config: config, days: days, caller: caller,
                                        extent: extent, makeHeartbeat: make, progress: progress)
            noteHealth {
                progress.finish()
                return $0.succeeded(caller, at: Date())
            }
            return result
        } catch {
            let (step, records) = progress.current
            noteHealth {
                progress.finish()
                return $0.failed(caller, step: step, records: records, kind: kind(of: error),
                                 detail: String(describing: error), counted: progress.timedOut, at: Date())
            }
            throw error
        }
    }

    /// The extension stopped waiting for its upload after `wait`: notes where it was (`UploadHealth`), unless the
    /// upload has finished meanwhile. Under the same lock as the upload's own outcome, so a timeout is never recorded
    /// after the success that ended it.
    static func noteTimeout(_ progress: UploadProgress, after wait: TimeInterval) {
        noteHealth {
            guard !progress.isFinished else { return nil }
            progress.markTimedOut()
            let (step, records) = progress.current
            return $0.timedOut(.extension, step: step, records: records, after: wait, at: Date())
        }
    }

    /// For a bug report: whether uploads work, and what failed last.
    static func healthSummary(formatting date: (Date) -> String) -> String {
        (AppGroup.load(UploadHealth.self, from: AppGroup.uploadHealthURL) ?? UploadHealth()).summary(formatting: date)
    }

    /// Updates `UploadHealth`, and journals the note it returns.
    private static func noteHealth(_ change: (inout UploadHealth) -> String?) {
        let note = AppGroup.withLock("upload-health") { () -> String? in
            var health = AppGroup.load(UploadHealth.self, from: AppGroup.uploadHealthURL) ?? UploadHealth()
            let note = change(&health)
            AppGroup.save(health, to: AppGroup.uploadHealthURL)
            return note
        }
        if let note { try? AppGroup.journal.append(.note(note)) }
    }

    /// An error's kind, the same from one failure to the next: its domain and code (a CKError's code).
    private static func kind(of error: any Error) -> String {
        let error = error as NSError
        return "\(error.domain) \(error.code)"
    }

    private static func send(family: FamilyLocation, kid: Kid, config: SharedConfig, days: Int, caller: UploadHealth.Caller,
                             extent: Extent, makeHeartbeat: HeartbeatMaker, progress: UploadProgress) async throws -> Result {
        let store = CloudStore(family: family)
        let journal = AppGroup.journal
        let pending = journal.pending(days: days)
        let fires = fires(from: pending, kid: kid, epochID: config.epoch?.id, calendar: journal.calendar)
        let samples = AppGroup.samples.pending(limit: samplesPerUpload)
        let interval = extent == .everything ? 0 : EnergyLedger.uploadInterval
        let energy = EnergyMeter.pendingReports(kid: kid, interval: interval)
        let pickups = AppGroup.load(PickupOutbox.self, from: AppGroup.pickupsURL)?
            .due(now: Date(), interval: interval) ?? []
        // Also catches up a receipt whose upload failed, or that changed in the app.
        let pendingReceipt = KidSync.pendingReceipt(kid: kid.id)
        let sendsHeartbeat = extent != .waiting || !fires.isEmpty || !samples.samples.isEmpty || !energy.isEmpty || !pickups.isEmpty
            || pendingReceipt != nil || KidHeartbeat.load().isDue(now: Date())
        let heartbeat = sendsHeartbeat ? await makeHeartbeat(waiting(samples, caller: caller)) : nil
        let status = try statusRecords(heartbeat, pendingReceipt: pendingReceipt, in: store)
        // The heartbeat last: a long list goes in several requests, and it says what they leave waiting.
        let records = try fires.map { try $0.record(in: store.zoneID) }
            + energy.map { try $0.record(in: store.zoneID) } + pickups.map { try $0.record(in: store.zoneID) }
            + status.records
        // One request: a failure here may be any of these, not only the fires.
        progress.begin("fires and reports", records: records.count)
        try await store.save(records: records)
        EnergyMeter.markUploaded(energy)
        markSent(heartbeat, receipt: status.receipt)
        if !pickups.isEmpty {
            AppGroup.withLock("pickups") {
                var outbox = AppGroup.load(PickupOutbox.self, from: AppGroup.pickupsURL) ?? PickupOutbox()
                outbox.markUploaded(pickups, at: Date())
                AppGroup.save(outbox, to: AppGroup.pickupsURL)
            }
        }
        for (day, entries) in Dictionary(grouping: pending, by: { DayKey($0.at, calendar: journal.calendar) }) {
            try journal.markUploaded(entries.map(\.id), on: day)
        }

        // Items: nothing but the upload reads the outbox (`items.json` is the phone's list), so none is kept.
        var others = try await Outbox.send(AppGroup.newItems, ledger: AppGroup.newItemsLedger, versioned: true, date: nil,
                                           to: store, step: "new items", progress: progress)
        progress.begin("samples", records: samples.samples.count)
        try await store.save(samples.samples)
        try AppGroup.samples.markUploaded(samples)
        others += try await Outbox.send(AppGroup.requests, ledger: AppGroup.requestsLedger, date: { $0.at },
                                        to: store, step: "requests", progress: progress)
        others += try await Outbox.send(AppGroup.extraMinuteUses, ledger: AppGroup.extraMinuteUsesLedger, date: { $0.at },
                                        to: store, step: "extra minutes", progress: progress)
        others += try await Outbox.send(AppGroup.limitsReached, ledger: AppGroup.limitsReachedLedger, date: { $0.at },
                                        to: store, step: "limits reached", progress: progress)
        // Never old enough to drop: this phone shows the whole history too.
        others += try await Outbox.send(AppGroup.limitGoalDays, ledger: AppGroup.limitGoalDaysLedger,
                                        date: { _ in .distantFuture }, to: store, step: "limit goals", progress: progress)
        others += try await Outbox.send(AppGroup.selfGrants, ledger: AppGroup.selfGrantsLedger, date: { $0.at },
                                        to: store, step: "self-approvals", progress: progress)
        let alerts = try await Outbox.send(AppGroup.outbox, ledger: AppGroup.outboxLedger, date: { $0.at },
                                           to: store, step: "alerts", progress: progress)
        progress.begin("places", records: 0)
        others += try await sendPlaceEvents(kid: kid, store: store)

        // One more heartbeat, on its own, when the first can't stand: none went because only the steps after it had
        // something, it told parents of a backlog that has gone up since, or a policy or answer arrived meanwhile (or an
        // older heartbeat replaced one that said so).
        var last = heartbeat
        if heartbeat == nil && others + alerts > 0 || (heartbeat?.backlogCount ?? 0) >= HealthEvaluator.backlogWarning
            || KidSync.pendingReceipt(kid: kid.id) != nil {
            let waiting = waiting(AppGroup.samples.pending(limit: samplesPerUpload), caller: caller)
            last = await makeHeartbeat(waiting) ?? heartbeat
            if let last, last.at != heartbeat?.at {
                let status = try statusRecords(last, pendingReceipt: nil, in: store)
                progress.begin("heartbeat", records: status.records.count)
                try await store.save(records: status.records)
                markSent(last, receipt: status.receipt)
            }
        }
        return Result(fires: fires.count, samples: samples.samples.count, alerts: alerts, heartbeatAt: last?.at)
    }

    /// How much use a heartbeat should say waits, with `samples` about to go up right behind it: what earlier uploads
    /// left (`HeartbeatFile.leftBehind`), or everything when that's more than one upload takes. (The fires go in the
    /// heartbeat's own request.) The extension counts no further than one upload's worth, rather than read every day's
    /// file.
    private static func waiting(_ samples: SampleStore.Pending, caller: UploadHealth.Caller) -> Int {
        guard samples.samples.count >= samplesPerUpload else { return KidHeartbeat.load().leftBehind(samples.samples) }
        return caller == .app ? AppGroup.samples.pending().samples.count : samples.samples.count
    }

    /// The heartbeat's record, and its receipt's own one when parents weren't sent that receipt yet: parents' phones on
    /// builds from before heartbeats carried it read only that (`PolicyReceipt`). Without a heartbeat, `pendingReceipt`'s.
    private static func statusRecords(_ heartbeat: Heartbeat?, pendingReceipt: PolicyReceipt?, in store: CloudStore)
        throws -> (records: [CKRecord], receipt: PolicyReceipt?) {
        let receipt = heartbeat?.receipt ?? pendingReceipt
        var records: [CKRecord] = []
        if let receipt, !KidSync.isUploaded(receipt) { records.append(try receipt.record(in: store.zoneID)) }
        if let heartbeat { records.append(try heartbeat.record(in: store.zoneID)) }
        return (records, receipt)
    }

    private static func markSent(_ heartbeat: Heartbeat?, receipt: PolicyReceipt?) {
        if let receipt { KidSync.markReceiptUploaded(receipt) }
        if let heartbeat { KidHeartbeat.markSent(heartbeat) }
    }

    /// Where the phone was (PLAN.md §19), as soon as the app hears: iOS wakes it for a visit or a crossing for a few
    /// seconds, and the next minute of use may be hours away. Events from before uploads get the kid's id now. With a
    /// heartbeat, like every upload: a phone on the move and not in use isn't offline.
    static func flushPlaces(config: SharedConfig, heartbeat: @escaping HeartbeatMaker) async throws {
        guard let family = config.family, let kid = config.kid else { return }
        _ = try await sendPlaceEvents(kid: kid, store: CloudStore(family: family), heartbeat: heartbeat)
    }

    /// Returns how many went up.
    private static func sendPlaceEvents(kid: Kid, store: CloudStore, heartbeat: HeartbeatMaker? = nil) async throws -> Int {
        let events = AppGroup.placeEvents.readAll()
        let ledger = AppGroup.placeEventsLedger.readAll()
        let uploaded = Set(ledger)
        let pending = events.filter { !uploaded.contains($0.id) }.map { event in
            var event = event
            event.kidID = event.kidID ?? kid.id
            return event
        }
        if !pending.isEmpty {
            let beat = await heartbeat?(backlogCount())
            let status = try statusRecords(beat, pendingReceipt: nil, in: store)
            try await store.save(records: pending.map { try $0.record(in: store.zoneID) } + status.records)
            markSent(beat, receipt: status.receipt)
            try AppGroup.placeEventsLedger.append(contentsOf: pending.map(\.id))
        }
        // Kept by when the app heard of it, the later of its two times.
        Outbox.compact(AppGroup.placeEvents, ledger: AppGroup.placeEventsLedger, lines: events,
                       uploaded: ledger + pending.map(\.id), key: \.id, date: { $0.observedAt })
        return pending.count
    }

    /// How many samples one upload sends at most, oldest first (`SampleStore.pending`): one CloudKit request
    /// (`CloudStore.save`). The rest go with the next uploads. A backlog of thousands, sent at once, didn't finish within
    /// the extension's few seconds, so none of it was ever marked uploaded.
    static let samplesPerUpload = 350

    /// Total fires, and tracking starts as minute-0 fires. Item fires from the old per-app ladders are dropped.
    static func fires(from entries: [JournalEntry], kid: Kid, epochID: UUID?, calendar: Calendar) -> [UsageFire] {
        entries.compactMap { entry in
            let parsed = entry.isTrackingStart ? EventName.Parsed(itemID: nil, minute: 0) : entry.parsedEvent
            guard let parsed, parsed.itemID == nil else { return nil }
            return UsageFire(id: entry.id, kidID: kid.id, itemID: nil, minute: parsed.minute, firedAt: entry.at,
                             day: DayKey(entry.at, calendar: calendar), epochID: epochID)
        }
    }

    /// Re-sends today's and yesterday's tracking-start markers (idempotent). Markers journaled before they were
    /// synced never reached parents, who then draw catch-up bursts as real use.
    static func resendTrackingStarts(config: SharedConfig, now: Date = Date()) async throws {
        guard let family = config.family, let kid = config.kid else { return }
        let journal = AppGroup.journal
        let today = DayKey(now, calendar: journal.calendar)
        let starts = [today.adding(days: -1, calendar: journal.calendar), today]
            .flatMap { journal.entries(on: $0) }
            .filter(\.isTrackingStart)
            .map { UsageFire(id: $0.id, kidID: kid.id, itemID: nil, minute: 0, firedAt: $0.at,
                             day: DayKey($0.at, calendar: journal.calendar), epochID: nil) }
        try await CloudStore(family: family).save(starts)
    }

    static func backlogCount() -> Int {
        AppGroup.journal.pending().filter { $0.kind == .threshold }.count + AppGroup.samples.pending().samples.count
    }
}

/// Which step an upload is at and how many records it's sending: for the note when it fails, and for the extension,
/// which stops waiting after a few seconds while the upload goes on.
final class UploadProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var step = "preparing"
    private var records = 0
    private var finished = false
    private var didTimeOut = false

    func begin(_ step: String, records: Int) {
        lock.withLock {
            self.step = step
            self.records = records
        }
    }

    var current: (step: String, records: Int) {
        lock.withLock { (step, records) }
    }

    /// Set once the upload's outcome is recorded (`Uploader.flush`, under the "upload-health" lock), or when there
    /// was nothing to upload to.
    func finish() { lock.withLock { finished = true } }

    var isFinished: Bool { lock.withLock { finished } }

    /// The extension stopped waiting and counted this upload as failed: its own failure, if it comes, isn't counted
    /// again.
    func markTimedOut() { lock.withLock { didTimeOut = true } }

    var timedOut: Bool { lock.withLock { didTimeOut } }
}
