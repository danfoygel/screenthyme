import Foundation
import Testing
@testable import ThymeCore

/// The kid phone's outboxes stay small: samples a file per day (`SampleStore`), the others compacted
/// (`OutboxCompaction`), and `JSONLinesFile.rewrite` under the append lock.
struct OutboxStorageTests {
    let directory = FileManager.default.temporaryDirectory.appending(path: "outbox-\(UUID().uuidString)")
    let kid = UUID()

    func sample(_ day: DayKey, seconds: Double = 60) -> UsageSample {
        UsageSample(id: UUID(), kidID: kid, itemID: UUID(), day: day, start: day.start(in: utc),
                    end: day.start(in: utc).addingTimeInterval(seconds), seconds: seconds)
    }

    var legacy: SampleStore.Legacy {
        SampleStore.Legacy(samples: directory.appending(path: "samples.jsonl"),
                           ledger: directory.appending(path: "samples-uploaded.jsonl"))
    }

    var store: SampleStore { SampleStore(directory: directory.appending(path: "Samples"), legacy: legacy) }

    // MARK: - Samples by day

    @Test func samplesGoToTheirDaysFiles() throws {
        let yesterday = testDay.adding(days: -1, calendar: utc)
        let late = sample(yesterday)
        let first = sample(testDay)
        let second = sample(testDay)
        try store.append([first, late, second])
        #expect(store.days() == [yesterday, testDay])
        #expect(store.samples(on: testDay) == [first, second])
        #expect(store.samples(on: [testDay, yesterday]) == [late, first, second])
        #expect(store.samples(since: testDay) == [first, second])
        #expect(store.samples().count == 3)
    }

    @Test func pendingSkipsDaysAlreadyUploadedUntilTheyGrow() throws {
        let yesterday = testDay.adding(days: -1, calendar: utc)
        let old = sample(yesterday)
        let today = sample(testDay)
        try store.append([old, today])
        let pending = store.pending()
        #expect(Set(pending.samples) == [old, today])
        #expect(Set(pending.sizes.keys) == [yesterday, testDay])
        try store.markUploaded(pending)

        let next = sample(testDay)
        try store.append([next])
        let later = store.pending()
        #expect(later.samples == [next])
        // Yesterday's file is the size it was when found uploaded: not read again.
        #expect(Set(later.sizes.keys) == [testDay])
        try store.markUploaded(later)
        #expect(store.pending().samples.isEmpty)
        #expect(store.pending().sizes.isEmpty)
    }

    @Test func aSampleAppendedWhileUploadingStaysPending() throws {
        try store.append([sample(testDay)])
        let pending = store.pending()
        let meanwhile = sample(testDay)
        try store.append([meanwhile])
        try store.markUploaded(pending)
        #expect(store.pending().samples == [meanwhile])
    }

    @Test func theOldSingleFileMovesIntoDayFilesOnce() throws {
        let yesterday = testDay.adding(days: -1, calendar: utc)
        let sent = sample(yesterday)
        let unsent = sample(testDay)
        try JSONLinesFile<UsageSample>(url: legacy.samples).append(contentsOf: [sent, unsent])
        try JSONLinesFile<UUID>(url: legacy.ledger).append(sent.id)

        #expect(store.samples(on: yesterday) == [sent])
        #expect(store.samples(on: testDay) == [unsent])
        #expect(store.pending().samples == [unsent])
        #expect(!FileManager.default.fileExists(atPath: legacy.samples.path))
        #expect(!FileManager.default.fileExists(atPath: legacy.ledger.path))

        let new = sample(testDay)
        try store.append([new])
        #expect(store.samples(on: testDay) == [unsent, new])
    }

    @Test func aMoveStoppedPartwayFinishesWithoutDuplicates() throws {
        let first = sample(testDay)
        let second = sample(testDay)
        try JSONLinesFile<UsageSample>(url: legacy.samples).append(contentsOf: [first, second])
        try JSONLinesFile<UUID>(url: legacy.ledger).append(first.id)
        // A move that wrote the day's samples and its ledger, and was killed before removing the old file.
        let plain = SampleStore(directory: store.directory)
        try plain.append([first, second])
        try plain.ledger(for: testDay).append(first.id)

        #expect(store.samples(on: testDay) == [first, second])
        #expect(store.ledger(for: testDay).readAll() == [first.id])
        #expect(store.pending().samples == [second])
    }

    @Test func pendingStopsAtItsLimitAndLeavesTheRestForNextTime() throws {
        let twoDaysAgo = testDay.adding(days: -2, calendar: utc)
        let yesterday = testDay.adding(days: -1, calendar: utc)
        let old = [sample(twoDaysAgo), sample(twoDaysAgo)]
        let middle = [sample(yesterday), sample(yesterday), sample(yesterday)]
        let today = [sample(testDay)]
        try store.append(old + middle + today)

        let first = store.pending(limit: 3)
        // Oldest first; yesterday cut short isn't noted as done.
        #expect(first.samples == old + middle.prefix(1))
        #expect(Set(first.sizes.keys) == [twoDaysAgo])
        try store.markUploaded(first)

        let second = store.pending(limit: 3)
        #expect(second.samples == Array(middle.dropFirst()) + today)
        #expect(Set(second.sizes.keys) == [yesterday, testDay])
        try store.markUploaded(second)
        #expect(store.pending(limit: 3).samples.isEmpty)
    }

    @Test func withoutMovingOnUseTheOldFileWaitsForTheApp() throws {
        let old = sample(testDay)
        let uploaded = sample(testDay)
        try JSONLinesFile<UsageSample>(url: legacy.samples).append(contentsOf: [old, uploaded])
        try JSONLinesFile<UUID>(url: legacy.ledger).append(uploaded.id)
        // The extension: writes and reads day files only, and leaves the old file alone.
        let monitor = SampleStore(directory: store.directory, legacy: legacy, movesLegacyOnUse: false)
        let new = sample(testDay)
        try monitor.append([new])
        #expect(monitor.samples(on: testDay) == [new])
        #expect(monitor.pending().samples == [new])
        #expect(FileManager.default.fileExists(atPath: legacy.samples.path))
        try monitor.markUploaded(monitor.pending())

        // The app moves it later, beside what the extension wrote, and only the old unsent sample is still to go.
        monitor.moveLegacy()
        #expect(!FileManager.default.fileExists(atPath: legacy.samples.path))
        #expect(!FileManager.default.fileExists(atPath: legacy.ledger.path))
        #expect(Set(monitor.samples(on: testDay)) == [new, old, uploaded])
        #expect(monitor.pending().samples == [old])
    }

    @Test func aLedgerLeftBehindIsRemoved() throws {
        try JSONLinesFile<UUID>(url: legacy.ledger).append(UUID())
        #expect(store.days().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: legacy.ledger.path))
    }

    @Test func removeAllForgetsEveryDayAndTheOldFile() throws {
        try store.append([sample(testDay)])
        try JSONLinesFile<UsageSample>(url: legacy.samples).append(sample(testDay))
        store.removeAll()
        #expect(store.days().isEmpty)
        #expect(store.pending().samples.isEmpty)
    }

    // MARK: - Compaction

    func alert(daysAgo: Double, now: Date) -> AlertRecord {
        AlertRecord(kidID: kid, ruleID: nil, itemID: nil, at: now.addingTimeInterval(-daysAgo * 86_400), title: "t",
                    body: "b")
    }

    @Test func compactionDropsOnlyOldUploadedRecordsAndTheirLedgerLines() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let outbox = JSONLinesFile<AlertRecord>(url: directory.appending(path: "alerts.jsonl"))
        let ledger = JSONLinesFile<UUID>(url: directory.appending(path: "uploaded.jsonl"))
        let oldSent = alert(daysAgo: 40, now: now)
        let oldUnsent = alert(daysAgo: 40, now: now)
        let recentSent = alert(daysAgo: 2, now: now)
        try outbox.append(contentsOf: [oldSent, oldUnsent, recentSent])
        try ledger.append(contentsOf: [oldSent.id, recentSent.id])

        let cutoff = OutboxCompaction.cutoff(now: now)
        let plan = try OutboxCompaction.compact(outbox, ledger: ledger, key: \.id, isOld: { $0.at < cutoff })
        #expect(plan.records == [oldSent.id])
        #expect(outbox.readAll() == [oldUnsent, recentSent])
        #expect(ledger.readAll() == [recentSent.id])
        // What's left is as pending as before.
        #expect(OutboxPending.pending(outbox.readAll(), uploaded: ledger.readAll(), key: \.id) == [oldUnsent])
    }

    @Test func compactionOfVersionsKeepsANewerVersionStillToGo() throws {
        let firstSeen = Date(timeIntervalSince1970: 1_800_000_000)
        let sent = TrackedItem(kidID: kid, kind: .app, identifier: "com.example.sent", firstSeen: firstSeen)
        var changed = TrackedItem(kidID: kid, kind: .app, identifier: "com.example.changed", firstSeen: firstSeen)
        let outbox = JSONLinesFile<TrackedItem>(url: directory.appending(path: "items.jsonl"))
        let ledger = JSONLinesFile<UUID>(url: directory.appending(path: "items-uploaded.jsonl"))
        try outbox.append(contentsOf: [sent, changed])
        try ledger.append(contentsOf: [OutboxPending.version(of: sent), OutboxPending.version(of: changed)])
        changed.match = UUID()
        try outbox.append(changed)

        let plan = try OutboxCompaction.compact(outbox, ledger: ledger, key: OutboxPending.version, isOld: { _ in true })
        #expect(plan.records == [sent.id])
        let left = OutboxPending.pending(outbox.readAll(), uploaded: ledger.readAll(), key: OutboxPending.version)
        #expect(left.map(\.match) == [changed.match])
        #expect(!ledger.readAll().contains(OutboxPending.version(of: sent)))
    }

    @Test func planIsWorthItOnlyForEnoughLines() {
        var plan = OutboxCompaction.Plan()
        #expect(!plan.isWorthIt(of: 10))
        plan.lines = 3
        #expect(!plan.isWorthIt(of: 100))
        #expect(plan.isWorthIt(of: 6))
        plan.lines = 20
        #expect(plan.isWorthIt(of: 1000))
    }

    // MARK: - Rewrite

    @Test func rewriteKeepsLinesItCantReadAndAppendsGoToTheNewFile() throws {
        let file = JSONLinesFile<UUID>(url: directory.appending(path: "ids.jsonl"))
        let drop = UUID()
        let keep = UUID()
        try file.append(contentsOf: [drop, keep])
        let handle = try FileHandle(forWritingTo: file.url)
        handle.seekToEndOfFile()
        handle.write(Data("\"torn".utf8))
        try handle.close()

        #expect(try file.rewrite { $0 != drop } == 1)
        #expect(file.readAll() == [keep])
        let text = try String(contentsOf: file.url, encoding: .utf8)
        #expect(text.hasSuffix("\"torn\n"))
        let later = UUID()
        try file.append(later)
        #expect(file.readAll() == [keep, later])
        // Nothing to drop leaves the file alone; no file, nothing happens.
        #expect(try file.rewrite { _ in true } == 0)
        #expect(try JSONLinesFile<UUID>(url: directory.appending(path: "none.jsonl")).rewrite { _ in false } == 0)
    }

    @Test func anAppendHeldOpenAcrossARewriteLandsInTheNewFile() throws {
        let file = JSONLinesFile<UUID>(url: directory.appending(path: "ids.jsonl"))
        let first = UUID()
        try file.append(first)
        // Concurrent appends and rewrites: every append survives.
        let appended = (0..<200).map { _ in UUID() }
        DispatchQueue.concurrentPerform(iterations: appended.count) { index in
            if index % 10 == 0 { _ = try? file.rewrite { $0 != first } }
            try? file.append(appended[index])
        }
        #expect(Set(file.readAll()) == Set(appended))
    }
}
