import Foundation
import ThymeCore

// Subcommands, for files that `Tools/phones.sh pull` copies off a phone: they decode with the app's own types, so a
// question about a phone's state needs no throwaway script. Ids in the output carry their names when known.
//
//   thyme-inspect mirror <FamilyData dir> [kid]     kids, phones' builds, last heartbeats; with a kid, their policy
//   thyme-inspect items <items.json> [text]         a kid phone's items (App Group items.json), filtered by text
//   thyme-inspect journal <journal.jsonl> [text]    the journal, one line per entry, filtered by text
//   thyme-inspect show <file.json> [names]          any JSON file, pretty, ids named from [names]: an items.json or a
//                                                   FamilyData dir (policy.json and items.json are checked against
//                                                   their types first)
enum Commands {
    static let all: [String: @Sendable ([String]) throws -> Void] = [
        "mirror": mirror, "items": items, "journal": journal, "show": show,
    ]

    struct Failure: Error, CustomStringConvertible { var description: String }

    static func read(_ path: String) throws -> Data {
        do { return try Data(contentsOf: URL(filePath: path)) } catch { throw Failure(description: "can't read \(path)") }
    }

    static func clock(_ date: Date) -> String { date.formatted(date: .abbreviated, time: .shortened) }

    static func loadMirror(_ directory: String) throws -> Inspection.Mirror {
        let data = try read(URL(filePath: directory).appending(path: "snapshot.json").path)
        return try JSONDecoder.thyme.decode(Inspection.Mirror.self, from: data)
    }

    /// Names for ids from an items.json or a FamilyData directory, if `path` is one.
    static func names(from path: String?) throws -> [UUID: String] {
        guard let path else { return [:] }
        var isDirectory: ObjCBool = false
        FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
        if isDirectory.boolValue { return try loadMirror(path).names }
        let items = try JSONDecoder.thyme.decode([TrackedItem].self, from: read(path))
        return Dictionary(items.map { ($0.id, $0.displayName) }, uniquingKeysWith: { a, _ in a })
    }

    static func pretty<T: Encodable>(_ value: T, names: [UUID: String]) throws -> String {
        let encoder = JSONEncoder.thyme
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return Inspection.annotate(String(decoding: try encoder.encode(value), as: UTF8.self), names: names)
    }

    static func mirror(_ arguments: [String]) throws {
        guard let directory = arguments.first else { throw Failure(description: "usage: mirror <FamilyData dir> [kid]") }
        let mirror = try loadMirror(directory)
        let names = mirror.names
        print("Snapshot version \(mirror.version.map(String.init) ?? "?")"
            + (mirror.unreadable.isEmpty ? "" : " · unreadable by this build: \(mirror.unreadable.joined(separator: ", "))"))
        print("\nKids:")
        for kid in mirror.kids.values.sorted(by: { $0.displayName < $1.displayName }) {
            let beat = mirror.heartbeats.values.filter { $0.kidID == kid.id }.max { $0.at < $1.at }
            let items = mirror.items.values.filter { $0.kidID == kid.id }
            var line = "  \(kid.displayName)\(kid.isTest ? " (test)" : "") \(kid.id.uuidString.prefix(8)) · \(items.count) items"
            line += " (\(items.filter(\.isScanned).count) scanned)"
            if let beat {
                line += " · heartbeat \(clock(beat.at)) \(beat.source) \(beat.authStatus)"
                if let fire = beat.lastFireAt { line += " · last fire \(clock(fire))" }
                if let battery = beat.batteryLevel { line += String(format: " · battery %.0f%%", battery * 100) }
                if beat.backlogCount > 0 { line += " · backlog \(beat.backlogCount)" }
            }
            print(line)
        }
        print("\nPhones' builds:")
        for phone in mirror.phoneBuilds.values.sorted(by: { $0.seenAt > $1.seenAt }) {
            let build = phone.build
            print("  \(phone.name) (\(phone.role.rawValue)) \(build.commit ?? "?") · main \(build.mainCommit ?? "?")"
                + " · built \(clock(build.builtAt)) · seen \(clock(phone.seenAt))")
        }
        guard arguments.count > 1 else { return }
        let wanted = arguments[1].lowercased()
        guard let kid = mirror.kids.values.first(where: { $0.displayName.lowercased() == wanted || $0.id.uuidString.lowercased().hasPrefix(wanted) })
        else { throw Failure(description: "no kid \(arguments[1])") }
        print("\n\(kid.displayName)'s policy:")
        if let policy = mirror.policies.values.first(where: { $0.kidID == kid.id }) {
            print(try pretty(policy, names: names))
        } else {
            print("  none")
        }
    }

    static func items(_ arguments: [String]) throws {
        guard let path = arguments.first else { throw Failure(description: "usage: items <items.json> [text]") }
        let items = try JSONDecoder.thyme.decode([TrackedItem].self, from: read(path))
        let text = arguments.dropFirst().first?.lowercased()
        for item in items.sorted(by: { $0.displayName.lowercased() < $1.displayName.lowercased() }) {
            let line = "\(item.displayName.padding(toLength: 28, withPad: " ", startingAt: 0)) \(item.kind.rawValue.padding(toLength: 8, withPad: " ", startingAt: 0)) "
                + "\(item.identifier) · \(item.category ?? "no category")\(item.isScanned ? " · scanned" : "")"
                + "\(item.tokenData != nil ? " · token" : "") · \(item.id.uuidString.prefix(8))"
            if let text, !line.lowercased().contains(text) { continue }
            print(line)
        }
    }

    static func journal(_ arguments: [String]) throws {
        guard let path = arguments.first else { throw Failure(description: "usage: journal <journal.jsonl> [text]") }
        let text = arguments.dropFirst().first?.lowercased()
        for entry in JSONLinesFile<JournalEntry>(url: URL(filePath: path)).readAll().sorted(by: { $0.at < $1.at }) {
            let line = "\(entry.at.formatted(date: .omitted, time: .standard))  \(entry.kind.rawValue)  \(entry.activity)  \(entry.event ?? "")"
            if let text, !line.lowercased().contains(text) { continue }
            print(line)
        }
    }

    static func show(_ arguments: [String]) throws {
        guard let path = arguments.first else { throw Failure(description: "usage: show <file.json> [items.json | FamilyData dir]") }
        let names = try self.names(from: arguments.dropFirst().first)
        let data = try read(path)
        switch URL(filePath: path).lastPathComponent {
        case "policy.json": print(try pretty(JSONDecoder.thyme.decode(Policy.self, from: data), names: names))
        case "items.json": print(try pretty(JSONDecoder.thyme.decode([TrackedItem].self, from: data), names: names))
        default:
            let object = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
            let out = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            print(Inspection.annotate(String(decoding: out, as: UTF8.self), names: names))
        }
    }
}
