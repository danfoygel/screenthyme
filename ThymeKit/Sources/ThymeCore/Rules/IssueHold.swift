import Foundation

/// Holds back a parent's notification for an issue one fetch could show by mistake (`HealthIssue.stale`): a fetch can
/// succeed while CloudKit's change feed is still behind, so a phone that reported a minute ago reads as silent for
/// hours. The issue is notified only once a second check, at least `confirmAfter` later, still shows it; one that
/// clears in between is forgotten.
///
/// Each held issue is named by its kind and what it says (a stale phone's `since`): a later check where that changed
/// heard from the phone in between, so its hold starts again.
public enum IssueHold {
    /// How long after first seeing an issue a check must still show it.
    public static let confirmAfter: TimeInterval = 2 * 60

    public struct Result: Equatable, Sendable {
        /// The held issues seen long enough to notify.
        public var confirmed: Set<String>
        /// When each held issue was first seen, for the next check: those seen now only, confirmed ones included.
        public var firstSeen: [String: Date]
        /// When to check again for the soonest unconfirmed issue, if any.
        public var recheckAt: Date?
    }

    /// Whether this phone's copy can show a phone as silent: no full re-fetch or catch-up is under way, and a fetch
    /// finished after the silence reached `staleHours`. Until then the copy may only be behind (a re-fetch pages
    /// through old records while a kid's newest ones wait at its end), so "Offline since…" waits for a sync.
    public static func copyCanConfirmStale(since: Date, staleHours: Int, lastSyncAt: Date?,
                                           isRebuilding: Bool, isCatchingUp: Bool) -> Bool {
        guard !isRebuilding, !isCatchingUp, let lastSyncAt else { return false }
        return lastSyncAt > since.addingTimeInterval(Double(staleHours) * 3600)
    }

    /// `seen`: the held issues this check shows. `firstSeen`: what the previous check returned.
    public static func check(seen: Set<String>, firstSeen previous: [String: Date], now: Date) -> Result {
        var firstSeen: [String: Date] = [:]
        var confirmed = Set<String>()
        var recheckAt: Date?
        for key in seen {
            // A date ahead of now (the clock moved back) counts as seen now.
            let since = min(previous[key] ?? now, now)
            firstSeen[key] = since
            let due = since.addingTimeInterval(confirmAfter)
            if now >= due {
                confirmed.insert(key)
            } else {
                recheckAt = min(recheckAt ?? due, due)
            }
        }
        return Result(confirmed: confirmed, firstSeen: firstSeen, recheckAt: recheckAt)
    }
}

extension HealthIssue {
    /// What `IssueHold` tracks it by, for an issue one fetch showing isn't enough to notify (nil for the rest): its
    /// kind and what it says, so a stale phone heard from in between starts over.
    public var holdKey: String? {
        guard case let .stale(since) = self else { return nil }
        return "stale.\(Int(since.timeIntervalSince1970))"
    }
}
