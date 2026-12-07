import Foundation

/// The parent's Kids screen while iCloud can't be reached: what it shows is the mirror as of the last fetch, live only
/// for kids whose phone is connected nearby (PLAN.md §17).
public struct OfflineNotice: Sendable, Hashable {
    /// The last fetch that succeeded; nil when none has on this phone.
    public var syncedAt: Date?
    /// How to see the kids live, unless every kid already is.
    public var hint: String?

    public func headline(time: (Date) -> String) -> String {
        syncedAt.map { "Offline. Showing what synced at \(time($0))." } ?? "Offline. Nothing has synced yet."
    }
}

/// The parent's Kids screen while a fetch brings a backlog of changes (the app wasn't open for a while, or its
/// background fetches were cut short): until it ends, the cards may be missing the latest use.
public struct CatchUpNotice: Sendable, Hashable {
    /// The last fetch that ended; nil when none has on this phone.
    public var syncedAt: Date?

    public let headline = "Catching up with iCloud."

    public func detail(relative: (Date) -> String) -> String {
        syncedAt.map { "Until it finishes, this shows what had synced \(relative($0)), and fills in as changes arrive." }
            ?? "Until it finishes, kids and their use may be missing."
    }
}

public enum SyncStatus {
    /// Nil unless a fetch is bringing more than one page of changes, and while offline or rebuilding, which have
    /// notices of their own.
    public static func catchUp(syncedAt: Date?, isCatchingUp: Bool, isOffline: Bool,
                               isRebuilding: Bool) -> CatchUpNotice? {
        guard isCatchingUp, !isOffline, !isRebuilding else { return nil }
        return CatchUpNotice(syncedAt: syncedAt)
    }

    /// Nil while online. `kids` are those on the Kids screen, `nearby` the ones whose phone is connected now.
    public static func notice(syncedAt: Date?, isOffline: Bool, kids: Set<UUID>, nearby: Set<UUID>,
                              bluetoothOn: Bool) -> OfflineNotice? {
        guard isOffline else { return nil }
        let hint: String? = if kids.isSubset(of: nearby) && !kids.isEmpty {
            nil
        } else if bluetoothOn {
            "Open ScreenThyme on a kid's phone nearby to see it live."
        } else {
            "Turn on Bluetooth and open ScreenThyme on a kid's phone nearby to see it live."
        }
        return OfflineNotice(syncedAt: syncedAt, hint: hint)
    }
}
