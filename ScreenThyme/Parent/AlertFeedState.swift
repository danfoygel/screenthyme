import Foundation
import Observation
import ThymeCore

/// What the parent's Alerts screen keeps between visits (PLAN.md §15.18): when this phone last showed each part, in
/// UserDefaults (each parent's own, nothing syncs), and the family's bug reports as GitHub last listed them.
@MainActor @Observable
final class AlertFeedState {
    private(set) var seen: AlertSeen
    /// Every family phone's reports, newest first; empty until the first listing.
    private(set) var issues: [FiledIssue] = []
    /// Why the last listing failed; nil when it worked, or bug reports aren't set up.
    private(set) var issuesError: String?
    private(set) var isListingIssues = false
    /// Whether the family has a usable repository, as of the last listing.
    private(set) var hasTracker = true
    @ObservationIgnored private var listedAt: Date?

    /// How often the family's issues are listed while the app is open; pull to refresh lists them at once.
    static let listInterval: TimeInterval = 5 * 60
    private static let seenKey = "alertFeedSeen"

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.seenKey),
           let saved = try? JSONDecoder().decode(AlertSeen.self, from: data) {
            seen = saved
        } else {
            seen = AlertSeen(now: Date())
            save()
        }
    }

    func markSeen(_ kind: AlertFeedKind) {
        seen.markSeen(kind, at: Date())
        save()
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(seen), forKey: Self.seenKey)
    }

    /// Lists the repository's issues, at most every `listInterval` unless `now`.
    func listIssues(store: CloudStore?, now: Bool = false) async {
        guard let store, !isListingIssues else { return }
        guard now || listedAt.map({ Date().timeIntervalSince($0) >= Self.listInterval }) ?? true else { return }
        isListingIssues = true
        defer { isListingIssues = false }
        do {
            guard let tracker = try await IssueTrackerService.fetch(store: store), tracker.isUsable else {
                hasTracker = false
                issuesError = nil
                listedAt = Date()
                return
            }
            hasTracker = true
            issues = try await GitHubIssues(tracker: tracker).issues()
            issuesError = nil
            listedAt = Date()
        } catch {
            issuesError = error.localizedDescription
        }
    }
}
