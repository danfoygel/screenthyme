import Foundation

/// What `thyme-inspect` reads from files copied off a phone (`Tools/phones.sh pull`): the parent's mirror decoded with
/// the app's own types, and JSON made readable by naming the ids in it.
public enum Inspection {
    /// `text` with each id that `names` knows followed by its name, inside the string: `"<uuid> (Roblox)"`, so the
    /// JSON stays valid. Ids are matched in any case; unknown ones are left alone.
    public static func annotate(_ text: String, names: [UUID: String]) -> String {
        guard !names.isEmpty else { return text }
        let pattern = /[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}/
        return text.replacing(pattern) { match in
            let id = String(match.output)
            guard let uuid = UUID(uuidString: id), let name = names[uuid] else { return id }
            return "\(id) (\(name))"
        }
    }

    /// The parts of a parent's mirror (FamilyData/snapshot.json) worth reading off a phone. Each part decodes on its
    /// own: one whose stored type has changed since the snapshot was written is left out and named in `unreadable`,
    /// instead of failing the rest.
    public struct Mirror: Decodable {
        public var version: Int?
        public var kids: [UUID: Kid] = [:]
        public var items: [UUID: TrackedItem] = [:]
        public var heartbeats: [UUID: Heartbeat] = [:]
        public var policies: [UUID: Policy] = [:]
        public var phoneBuilds: [UUID: PhoneBuild] = [:]
        public var unreadable: [String] = []

        enum CodingKeys: String, CodingKey { case version, kids, items, heartbeats, policies, phoneBuilds }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            func part<T: Decodable>(_ key: CodingKeys, _ type: T.Type) -> T? {
                guard container.contains(key) else { return nil }
                do { return try container.decodeIfPresent(type, forKey: key) } catch {
                    unreadable.append(key.stringValue)
                    return nil
                }
            }
            version = part(.version, Int.self)
            kids = part(.kids, [UUID: Kid].self) ?? [:]
            items = part(.items, [UUID: TrackedItem].self) ?? [:]
            heartbeats = part(.heartbeats, [UUID: Heartbeat].self) ?? [:]
            policies = part(.policies, [UUID: Policy].self) ?? [:]
            phoneBuilds = part(.phoneBuilds, [UUID: PhoneBuild].self) ?? [:]
        }

        /// The mirror's newest heartbeats, beside the snapshot, until it's next written.
        public static let heartbeatsFile = "heartbeats.json"

        /// Adds the newer of `heartbeatsFile`'s.
        public mutating func addHeartbeats(_ data: Data) {
            guard let newer = try? JSONDecoder.thyme.decode([UUID: Heartbeat].self, from: data) else {
                unreadable.append(Self.heartbeatsFile)
                return
            }
            heartbeats.merge(newer) { $0.at > $1.at ? $0 : $1 }
        }

        /// Names for `annotate`: kids, and each item by its display name.
        public var names: [UUID: String] {
            var names = items.mapValues(\.displayName)
            for (id, kid) in kids { names[id] = kid.displayName }
            return names
        }
    }
}
