import Foundation

/// An append-only file of one JSON object per line, safe to share between the app and the monitor extension.
/// Appends take an exclusive `flock` and fsync before returning, so a fire survives the extension being killed.
/// A torn last line (killed mid-write) is skipped on read, and the next append starts a new line after it rather than
/// joining it (which would lose the appended record too).
///
/// `rewrite(keeping:)` replaces the file under the same lock (an outbox's compaction). An append that waited for that
/// lock finds its descriptor no longer names the file, and opens the new one: nothing is appended to the old copy.
public struct JSONLinesFile<Element: Codable & Sendable>: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func append(_ element: Element) throws {
        try append(contentsOf: [element])
    }

    public func append(contentsOf elements: [Element]) throws {
        guard !elements.isEmpty else { return }
        let encoder = JSONEncoder.thyme
        var data = Data()
        for element in elements {
            data.append(try encoder.encode(element))
            data.append(0x0A)
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // A rewrite (or a deletion) can replace the file while this waits for the lock: then open it again.
        for attempt in 0..<Self.lockAttempts {
            // Read too: `endsWithNewline` reads the last byte, which a write-only descriptor can't. Should that open
            // ever fail, append write-only as before, without the check.
            var readable = true
            var fd = open(url.path, O_RDWR | O_APPEND | O_CREAT, 0o644)
            if fd < 0 {
                readable = false
                fd = open(url.path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
            }
            guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
            defer { close(fd) }
            flock(fd, LOCK_EX)
            defer { flock(fd, LOCK_UN) }
            // The last attempt appends regardless, as before rewrites existed.
            guard isCurrent(fd) || attempt == Self.lockAttempts - 1 else { continue }
            var line = data
            if readable, !endsWithNewline(fd) { line.insert(0x0A, at: 0) }
            let written = line.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            guard written == line.count else { throw CocoaError(.fileWriteUnknown) }
            fsync(fd)
            return
        }
    }

    static var lockAttempts: Int { 5 }

    /// Whether `fd` is still the file at `url`: not replaced by a rewrite or deleted since it was opened.
    private func isCurrent(_ fd: Int32) -> Bool {
        var open = stat()
        var named = stat()
        guard fstat(fd, &open) == 0, stat(url.path, &named) == 0 else { return false }
        return open.st_ino == named.st_ino && open.st_dev == named.st_dev
    }

    /// Whether the file is empty or its last byte ends a line. Call under the lock.
    private func endsWithNewline(_ fd: Int32) -> Bool {
        let size = lseek(fd, 0, SEEK_END)
        guard size > 0 else { return true }
        var last: UInt8 = 0
        return pread(fd, &last, 1, size - 1) == 1 && last == 0x0A
    }

    public func readAll() -> [Element] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return Self.decode(data)
    }

    /// The records in the file's last `maxBytes` (whole lines only): the latest ones, without reading a long file whole.
    public func readTail(maxBytes: Int) -> [Element] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return [] }
        let start = size > UInt64(maxBytes) ? size - UInt64(maxBytes) : 0
        guard (try? handle.seek(toOffset: start)) != nil, var data = try? handle.readToEnd() else { return [] }
        // Started inside a line: drop what's before its end.
        if start > 0, let newline = data.firstIndex(of: 0x0A) { data = data[data.index(after: newline)...] }
        return Self.decode(Data(data))
    }

    static func decode(_ data: Data) -> [Element] {
        let decoder = JSONDecoder.thyme
        return data.split(separator: 0x0A).compactMap { try? decoder.decode(Element.self, from: $0) }
    }

    /// Replaces the file without the lines `drop` picks, under the lock appends take, so no append is lost.
    /// `drop` gets the file's records as they are under that lock, and returns the indices of those to drop. Lines
    /// that don't decode (a torn line, or one from a newer build) are kept as they are. Returns how many lines went;
    /// the file is untouched when none did, or when there's no file.
    @discardableResult
    public func rewrite(dropping drop: ([Element]) -> Set<Int>) throws -> Int {
        for _ in 0..<Self.lockAttempts {
            let fd = open(url.path, O_RDWR)
            guard fd >= 0 else { return 0 }
            defer { close(fd) }
            flock(fd, LOCK_EX)
            defer { flock(fd, LOCK_UN) }
            guard isCurrent(fd) else { continue }
            guard let data = try? Data(contentsOf: url) else { return 0 }
            let decoder = JSONDecoder.thyme
            let lines = data.split(separator: 0x0A).map { line in (line, try? decoder.decode(Element.self, from: line)) }
            let elements = lines.compactMap(\.1)
            let dropped = drop(elements)
            guard !dropped.isEmpty else { return 0 }
            var kept = Data()
            var index = 0
            for (line, element) in lines {
                if element != nil {
                    defer { index += 1 }
                    if dropped.contains(index) { continue }
                }
                kept.append(line)
                kept.append(0x0A)
            }
            try replace(with: kept)
            return dropped.count
        }
        return 0
    }

    /// Replaces the file without the lines `keep` returns false for (`rewrite(dropping:)`).
    @discardableResult
    public func rewrite(keeping keep: (Element) -> Bool) throws -> Int {
        try rewrite { elements in Set(elements.indices.filter { !keep(elements[$0]) }) }
    }

    /// Writes `data` beside the file, then moves it over the file. Call under the lock.
    private func replace(with data: Data) throws {
        let temporary = url.deletingLastPathComponent().appending(path: ".\(url.lastPathComponent).\(UUID().uuidString)")
        let fd = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        let written = data.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        fsync(fd)
        close(fd)
        guard written == data.count, rename(temporary.path, url.path) == 0 else {
            unlink(temporary.path)
            throw CocoaError(.fileWriteUnknown)
        }
    }
}

extension JSONEncoder {
    /// Shared format for every file and trace: ISO 8601 dates in whole milliseconds, sorted keys. A date read back
    /// and saved again stays the same.
    public static var thyme: JSONEncoder {
        let encoder = JSONEncoder()
        let format = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            // The format cuts to the millisecond, and a whole one can be stored as a hair less: a quarter of one more
            // keeps it from losing a millisecond.
            try container.encode(format.format(date.wholeMilliseconds.addingTimeInterval(0.00025)))
        }
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}

extension JSONDecoder {
    public static var thyme: JSONDecoder {
        let decoder = JSONDecoder()
        // Made once per decoder, not per date: a file's lines are decoded with one decoder.
        let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        let plain = Date.ISO8601FormatStyle()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            if let date = (try? fractional.parse(string)) ?? (try? plain.parse(string)) {
                return date.wholeMilliseconds
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Bad date \(string)")
        }
        return decoder
    }
}
