import BugFilerCore
import Foundation
import ThymeCore

/// How ScreenThyme files bug reports with BugFiler (PLAN.md §18): in the family's own private repository, with the bug
/// repository's triage labels as each report's status.
public enum BugReports {
    public static let markerName = "screenthyme-fixed"
    /// The kid's id in a report's `userInfo`, in reports from a kid's phone.
    public static let kidIDKey = "kidID"

    /// The family's repository comes later, from its `IssueTracker`; until then reports wait on the phone.
    public static func configuration(repository: Repository = notSetUp) -> Configuration {
        var feature = ReportKind.feature
        feature.form.prompt = "What should ScreenThyme do?"
        return Configuration(repository: repository, mode: .dedicated, appName: "ScreenThyme", markerName: markerName,
                             kinds: [.bug, feature, .question], statusLabels: statusLabels)
    }

    /// A placeholder: nothing is sent while there's no token.
    public static let notSetUp = Repository("screenthyme/not-set-up")!

    /// The bug repository's labels, as its triage workflow and the desktop fixing task move an issue along; the first
    /// one an open issue has wins.
    public static let statusLabels: [Configuration.StatusLabel] = [
        .init("pr-open", "Fix ready for review"),
        .init("fixing", "Being fixed"),
        .init("approved", "Fix approved"),
        .init("recommend-fix", "Triaged: fix planned"),
        .init("recommend-investigate", "Triaged: needs a look"),
        .init("recommend-close", "Triaged: suggests closing"),
    ]

    /// This phone's filed reports that the family's list from GitHub doesn't have yet, newest first: filed since it
    /// was fetched, so the list shows them before the next one comes back. Only issues newer than every listed one
    /// count, so an old report whose issue the list leaves out (deleted, or past its pages) doesn't come back.
    public static func unlisted(_ reports: [Report], in issues: [FiledIssue]) -> [Report] {
        let listed = Set(issues.compactMap(\.reportID))
        let newest = issues.map(\.number).max() ?? 0
        return reports
            .filter { report in
                guard let number = report.issueURL.flatMap({ Int($0.lastPathComponent) }) else { return false }
                return !listed.contains(report.id) && number > newest
            }
            .sorted { $0.at > $1.at }
    }
}

extension IssueTracker {
    /// Nil until a parent has saved a usable one.
    public var bugFilerRepository: Repository? {
        isUsable ? Repository(repository) : nil
    }
}

/// Reports queued by ScreenThyme's own filer, before BugFiler: they're kept in the same folder (`BugReports` in
/// Application Support), each report's screenshots in its own subfolder, so only the list needs converting.
public enum LegacyBugReports {
    /// Rewrites `reports.json` in `directory` in BugFiler's format, once; returns how many reports it converted. Run
    /// it before `ReportQueue` reads the list. A list already in BugFiler's format, or none, is left as it is.
    @discardableResult
    public static func migrate(directory: URL) throws -> Int {
        let url = directory.appending(path: "reports.json")
        guard let data = try? Data(contentsOf: url), (try? JSONDecoder().decode([Report].self, from: data)) == nil
        else { return 0 }
        let reports = try JSONDecoder.thyme.decode([Legacy].self, from: data).map(\.report)
        #if canImport(Darwin)
        let options: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        #else
        let options: Data.WritingOptions = [.atomic]
        #endif
        // `ReportQueue`'s own format: Foundation's default dates.
        try JSONEncoder().encode(reports).write(to: url, options: options)
        return reports.count
    }

    /// One report as the old queue saved it (`JSONEncoder.thyme`).
    struct Legacy: Decodable {
        var id: UUID
        var kind: String?
        var kidID: UUID?
        /// Who sent it, the kid or a parent: parents' reports came later, under the same key.
        var kidName: String
        var at: Date
        var text: String
        var screenshots: [String]
        var details: [Report.Detail]
        var log: [String]
        /// Each screenshot's page in the repository, where it was committed.
        var uploaded: [String: URL]?
        var issueURL: URL?
        var lastError: String?
        var resolution: Report.Resolution?
        var phoneID: UUID?

        var report: Report {
            var report = Report(id: id, kind: kind, reporter: kidName, at: at, text: text,
                                attachments: screenshots.map { .init(name: $0, contentType: "image/jpeg") },
                                details: details, sections: log.isEmpty ? [] : [.init("Recent log", lines: log)],
                                deviceID: phoneID,
                                userInfo: kidID.map { [BugReports.kidIDKey: $0.uuidString] } ?? [:])
            // The old issues showed a committed file's page with "?raw=true", which GitHub serves as the image.
            report.uploaded = (uploaded ?? [:]).compactMapValues { URL(string: $0.absoluteString + "?raw=true") }
            report.issueURL = issueURL
            report.lastError = lastError
            report.resolution = resolution
            return report
        }
    }
}
