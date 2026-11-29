import Foundation
import ThymeCore

/// The Mac's own files, in Application Support/ScreenThymeMac: closed spans one file per day (JSON lines), what's
/// been uploaded, and a log of what the tracker saw.
enum MacStore {
    static let root = URL.applicationSupportDirectory.appending(path: "ScreenThymeMac")

    struct State: Codable {
        var kid: Kid?
        var family: FamilyLocation?
        var kidUploaded = false
        /// Item ids uploaded.
        var items: Set<UUID> = []
        /// Sample id → seconds uploaded, for the last two days.
        var samples: [UUID: Double] = [:]
        /// The last fire minute uploaded, by day.
        var fireMinutes: [String: Int] = [:]
        /// How the kid's samples are cut (`MacCloud.samplesVersion`); nil for the first builds', by hour.
        var samplesVersion: Int?
    }

    static func loadState() -> State {
        (try? Data(contentsOf: root.appending(path: "state.json")))
            .flatMap { try? JSONDecoder.thyme.decode(State.self, from: $0) } ?? State()
    }

    static func save(_ state: State) {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? JSONEncoder.thyme.encode(state).write(to: root.appending(path: "state.json"), options: .atomic)
    }

    static func append(_ spans: [ForegroundSpan]) {
        for (day, spans) in Dictionary(grouping: spans, by: { DayKey($0.start) }) {
            let lines = spans.compactMap { try? JSONEncoder.thyme.encode($0) }.map { $0 + Data("\n".utf8) }
            appendLines(Data(lines.joined()), to: spansURL(day))
        }
    }

    static func spans(on day: DayKey) -> [ForegroundSpan] {
        guard let data = try? Data(contentsOf: spansURL(day)) else { return [] }
        return data.split(separator: UInt8(ascii: "\n")).compactMap { try? JSONDecoder.thyme.decode(ForegroundSpan.self, from: $0) }
    }

    /// The open spans as last uploaded (open.json), so a run that ends without closing them doesn't lose what the
    /// server already has.
    static func saveOpen(_ spans: [ForegroundSpan]) {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? JSONEncoder.thyme.encode(spans).write(to: openURL, options: .atomic)
    }

    /// The last run's saved open spans, except any already closed into the day's file; removes them.
    static func takeOpen() -> [ForegroundSpan] {
        defer { try? FileManager.default.removeItem(at: openURL) }
        guard let data = try? Data(contentsOf: openURL),
              let open = try? JSONDecoder.thyme.decode([ForegroundSpan].self, from: data) else { return [] }
        return open.filter { span in
            !spans(on: DayKey(span.start)).contains {
                $0.kind == span.kind && $0.identifier == span.identifier && $0.start == span.start
            }
        }
    }

    private static var openURL: URL { root.appending(path: "open.json") }

    static func log(_ line: String) {
        let stamp = Date.now.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))
        appendLines(Data("\(stamp) \(line)\n".utf8), to: root.appending(path: "log.txt"))
    }

    private static func spansURL(_ day: DayKey) -> URL {
        root.appending(path: "Spans/\(day).jsonl")
    }

    private static func appendLines(_ data: Data, to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
    }
}
