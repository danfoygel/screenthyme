import Foundation

/// How a parent's mirror of another snapshot version is rebuilt (PLAN.md §4.3). Fetching the zone from scratch walks
/// every record in it, fires and samples above all: hundreds of pages, most of an hour with the app open, and the change
/// token, once dropped, comes back only at the end of that walk. Fires, samples, pickups and place events are kept in
/// day files the rebuild doesn't change, so it needs only the rest again: from the raw records when they hold the whole
/// zone, else fetched again by name, keeping the change token.
public enum MirrorRebuild: Equatable, Sendable {
    /// Decode the kept raw records again (`RawRecordLog.coverage` covers the zone).
    case local
    /// Fetch the records outside day files again by name, and fetch on from the saved change token.
    case byName
    /// Drop the change token and fetch the whole zone, for `reason`.
    case fromScratch(reason: String)

    /// Records fetched by name per request: CloudKit takes up to 400 IDs, and app icons make some records large.
    public static let namesPerRequest = 200

    /// Whether a rebuild set up now may fetch by name (`choose`'s `byName`), decided once, when another build's snapshot
    /// is loaded.
    /// - Parameters:
    ///   - savedVersion: the old snapshot's version; nil when it couldn't be read, so its names are unknown.
    ///   - savedDayFilesVersion: the form of the day files it kept (nil: from before the form was noted, 1).
    ///   - pending: a rebuild it left pending, and whether that one could fetch by name; nil for none. Such a snapshot
    ///     already carries the version of the build that set the rebuild up, which is above the one it started from.
    ///   - byNameSince: the oldest snapshot version this build can rebuild by name from: a bump that decodes records
    ///     older builds dropped (a new record type, say) raises it to its own version, since such records can be in
    ///     neither the old snapshot nor raw records that aren't whole.
    ///   - dayFilesVersion: this build's form of the day files.
    public static func allowsByName(savedVersion: Int?, savedDayFilesVersion: Int?, pending: Bool?, byNameSince: Int,
                                    dayFilesVersion: Int) -> Bool {
        guard let savedVersion else { return false }
        return savedVersion >= byNameSince && (savedDayFilesVersion ?? 1) == dayFilesVersion && pending != false
    }

    /// - Parameters:
    ///   - coverage: what the raw records hold.
    ///   - hasToken: a change token is saved to fetch on from.
    ///   - byName: the rebuild may fetch by name (`allowsByName`): the old snapshot's names and the raw records' name
    ///     every record outside the day files, and the day files keep their form.
    public static func choose(coverage: RawRecordLog.Coverage, hasToken: Bool, byName: Bool) -> MirrorRebuild {
        switch coverage {
        case .covers, .coversAt: return .local
        case let .partial(reason):
            guard hasToken else { return .fromScratch(reason: "the kept records aren't whole (\(reason)) and no change token is saved") }
            guard byName else {
                return .fromScratch(reason: "the kept records aren't whole (\(reason)) and the old snapshot's names, its "
                    + "version or its day files' form rule out fetching by name")
            }
            return .byName
        }
    }

    /// The names to fetch again: those the old snapshot's records have and those the raw records hold outside day files
    /// (a record of a type the old build didn't decode is only there), in requests of `namesPerRequest`, sorted so a
    /// retry asks for the same ones.
    public static func requests(snapshotNames: some Sequence<String>, keptNames: Set<String>) -> [[String]] {
        let names = keptNames.union(snapshotNames).sorted()
        return stride(from: 0, to: names.count, by: namesPerRequest).map {
            Array(names[$0..<min($0 + namesPerRequest, names.count)])
        }
    }
}
