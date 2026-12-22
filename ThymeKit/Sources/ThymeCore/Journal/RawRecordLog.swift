import Foundation

/// One family-zone record as CloudKit sent it: its name, type and JSON payload, or a deletion (no type).
public struct RawRecord: Codable, Sendable, Hashable {
    public var name: String
    /// Nil for a deletion.
    public var type: String?
    public var payload: Data?

    public init(name: String, type: String, payload: Data) {
        self.name = name
        self.type = type
        self.payload = payload
    }

    private init(deleting name: String) {
        self.name = name
    }

    public static func deletion(_ name: String) -> RawRecord {
        RawRecord(deleting: name)
    }

    public var isDeletion: Bool { type == nil }
}

/// Every family-zone record a phone has fetched, kept as it came (PLAN.md §4.4): when a new build changes the mirror's
/// stored types, it decodes these again on the phone instead of fetching the whole zone. An append-only file, rewritten
/// without the overwritten lines when it has grown to twice what it holds.
///
/// It's whole only from a full fetch on: `startFullFetch` before one, `markComplete` after, and only while every write
/// since reached the disk. It holds the zone as of the change token it notes after each kept fetch (`fetched(token:)`),
/// which `coverage(savedToken:)` compares with the one the phone saved.
public struct RawRecordLog: Sendable {
    public struct State: Codable, Sendable, Equatable {
        /// Emptied for a full fetch from scratch, which `markComplete` then ends.
        public var fullFetch = false
        /// Holds the whole zone: that full fetch ended.
        public var complete = false
        /// The change token (archived) the last kept fetch ended at.
        public var token: Data?
        /// Lines in the file, and records it held at the last rewrite.
        public var lines = 0
        public var live = 0
        /// What failed to reach the disk since the last full fetch began, leaving the log short of records: it isn't
        /// whole until the next full fetch.
        public var failure: String?
    }

    /// Whether the log can stand in for the zone (`coverage(savedToken:)`).
    public enum Coverage: Equatable, Sendable {
        /// The whole zone as of the change token the phone saved.
        case covers
        /// The whole zone as of `token`, its own, which isn't the one the phone saved: iOS ended the app between the
        /// two saves, one of them never reached the disk, or a build without the log fetched since. Rebuild from it
        /// and fetch on from `token`: the zone sends again whatever changed after it, and records are idempotent.
        case coversAt(token: Data)
        /// Not the whole zone, for `reason`: fetch it from scratch.
        case partial(reason: String)
    }

    public let directory: URL
    private var file: JSONLinesFile<RawRecord> { JSONLinesFile(url: directory.appending(path: "records.jsonl")) }
    private var stateURL: URL { directory.appending(path: "state.json") }

    public init(directory: URL) {
        self.directory = directory
    }

    public var state: State {
        (try? Data(contentsOf: stateURL)).flatMap { try? JSONDecoder.thyme.decode(State.self, from: $0) } ?? State()
    }

    /// Whether the log holds the whole zone as of the fetch that ended at `token`.
    public func covers(token: Data?) -> Bool {
        coverage(savedToken: token) == .covers
    }

    /// Whether the log holds the whole zone, and as of which change token, given the one the phone saved.
    public func coverage(savedToken: Data?) -> Coverage {
        let state = state
        guard state.complete else {
            if let failure = state.failure { return .partial(reason: failure) }
            return .partial(reason: state.fullFetch ? "its full fetch hasn't ended" : "it was never filled by a full fetch")
        }
        guard let token = state.token else { return .partial(reason: "it noted no change token") }
        return token == savedToken ? .covers : .coversAt(token: token)
    }

    /// A full fetch from scratch is filling it, with nothing lost so far: once it ends, the log holds the whole zone.
    public var isFilling: Bool {
        let state = state
        return state.fullFetch && !state.complete && state.failure == nil
    }

    /// Empties the log for a full fetch from scratch.
    public func startFullFetch() {
        try? FileManager.default.removeItem(at: directory)
        try? save(State(fullFetch: true))
    }

    /// Keeps a page of records. Returns what failed to reach the disk, if anything: the log then isn't whole until the
    /// next full fetch.
    @discardableResult
    public func append(_ records: [RawRecord]) -> [String] {
        guard !records.isEmpty else { return [] }
        var failures: [String] = []
        var state = state
        do {
            try file.append(contentsOf: records)
        } catch {
            // A record missing from the log would be missing from a rebuild: fetch from scratch next time instead.
            failures.append("keeping \(records.count) records failed: \(error.localizedDescription)")
            state.complete = false
            state.failure = state.failure ?? failures[0]
        }
        state.lines += records.count
        do {
            try save(state)
        } catch {
            failures.append("saving its state failed: \(error.localizedDescription)")
        }
        if state.lines > max(2 * state.live, state.live + 5000) { failures += compact() }
        return failures
    }

    /// A full fetch ended. One that began before the log was emptied for it (a build without the log started it), or
    /// lost a write on the way, left it partial.
    public func markComplete() {
        var state = state
        guard state.fullFetch, !state.complete, state.failure == nil else { return }
        state.complete = true
        try? save(state)
    }

    /// The token the fetch just kept ended at.
    public func fetched(token: Data?) {
        var state = state
        guard state.token != token else { return }
        state.token = token
        try? save(state)
    }

    /// The records it holds, the last version of each, without deleted ones, in the order last written.
    public func records() -> [RawRecord] {
        var latest: [String: (order: Int, record: RawRecord)] = [:]
        for (order, record) in file.readAll().enumerated() {
            latest[record.name] = (order, record)
        }
        return latest.values.filter { !$0.record.isDeletion }.sorted { $0.order < $1.order }.map(\.record)
    }

    /// The names of the records it holds, without deleted ones and those of `types`: read without decoding payloads,
    /// for a rebuild that fetches records again by name (`MirrorRebuild.byName`).
    public func names(excluding types: Set<String>) -> Set<String> {
        var latest: [String: String?] = [:]
        for line in JSONLinesFile<NameAndType>(url: file.url).readAll() { latest[line.name] = line.type }
        return Set(latest.compactMap { name, type in type.flatMap { types.contains($0) ? nil : name } })
    }

    private struct NameAndType: Codable, Sendable {
        var name: String
        var type: String?
    }

    /// Rewrites the file with only what it holds. Returns what failed, if anything.
    @discardableResult
    public func compact() -> [String] {
        let records = records()
        let encoder = JSONEncoder.thyme
        var data = Data()
        for record in records {
            guard let line = try? encoder.encode(record) else { continue }
            data.append(line)
            data.append(0x0A)
        }
        var failures: [String] = []
        var state = state
        do {
            try data.write(to: file.url, options: .atomic)
            state.lines = records.count
            state.live = records.count
        } catch {
            failures.append("rewriting its \(records.count) records failed: \(error.localizedDescription)")
            state.complete = false
            state.failure = state.failure ?? failures[0]
        }
        do {
            try save(state)
        } catch {
            failures.append("saving its state failed: \(error.localizedDescription)")
        }
        return failures
    }

    private func save(_ state: State) throws {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder.thyme.encode(state).write(to: stateURL, options: .atomic)
    }
}
