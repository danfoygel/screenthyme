import Foundation

/// One kid's records of one day in a parent's mirror (fires, samples, pickups, place events): JSON lines, appended to
/// as records arrive. A sync never reads or rewrites a day's file to add to it: a page of a catch-up writes just its
/// own records. Fires, samples and place events never change once made; a record that's saved again (a day's pickup
/// report) is appended again, and the last copy wins.
///
/// Older builds kept each day as one JSON array (`<day>.json`, rewritten whole for every page). Loading converts
/// one, and rewrites a file whose copies have piled up (a re-fetch of the whole zone appends everything again).
public struct DayRecordFile<Value: Codable & Sendable & Identifiable>: Sendable where Value.ID == UUID {
    /// The file's path without its extension: `<directory>/<kid>/<day>`.
    public let base: URL

    public init(base: URL) {
        self.base = base
    }

    public var linesURL: URL { base.appendingPathExtension("jsonl") }
    var arrayURL: URL { base.appendingPathExtension("json") }

    /// Lines beyond twice the records (and this many more) trigger a rewrite at the next load.
    static var slack: Int { 100 }

    public func append(_ values: [Value]) throws {
        try JSONLinesFile<Value>(url: linesURL).append(contentsOf: values)
    }

    /// The day's records, the last copy of each.
    public func load() -> [UUID: Value] {
        let (values, array, lines) = contents()
        if let array {
            // The array goes only once every record in it reads back from the lines.
            if rewrite(values) {
                let readBack = Set(JSONLinesFile<Value>(url: linesURL).readAll().map(\.id))
                if array.allSatisfy({ readBack.contains($0.id) }) { try? FileManager.default.removeItem(at: arrayURL) }
            }
        } else if lines > max(2 * values.count, values.count + Self.slack) {
            rewrite(values)
        }
        return values
    }

    /// The day's records, the last copy of each, as `load` gives them but never rewriting the file: for reading off
    /// the thread that appends to it (the family Categories screen's year), where a rewrite could drop an append.
    public func read() -> [UUID: Value] {
        contents().values
    }

    /// The records, the older build's array if there is one, and how many lines there are.
    private func contents() -> (values: [UUID: Value], array: [Value]?, lines: Int) {
        var values: [UUID: Value] = [:]
        let array = (try? Data(contentsOf: arrayURL)).flatMap { try? JSONDecoder.thyme.decode([Value].self, from: $0) }
        for value in array ?? [] { values[value.id] = value }
        // Lines are newer than the array they replaced.
        let lines = JSONLinesFile<Value>(url: linesURL).readAll()
        for value in lines { values[value.id] = value }
        return (values, array, lines.count)
    }

    /// Replaces the lines with one copy of each record. False when it couldn't.
    @discardableResult
    func rewrite(_ values: [UUID: Value]) -> Bool {
        let encoder = JSONEncoder.thyme
        var data = Data()
        for value in values.values {
            guard let line = try? encoder.encode(value) else { return false }
            data.append(line)
            data.append(0x0A)
        }
        do {
            try FileManager.default.createDirectory(at: base.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: linesURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// The day a file in a kid's directory holds, in either format: `2026-12-14.jsonl` or `2026-12-14.json`.
    public static func day(fromFileName name: String) -> DayKey? {
        for suffix in [".jsonl", ".json"] where name.hasSuffix(suffix) {
            return DayKey(string: String(name.dropLast(suffix.count)))
        }
        return nil
    }
}
