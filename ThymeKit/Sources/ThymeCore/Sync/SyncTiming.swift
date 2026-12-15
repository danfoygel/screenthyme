import Foundation

/// Why a family fetch ran, for the sync log.
public enum SyncReason: String, Sendable {
    /// The app launched or came to the foreground.
    case launch
    /// A silent push.
    case push
    /// A background refresh task.
    case background
    /// The 30-second poll while a parent's app is open.
    case poll
    /// Anything else: pull to refresh, a screen's own refresh, a kid's phone after an upload.
    case other
}

/// One family fetch's timing, written to the app's sync log (Application Support/sync-diagnostics.txt): where a slow
/// catch-up's time goes. Each page's time is split into waiting for CloudKit, decoding its records, and keeping it, which
/// includes waiting for the main thread; of keeping, `ingest` is the mirror's own work.
public struct SyncTiming: Sendable {
    public struct Page: Sendable, Equatable {
        public var records: Int
        public var fires: Int
        public var samples: Int
        /// The records' payloads, as kept in the raw record log.
        public var bytes: Int
        /// From asking CloudKit for the page to having it.
        public var cloudKit: Duration
        /// Decoding its records, off the main thread.
        public var decode: Duration
        /// From having decoded it to having kept it and saved the change token, waiting for the main thread included.
        public var keeping: Duration
        /// Of `keeping`, the mirror's ingest. Zero when the fetch keeps everything only at its end.
        public var ingest: Duration

        public init(records: Int, fires: Int, samples: Int, bytes: Int, cloudKit: Duration, decode: Duration,
                    keeping: Duration, ingest: Duration) {
            self.records = records
            self.fires = fires
            self.samples = samples
            self.bytes = bytes
            self.cloudKit = cloudKit
            self.decode = decode
            self.keeping = keeping
            self.ingest = ingest
        }
    }

    public var reason: SyncReason
    public var startedAt: Date
    /// The last fetch that succeeded before this one.
    public var lastSyncAt: Date?
    public var inForeground: Bool
    public private(set) var pages: [Page] = []
    /// From the start to the first page kept.
    public private(set) var firstPageAfter: Duration?

    public init(reason: SyncReason, startedAt: Date, lastSyncAt: Date?, inForeground: Bool) {
        self.reason = reason
        self.startedAt = startedAt
        self.lastSyncAt = lastSyncAt
        self.inForeground = inForeground
    }

    /// Notes a page kept `elapsed` after the start.
    public mutating func add(_ page: Page, elapsed: Duration) {
        pages.append(page)
        if firstPageAfter == nil { firstPageAfter = elapsed }
    }

    public var records: Int { pages.reduce(0) { $0 + $1.records } }

    public func startLine() -> String {
        let gap = lastSyncAt.map { "last sync \(Self.span(startedAt.timeIntervalSince($0))) ago" } ?? "never synced"
        return "fetch (\(reason.rawValue), \(inForeground ? "foreground" : "background")): \(gap)"
    }

    /// Page `index` (from 0).
    public func pageLine(_ index: Int) -> String {
        let page = pages[index]
        let other = page.records - page.fires - page.samples
        return "  page \(index + 1): \(page.records) records (\(page.fires) fires, \(page.samples) samples, \(other) other), "
            + "\(Self.kilobytes(page.bytes)), CloudKit \(Self.seconds(page.cloudKit)), decode \(Self.seconds(page.decode)), "
            + "keeping \(Self.seconds(page.keeping)) (ingest \(Self.seconds(page.ingest)))"
    }

    /// The fetch's end, `total` after the start. `before` is the work ahead of the fetch (retrying parents' saves),
    /// `atEnd` the ingest of a fetch kept only at its end, and `after` the rest of the refresh.
    public func endLine(outcome: String, total: Duration, before: Duration, atEnd: Duration, after: Duration,
                        mainThread: MainThreadLag) -> String {
        let cloudKit = pages.reduce(Duration.zero) { $0 + $1.cloudKit }
        let decode = pages.reduce(Duration.zero) { $0 + $1.decode }
        let keeping = pages.reduce(Duration.zero) { $0 + $1.keeping }
        let ingest = pages.reduce(Duration.zero) { $0 + $1.ingest }
        let bytes = pages.reduce(0) { $0 + $1.bytes }
        var parts = [
            "\(pages.count) \(pages.count == 1 ? "page" : "pages"), \(records) records, \(Self.kilobytes(bytes))",
            "CloudKit \(Self.seconds(cloudKit))",
            "decode \(Self.seconds(decode))",
            "keeping \(Self.seconds(keeping)) (ingest \(Self.seconds(ingest)))",
        ]
        if atEnd > .zero { parts.append("ingest at end \(Self.seconds(atEnd))") }
        parts.append("before \(Self.seconds(before)), after \(Self.seconds(after))")
        if let firstPageAfter { parts.append("first page kept at \(Self.seconds(firstPageAfter))") }
        parts.append(mainThread.summary)
        return "fetch \(outcome) in \(Self.seconds(total)): " + parts.joined(separator: "; ")
    }

    public static func seconds(_ duration: Duration) -> String {
        String(format: "%.2f s", duration.seconds)
    }

    static func kilobytes(_ bytes: Int) -> String {
        bytes >= 1_000_000 ? String(format: "%.1f MB", Double(bytes) / 1e6) : "\(bytes / 1000) KB"
    }

    /// "3 m 5 s", "23 h 12 m", "2 d 4 h".
    static func span(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval.rounded()))
        let (days, hours, minutes, seconds) = (total / 86_400, total % 86_400 / 3600, total % 3600 / 60, total % 60)
        if days > 0 { return "\(days) d \(hours) h" }
        if hours > 0 { return "\(hours) h \(minutes) m" }
        if minutes > 0 { return "\(minutes) m \(seconds) s" }
        return "\(seconds) s"
    }
}

/// How long the main thread kept a probe waiting while a fetch ran: a long stall is a frozen screen.
public struct MainThreadLag: Sendable, Equatable {
    /// Waits from this long on count as stalls.
    public static let stall: Duration = .milliseconds(100)

    public private(set) var longest: Duration = .zero
    /// The stalls added up, and how many there were.
    public private(set) var stalled: Duration = .zero
    public private(set) var stalls = 0

    public init() {}

    public mutating func note(_ wait: Duration) {
        longest = max(longest, wait)
        guard wait >= Self.stall else { return }
        stalled += wait
        stalls += 1
    }

    public var summary: String {
        guard stalls > 0 else { return "main thread never stalled" }
        return "main thread stalled \(stalls) \(stalls == 1 ? "time" : "times") for \(SyncTiming.seconds(stalled)), "
            + "longest \(SyncTiming.seconds(longest))"
    }
}

extension Duration {
    /// In seconds, as a Double.
    public var seconds: Double {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
