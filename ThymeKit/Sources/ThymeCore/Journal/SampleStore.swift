import Foundation

/// A kid phone's usage samples (`UsageSample`), one JSONL file per day (`samples-<day>.jsonl`, by the sample's own
/// `day`) with a ledger of the ids uploaded beside it (`uploaded-<day>.jsonl`), like the journal. Readers read only the
/// days they need. An upload reads only days with samples still to go: `done.json` notes, for each day found fully
/// uploaded, the size its file had then, and a day whose file is still that size is skipped without reading it.
///
/// Days are kept: the kid's Apps screen and an app's details draw a year's (and all time's) heat map from them.
///
/// Builds before it kept every sample in one file, with one ledger (`legacy`), read and decoded whole at every upload;
/// the first use moves them into day files, once, under the store's lock. Not in the monitor extension
/// (`movesLegacyOnUse` false): a large old file read whole there runs it out of memory at every wake, before it rolls
/// the wake alarm or uploads. There it writes and reads day files only, and the app moves the old file (`moveLegacy`).
public struct SampleStore: Sendable {
    public struct Legacy: Sendable {
        public var samples: URL
        public var ledger: URL

        public init(samples: URL, ledger: URL) {
            self.samples = samples
            self.ledger = ledger
        }
    }

    public let directory: URL
    public let legacy: Legacy?
    /// Whether reading or writing moves the old single file first. When false, the old file waits for `moveLegacy`,
    /// and its samples aren't read (nor uploaded) until then.
    public let movesLegacyOnUse: Bool

    public init(directory: URL, legacy: Legacy? = nil, movesLegacyOnUse: Bool = true) {
        self.directory = directory
        self.legacy = legacy
        self.movesLegacyOnUse = movesLegacyOnUse
    }

    public func append(_ samples: [UsageSample]) throws {
        guard !samples.isEmpty else { return }
        migrateIfNeeded()
        var days: [DayKey] = []
        var byDay: [DayKey: [UsageSample]] = [:]
        for sample in samples {
            if byDay[sample.day] == nil { days.append(sample.day) }
            byDay[sample.day, default: []].append(sample)
        }
        for day in days {
            try file(for: day).append(contentsOf: byDay[day] ?? [])
        }
    }

    /// One day's samples, in the order they were written, without refetches (`UsageSample.latestPerStart`). An upload
    /// (`pending`) sends them all.
    public func samples(on day: DayKey) -> [UsageSample] {
        migrateIfNeeded()
        return UsageSample.latestPerStart(file(for: day).readAll())
    }

    /// These days' samples, oldest day first.
    public func samples(on days: some Sequence<DayKey>) -> [UsageSample] {
        Set(days).sorted().flatMap(samples(on:))
    }

    /// The samples of the days from `first` on (every day when nil), oldest day first.
    public func samples(since first: DayKey? = nil) -> [UsageSample] {
        days().filter { day in first.map { day >= $0 } ?? true }.flatMap(samples(on:))
    }

    /// The days with a samples file, oldest first.
    public func days() -> [DayKey] {
        migrateIfNeeded()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.compactMap { name in
            guard name.hasPrefix("samples-"), name.hasSuffix(".jsonl") else { return nil }
            return DayKey(string: String(name.dropFirst(8).dropLast(6)))
        }.sorted()
    }

    /// Samples not yet uploaded, and what to note once they are (`markUploaded`).
    public struct Pending: Sendable {
        public var samples: [UsageSample] = []
        /// Each day read, with its file's size: all of that is uploaded once `samples` are.
        var sizes: [DayKey: Int] = [:]
    }

    /// The samples the ledgers don't list, oldest day first, reading only days not found fully uploaded at their
    /// file's present size. At most `limit` of them (all when nil), so a backlog goes up over several uploads: a day
    /// cut short isn't noted as done, and the next upload reads it again.
    public func pending(limit: Int? = nil) -> Pending {
        migrateIfNeeded()
        let done = loadDone()
        var pending = Pending()
        for day in days() {
            if let limit, pending.samples.count >= limit { break }
            let url = file(for: day).url
            if let size = Self.size(of: url), done[day.description] == size { continue }
            guard let data = try? Data(contentsOf: url) else { continue }
            let uploaded = Set(ledger(for: day).readAll())
            let daySamples = JSONLinesFile<UsageSample>.decode(data).filter { !uploaded.contains($0.id) }
            if let limit, pending.samples.count + daySamples.count > limit {
                pending.samples += daySamples.prefix(limit - pending.samples.count)
                break
            }
            pending.samples += daySamples
            pending.sizes[day] = data.count
        }
        return pending
    }

    /// The pending samples went up: lists them in their days' ledgers, and notes the days read as done at the size
    /// they were read (a day appended to since is read again).
    public func markUploaded(_ pending: Pending) throws {
        var byDay: [DayKey: [UUID]] = [:]
        for sample in pending.samples { byDay[sample.day, default: []].append(sample.id) }
        for (day, ids) in byDay { try ledger(for: day).append(contentsOf: ids) }
        guard !pending.sizes.isEmpty else { return }
        // Another process may note days at once: a note lost here only means a day is read once more.
        var done = loadDone()
        for (day, size) in pending.sizes { done[day.description] = size }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder.thyme.encode(done).write(to: doneURL, options: .atomic)
    }

    /// Deletes every sample, the old single file's too.
    public func removeAll() {
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: directory)
        if let legacy {
            try? fileManager.removeItem(at: legacy.samples)
            try? fileManager.removeItem(at: legacy.ledger)
        }
    }

    func file(for day: DayKey) -> JSONLinesFile<UsageSample> {
        JSONLinesFile(url: directory.appending(path: "samples-\(day).jsonl"))
    }

    func ledger(for day: DayKey) -> JSONLinesFile<UUID> {
        JSONLinesFile(url: directory.appending(path: "uploaded-\(day).jsonl"))
    }

    var doneURL: URL { directory.appending(path: "done.json") }

    private func loadDone() -> [String: Int] {
        (try? Data(contentsOf: doneURL)).flatMap { try? JSONDecoder.thyme.decode([String: Int].self, from: $0) } ?? [:]
    }

    private static func size(of url: URL) -> Int? {
        var info = stat()
        return stat(url.path, &info) == 0 ? Int(info.st_size) : nil
    }

    // MARK: - The single file of builds before

    /// Moves the old file first, unless this process leaves that to the app (`movesLegacyOnUse`).
    func migrateIfNeeded() {
        guard movesLegacyOnUse else { return }
        moveLegacy()
    }

    /// Moves the old single file's samples into day files, with their ledger entries, under the store's lock. Safe
    /// to repeat after it stopped partway (killed), and beside samples written to day files meanwhile: a day file gets
    /// only samples it doesn't have yet, and the old file goes last. Reads the old file whole: the app's to run, never
    /// the extension's.
    public func moveLegacy() {
        guard let legacy else { return }
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: legacy.samples.path) || fileManager.fileExists(atPath: legacy.ledger.path)
        else { return }
        withLock {
            guard fileManager.fileExists(atPath: legacy.samples.path) else {
                // The samples moved and the ledger's removal didn't happen.
                try? fileManager.removeItem(at: legacy.ledger)
                return
            }
            try? migrate(legacy)
        }
    }

    private func migrate(_ legacy: Legacy) throws {
        let samples = JSONLinesFile<UsageSample>(url: legacy.samples).readAll()
        let uploaded = Set(JSONLinesFile<UUID>(url: legacy.ledger).readAll())
        for (day, daySamples) in Dictionary(grouping: samples, by: \.day) {
            let file = file(for: day)
            let have = Set(file.readAll().map(\.id))
            try file.append(contentsOf: daySamples.filter { !have.contains($0.id) })
            let ledger = ledger(for: day)
            let listed = Set(ledger.readAll())
            try ledger.append(contentsOf: daySamples.map(\.id).filter { uploaded.contains($0) && !listed.contains($0) })
        }
        // Samples first: a ledger left behind is removed next time, while samples without their ledger would all
        // go up again.
        try FileManager.default.removeItem(at: legacy.samples)
        try? FileManager.default.removeItem(at: legacy.ledger)
    }

    /// An exclusive `flock` on a file in the store's directory, across the app and the extension.
    private func withLock(_ body: () -> Void) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fd = open(directory.appending(path: ".lock").path, O_RDWR | O_CREAT, 0o644)
        if fd >= 0 { flock(fd, LOCK_EX) }
        defer {
            if fd >= 0 {
                flock(fd, LOCK_UN)
                close(fd)
            }
        }
        body()
    }
}
