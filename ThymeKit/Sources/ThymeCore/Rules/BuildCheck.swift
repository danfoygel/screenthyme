import Foundation

/// Which family phones run an older ScreenThyme build than the newest one, wherever that was installed first. Shown on
/// parents' phones: a banner on the Kids screen, and a health issue for each kid whose phone is behind.
public struct BuildCheck: Sendable, Hashable {
    /// A phone not seen for this long (retired, or reset under a new id) no longer counts.
    public static let forgetAfter: TimeInterval = 14 * 24 * 3600

    /// The phone with the newest build; nil when no phone has said.
    public var latest: PhoneBuild?
    /// Phones on an older build than `latest`, oldest first.
    public var behind: [PhoneBuild]
    /// Kids whose phone reports but has saved no build: theirs is from before builds were saved, so older than any
    /// that did. Only while some phone has said.
    public var unknownKids: [UUID]

    public var isEmpty: Bool { behind.isEmpty && unknownKids.isEmpty }

    /// `kidsHeard`: when each kid's phone last reported anything (a heartbeat or use).
    public static func check(_ phones: [PhoneBuild], kidsHeard: [UUID: Date] = [:], now: Date) -> BuildCheck {
        let recent = phones.filter { now.timeIntervalSince($0.seenAt) <= forgetAfter }
        guard let latest = newest(recent) else { return BuildCheck(latest: nil, behind: [], unknownKids: []) }
        let behind = recent.filter { isOlder($0, than: latest) }.sorted { (key($0), $0.name) < (key($1), $1.name) }
        let known = Set(recent.compactMap(\.kidID))
        let unknown = kidsHeard.filter { !known.contains($0.key) && now.timeIntervalSince($0.value) <= forgetAfter }
            .keys.sorted { $0.uuidString < $1.uuidString }
        return BuildCheck(latest: latest, behind: behind, unknownKids: unknown)
    }

    /// The phones on an older build than the newest.
    public static func behind(_ phones: [PhoneBuild], now: Date) -> [PhoneBuild] {
        check(phones, now: now).behind
    }

    /// Whether this kid's phone is behind (or saved no build while others did).
    public func isBehind(kid: UUID) -> Bool {
        unknownKids.contains(kid) || behind.contains { $0.kidID == kid }
    }

    /// By the newest `main` commit each build contains; by build time only when no phone's build says.
    private static func newest(_ phones: [PhoneBuild]) -> PhoneBuild? {
        let stamped = phones.filter { $0.build.mainDate != nil }
        return (stamped.isEmpty ? phones : stamped).max { (key($0), $0.build.builtAt) < (key($1), $1.build.builtAt) }
    }

    private static func key(_ phone: PhoneBuild) -> Date {
        phone.build.mainDate ?? phone.build.builtAt
    }

    private static func isOlder(_ phone: PhoneBuild, than latest: PhoneBuild) -> Bool {
        if let commit = phone.build.commit, commit == latest.build.commit { return false }
        if let date = latest.build.mainDate {
            // A build that doesn't say what it contains of `main` is older only if it was built before that commit.
            return (phone.build.mainDate ?? phone.build.builtAt) < date
        }
        return phone.build.builtAt < latest.build.builtAt
    }
}
