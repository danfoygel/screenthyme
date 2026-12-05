import BugFilerUI
import CloudKit
import Foundation
import ThymeBugs
import ThymeCore
import UIKit

/// This phone's bug reports, a kid's or a parent's (PLAN.md §18), filed by BugFiler as issues in the family's private
/// GitHub repository (`IssueTracker`). Reports wait in Application Support until then, and are sent again at every
/// launch and background refresh. When one is closed, the repository's workflow (`Tools/BugPush`) pushes a
/// notification to this phone, named in the issue's marker. A fixed one says "Fix coming" until this phone runs a
/// build with the fix, then "Fixed", with a banner.
extension AppModel {
    /// Names this phone in its bug reports, its build (`PhoneBuild`) and, on a parent's phone, `ParentPhone`. Kept
    /// under the bug reports' old key, so the push workflow still finds older issues' `phones/<id>.json`.
    static let phoneID: UUID = {
        let key = "bugReportPhoneID"
        if let saved = UserDefaults.standard.string(forKey: key).flatMap(UUID.init) { return saved }
        let id = UUID()
        UserDefaults.standard.set(id.uuidString, forKey: key)
        return id
    }()

    /// The app's `aps-environment` (project.yml): every build is a development build.
    static let pushEnvironment = "development"

    /// The screen map's UI test and Simulator checks: files to a pretend GitHub in memory (`PretendGitHub`).
    static let pretendsGitHub = ProcessInfo.processInfo.arguments.contains("-pretendGitHub")

    /// Made once, with the model. Reports queued by ScreenThyme's own filer are converted first.
    static func makeBugFiler() -> BugFiler {
        let directory = URL.applicationSupportDirectory.appending(path: "BugReports")
        do {
            let converted = try LegacyBugReports.migrate(directory: directory)
            if converted > 0 { try? AppGroup.journal.append(.note("bug reports: \(converted) converted for BugFiler")) }
        } catch {
            try? AppGroup.journal.append(.note("bug reports: not converted: \(error)"))
        }
        // The old filer saved each push token to the repository; issues now carry it.
        UserDefaults.standard.removeObject(forKey: "bugReportSavedPushToken")
        if pretendsGitHub {
            let repository = Repository("family/screenthyme-bugs")!
            return BugFiler(configuration: BugReports.configuration(repository: repository), directory: directory,
                            deviceID: phoneID, transport: PretendGitHub(repository: repository).transport) { "pretend" }
        }
        return BugFiler(configuration: BugReports.configuration(), directory: directory, deviceID: phoneID) {
            try await AppModel.shared.bugReportToken()
        }
    }

    /// Who's reporting, what a developer should see, and what happens around a report. Once, from `init`.
    func setUpBugFiler() {
        let filer = bugFiler
        filer.notifiesWhenClosed = true
        // The newest commit of main this build has (project.yml's "Stamp the build"), for whether a fix is on it.
        let stamp = ThymeCore.AppBuild.current
        filer.build = stamp.mainDate.map { BugFilerCore.AppBuild(mainCommit: stamp.mainCommit, mainCommitDate: $0) }
        filer.notSetUp = "Waiting for a parent to set up bug reports"
        filer.reporter = { [unowned self] in bugReporter.name }
        filer.userInfo = { [unowned self] in bugReporter.kidID.map { [BugReports.kidIDKey: $0.uuidString] } ?? [:] }
        filer.details = { [unowned self] _ in bugReportDetails() }
        filer.sections = { [.init("Recent log", lines: AppModel.bugReportLog())] }
        // A parent's phone lists every family report, this phone's too, under Alerts › Bugs.
        filer.deviceReportsElsewhere = { [unowned self] in
            isParent ? "Your reports and the rest of the family's are under Alerts › Bugs." : nil
        }
        // The fix comes as a push (`Tools/BugPush`); kids' phones haven't asked before.
        filer.onSubmit = { _ in Task { await Notifier.requestPermission() } }
        filer.queue.describe = { error in
            if let error = error as? CKError, error.isOffline { return "Waiting for the internet" }
            return ReportQueue.describe(error)
        }
        filer.queue.onEvent = { [unowned self] event in
            switch event {
            case let .filed(report):
                try? AppGroup.journal.append(.note("bug report filed: issue \(report.issueURL?.lastPathComponent ?? "?")"))
                // Alerts › Bugs shows it at once (`BugReports.unlisted`); a new list brings its status too.
                if isParent { Task { await alertFeed.listIssues(with: bugFiler, store: store, now: true) } }
            case let .notFiled(_, reason):
                try? AppGroup.journal.append(.note("bug report not filed: \(reason)"))
            case let .resolved(report):
                let how = report.resolution == .fixed ? "fixed" : "closed"
                try? AppGroup.journal.append(.note("bug report \(how): issue \(report.issueURL?.lastPathComponent ?? "?")"))
            case let .installed(report):
                try? AppGroup.journal.append(.note("bug report's fix on this build: issue \(report.issueURL?.lastPathComponent ?? "?")"))
            }
        }
    }

    /// This phone's APNs device token, from the app delegate. The same token serves CloudKit's pushes.
    func setBugReportPush(deviceToken: Data) {
        bugFiler.push = .init(token: deviceToken.map { String(format: "%02x", $0) }.joined(),
                              topic: Bundle.main.bundleIdentifier ?? "", environment: Self.pushEnvironment)
    }

    /// The family's token, fetched each time it's needed: a parent may change it. Points the filer at the family's
    /// repository first: BugFiler makes its `GitHubFiler` from `configuration` only after this returns (filing,
    /// listing and issue pages alike), so no request is made to the placeholder. Nil until a parent has set it up.
    private func bugReportToken() async throws -> String? {
        guard let store else { throw BugReportsWaiting.noFamily }
        guard let tracker = try await IssueTrackerService.fetch(store: store),
              let repository = tracker.bugFilerRepository else { return nil }
        if bugFiler.configuration.repository != repository { bugFiler.configuration.repository = repository }
        return tracker.token
    }

    /// Who a report is from: the kid on a kid's phone, the parent's name on a parent's.
    var bugReporter: (name: String, kidID: UUID?) {
        switch config.role {
        case .kid: (config.kid?.displayName ?? "A kid", config.kid?.id)
        case .parent: (config.parentName.flatMap { $0.isEmpty ? nil : $0 } ?? "A parent", nil)
        case .unset: ("A phone not set up yet", nil)
        }
    }

    /// What a developer needs to know about this phone, as it is now, after BugFiler's own rows (when it was sent, the
    /// screen, app version, iOS and the phone's model).
    func bugReportDetails() -> [Report.Detail] {
        let format = Date.ISO8601FormatStyle(timeZone: .current)
        var details: [Report.Detail] = [
            .init("Phone's role", config.role.rawValue + (config.testMode ? " (test mode)" : "")),
        ]
        // The version never changes between development builds; the build stamp tells them apart.
        let build = ThymeCore.AppBuild.current
        if build.builtAt > .distantPast { details.append(.init("Built", build.builtAt.formatted(format))) }
        if let commit = build.commit {
            // A branch's build names the newest commit of main it has too.
            let main = build.mainCommit.flatMap { $0 == commit ? nil : " (main \($0))" } ?? ""
            details.append(.init("Commit", commit + main))
        }
        details.append(.init("Family", config.family.map { $0.isOwner ? "owner" : "joined" } ?? "not joined"))
        switch config.role {
        case .kid:
            details += [
                .init("Screen Time access", authorizationLabel),
                .init("Monitoring", monitoringLabel),
                .init("Last wake", AppGroup.journal.lastThresholdAt().map { $0.formatted(format) } ?? "none yet"),
                .init("Waiting to upload", "\(Uploader.backlogCount())"),
                .init("Uploads", Uploader.healthSummary { $0.formatted(format) }),
                .init("Parent phone nearby", nearby.summary),
            ]
        case .parent:
            details += [
                .init("Kids", "\(data.kids.count)"),
                .init("Waiting for the internet", "\(PendingSaves.count) changes"),
                .init("Kids' phones nearby", nearby.summary),
            ]
        case .unset:
            break
        }
        return details
    }

    /// The journal's notes from yesterday and today, newest last.
    static func bugReportLog(now: Date = Date(), limit: Int = 60) -> [String] {
        let journal = AppGroup.journal
        let today = DayKey(now, calendar: journal.calendar)
        let format = Date.ISO8601FormatStyle(timeZone: .current)
        let days = [today.adding(days: -1, calendar: journal.calendar), today]
        let notes: [JournalEntry] = days.flatMap { journal.entries(on: $0) }.filter { $0.kind == .note }
        return notes.sorted { $0.at < $1.at }.suffix(limit).map { entry in
            entry.at.formatted(format) + " " + (entry.event ?? "")
        }
    }
}

/// Why this phone's reports can't be sent yet, as their list says.
private enum BugReportsWaiting: LocalizedError {
    case noFamily

    var errorDescription: String? {
        switch self {
        case .noFamily: "Waiting: this phone hasn't joined a family"
        }
    }
}
