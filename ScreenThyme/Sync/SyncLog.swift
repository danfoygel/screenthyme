import Foundation
import ThymeCore
import UIKit

/// Development: each family fetch's timing (`SyncTiming`) in Application Support/sync-diagnostics.txt, kept across
/// launches, to pull off a phone with `Tools/phones.sh pull <phone> app`. A fetch that brought nothing and was quick (the
/// open app's 30-second poll, mostly) isn't written.
@MainActor
final class SyncLog {
    static let shared = SyncLog()

    /// A fetch this long is written even when it brought nothing.
    private static let slow: Duration = .seconds(2)
    /// Past this size, the file is cut to its newer half when a fetch starts.
    private static let maxBytes = 400_000
    /// Local time, with its offset.
    private static let stamp = Date.ISO8601FormatStyle(timeZone: .current)

    private let url = URL.applicationSupportDirectory.appending(path: "sync-diagnostics.txt")
    private let clock = ContinuousClock()
    private var timing: SyncTiming?
    private var startedAt: ContinuousClock.Instant?
    private var startWritten = false
    /// The ingest of the page being kept, noted by the page's keeper before the fetcher reports the page.
    private var pageIngest: Duration = .zero
    private var lag = MainThreadLag()
    private var probe: Task<Void, Never>?

    func begin(_ reason: SyncReason, lastSyncAt: Date?) {
        trimIfLarge()
        let inForeground = UIApplication.shared.applicationState != .background
        timing = SyncTiming(reason: reason, startedAt: Date(), lastSyncAt: lastSyncAt, inForeground: inForeground)
        startedAt = clock.now
        startWritten = false
        pageIngest = .zero
        lag = MainThreadLag()
        startProbe()
    }

    /// A fetch didn't start because another is running.
    func skipped(_ reason: SyncReason) {
        guard reason != .poll else { return }
        let running = startedAt.map { " (started \(SyncTiming.seconds(clock.now - $0)) ago)" } ?? ""
        write("fetch (\(reason.rawValue)) skipped: one is running\(running)")
    }

    /// A line of its own: how the mirror was rebuilt, or what its raw records failed to keep (`FamilyData`).
    func note(_ line: String) {
        write(line)
    }

    func noteIngest(_ duration: Duration) {
        pageIngest = duration
    }

    func page(_ batch: IngestBatch, cloudKit: Duration, decode: Duration, keeping: Duration) {
        guard var timing, let startedAt else { return }
        let page = SyncTiming.Page(records: batch.raw.count, fires: batch.fires.count, samples: batch.samples.count,
                                   bytes: batch.raw.reduce(0) { $0 + ($1.payload?.count ?? 0) },
                                   cloudKit: cloudKit, decode: decode, keeping: keeping, ingest: pageIngest)
        pageIngest = .zero
        timing.add(page, elapsed: clock.now - startedAt)
        self.timing = timing
        guard page.records > 0 else { return }
        writeStart()
        write(timing.pageLine(timing.pages.count - 1))
    }

    /// The fetch ended. `before`: the work ahead of the fetch; `atEnd`: the ingest of a fetch kept only at its end;
    /// `after`: the rest of the refresh. Nil when it didn't get that far.
    func end(_ outcome: String, before: Duration?, atEnd: Duration?, after: Duration?) {
        probe?.cancel()
        probe = nil
        guard let timing, let startedAt else { return }
        self.timing = nil
        self.startedAt = nil
        let total = clock.now - startedAt
        guard timing.records > 0 || total >= Self.slow || outcome != "done" else { return }
        writeStart(timing)
        write(timing.endLine(outcome: outcome, total: total, before: before ?? .zero, atEnd: atEnd ?? .zero,
                             after: after ?? .zero, mainThread: lag))
    }

    // MARK: - Main thread

    /// Asks the main thread for a moment every 50 ms while a fetch runs, noting how long each ask waited. Only while
    /// the app is active: a suspended app's wait isn't a frozen screen.
    private func startProbe() {
        probe?.cancel()
        let clock = clock
        probe = Task.detached(priority: .userInitiated) { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                let asked = clock.now
                await MainActor.run {
                    guard UIApplication.shared.applicationState == .active else { return }
                    self?.lag.note(clock.now - asked)
                }
            }
        }
    }

    // MARK: - File

    private func writeStart(_ timing: SyncTiming? = nil) {
        guard !startWritten, let timing = timing ?? self.timing else { return }
        startWritten = true
        write(timing.startLine())
    }

    private func write(_ line: String) {
        let data = Data("\(Self.stamp.format(Date())) \(line)\n".utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url)
        }
    }

    private func trimIfLarge() {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int,
              size > Self.maxBytes, let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
        let kept = lines.suffix(lines.count / 2).joined(separator: "\n") + "\n"
        try? kept.write(to: url, atomically: true, encoding: .utf8)
    }
}
