import BugFilerUI
import Foundation
import Observation
import ThymeCore

/// What the parent's Alerts screen keeps between visits (PLAN.md §15.18): when this phone last showed each part, in
/// UserDefaults (each parent's own, nothing syncs), and when the family's bug reports were last listed (`BugFiler`
/// keeps the list).
@MainActor @Observable
final class AlertFeedState {
    private(set) var seen: AlertSeen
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

    /// Lists the repository's issues (`BugFiler.issues`), at most every `listInterval` unless `now`. Not before this
    /// phone is in a family, which keeps the repository and token.
    func listIssues(with filer: BugFiler, store: CloudStore?, now: Bool = false) async {
        guard store != nil || AppModel.pretendsGitHub, !filer.isListing,
              now || listedAt.map({ Date().timeIntervalSince($0) >= Self.listInterval }) ?? true else { return }
        await filer.listIssues()
        if filer.listError == nil { listedAt = Date() }
    }
}
