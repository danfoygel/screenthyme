import BugFilerCore
import Foundation
import Testing
@testable import ThymeBugs
import ThymeCore

struct BugReportsTests {
    /// A `reports.json` written by the old queue (`JSONEncoder.thyme`): a parent's report waiting to be filed, with one
    /// of its two screenshots committed, and a kid's filed one, closed without a fix.
    static let legacy = #"""
        [{"at":"2026-11-19T14:53:20.000Z","details":[],"id":"66666666-7777-8888-9999-000000000000","kidName":"Parent","lastError":"Waiting for the internet","log":[],"phoneID":"BBBBBBBB-0000-0000-0000-000000000002","screenshots":["1.jpg","2.jpg"],"text":"","uploaded":{"1.jpg":"https:\/\/github.com\/family\/screenthyme-bugs\/blob\/main\/reports\/2026-11-19-66666666\/1.jpg"}},{"at":"2026-11-18T11:06:40.250Z","details":[{"label":"Sent","value":"2026-11-18T09:00:00-08:00"},{"label":"Phone's role","value":"kid"}],"id":"11111111-2222-3333-4444-555555555555","issueURL":"https:\/\/github.com\/family\/screenthyme-bugs\/issues\/7","kidID":"AAAAAAAA-0000-0000-0000-000000000001","kidName":"Kid","kind":"bug","log":["2026-11-18T08:59:00-08:00 rules updated: 3"],"phoneID":"BBBBBBBB-0000-0000-0000-000000000002","resolution":"closed","screenshots":["1.jpg"],"text":"The timer says zero","uploaded":{"1.jpg":"https:\/\/github.com\/family\/screenthyme-bugs\/blob\/main\/reports\/2026-11-18-11111111\/1.jpg"}}]
        """#

    let directory = FileManager.default.temporaryDirectory.appending(path: "BugReportsTests-\(UUID().uuidString)")

    func write(_ json: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(json.utf8).write(to: directory.appending(path: "reports.json"))
    }

    func saved() throws -> [Report] {
        try JSONDecoder().decode([Report].self, from: Data(contentsOf: directory.appending(path: "reports.json")))
    }

    @Test func oldQueuedReportsBecomeBugFilersOnce() throws {
        try write(Self.legacy)
        #expect(try LegacyBugReports.migrate(directory: directory) == 2)
        let reports = try saved()
        #expect(reports.map(\.id.uuidString) == ["66666666-7777-8888-9999-000000000000", "11111111-2222-3333-4444-555555555555"])
        let phone = UUID(uuidString: "BBBBBBBB-0000-0000-0000-000000000002")

        let waiting = reports[0]
        #expect(waiting.reporter == "Parent" && waiting.kind == nil && waiting.text.isEmpty)
        #expect(waiting.at == Date(timeIntervalSince1970: 1_795_100_000))
        #expect(waiting.attachments == [.init(name: "1.jpg", contentType: "image/jpeg"),
                                        .init(name: "2.jpg", contentType: "image/jpeg")])
        #expect(waiting.uploaded == ["1.jpg": URL(string: "https://github.com/family/screenthyme-bugs/blob/main/reports/2026-11-19-66666666/1.jpg?raw=true")!])
        #expect(!waiting.isFiled && waiting.lastError == "Waiting for the internet")
        #expect(waiting.sections.isEmpty && waiting.userInfo.isEmpty && waiting.deviceID == phone && waiting.push == nil)

        let filed = reports[1]
        #expect(filed.reporter == "Kid" && filed.kind == "bug" && filed.text == "The timer says zero")
        #expect(filed.at == Date(timeIntervalSince1970: 1_795_000_000.25))
        #expect(filed.issueURL?.absoluteString == "https://github.com/family/screenthyme-bugs/issues/7")
        #expect(filed.resolution == .closed && filed.awaitsFix)
        #expect(filed.details == [.init("Sent", "2026-11-18T09:00:00-08:00"), .init("Phone's role", "kid")])
        #expect(filed.sections == [.init("Recent log", lines: ["2026-11-18T08:59:00-08:00 rules updated: 3"])])
        #expect(filed.userInfo == [BugReports.kidIDKey: "AAAAAAAA-0000-0000-0000-000000000001"])
        #expect(filed.deviceID == phone)

        // Already converted: left as it is.
        #expect(try LegacyBugReports.migrate(directory: directory) == 0)
        #expect(try saved() == reports)
    }

    @Test func noListOrAnEmptyOneIsLeftAlone() throws {
        #expect(try LegacyBugReports.migrate(directory: directory) == 0)
        try write("[]")
        #expect(try LegacyBugReports.migrate(directory: directory) == 0)
    }

    @Test func theFeatureKindAsksAboutScreenThyme() {
        let configuration = BugReports.configuration()
        #expect(configuration.kinds.map(\.id) == ["bug", "feature", "question"])
        #expect(configuration.kind("feature")?.form.prompt == "What should ScreenThyme do?")
        #expect(configuration.kind("feature")?.label == "enhancement")
        #expect(configuration.mode == .dedicated && configuration.markerName == "screenthyme-fixed")
    }

    @Test func statusFollowsTheFixAlong() {
        let configuration = BugReports.configuration()
        func status(_ labels: [String], state: String = "open", reason: String? = nil) -> String {
            FiledIssue(number: 1, title: "Kid: x", url: URL(string: "https://github.com/f/b/issues/1")!, state: state,
                       stateReason: reason, labels: labels, createdAt: Date(), closedAt: nil, reportID: nil)
                .status(in: configuration)
        }
        #expect(status([]) == "Open")
        #expect(status(["bug", "recommend-fix"]) == "Triaged: fix planned")
        #expect(status(["recommend-fix", "approved", "fixing"]) == "Being fixed")
        #expect(status(["fixing", "pr-open"]) == "Fix ready for review")
        #expect(status(["recommend-close"]) == "Triaged: suggests closing")
        #expect(status(["enhancement", "pr-open"], state: "closed", reason: "completed") == "Done")
        #expect(status(["bug"], state: "closed", reason: "not_planned") == "Closed")
    }

    @Test func aTrackerNamesItsRepositoryOnceUsable() {
        #expect(IssueTracker(repository: "family/bugs", token: "t", updatedAt: Date()).bugFilerRepository?.description
                == "family/bugs")
        #expect(IssueTracker(repository: "family/bugs", token: "", updatedAt: Date()).bugFilerRepository == nil)
    }

    @Test func filedReportsShowUntilTheListHasThem() {
        let base = URL(string: "https://github.com/family/bugs/issues/")!
        func report(_ number: Int?, at minute: Double) -> Report {
            var report = Report(reporter: "Parent", at: Date(timeIntervalSince1970: minute * 60), text: "\(number ?? 0)")
            report.issueURL = number.map { base.appending(path: String($0)) }
            return report
        }
        func issue(_ number: Int, for report: Report?) -> FiledIssue {
            FiledIssue(number: number, title: "Parent: \(number)", url: base.appending(path: String(number)), state: "open",
                       stateReason: nil, labels: [], createdAt: Date(timeIntervalSince1970: 0), closedAt: nil,
                       reportID: report?.id)
        }
        let old = report(3, at: 1), listed = report(9, at: 2), first = report(10, at: 3), second = report(11, at: 4)
        let waiting = report(nil, at: 5)
        let reports = [old, listed, first, second, waiting]
        // Filed since the list was fetched: newest first. Not one still waiting, nor an old one the list leaves out.
        let before = [issue(9, for: listed), issue(8, for: nil)]
        #expect(BugReports.unlisted(reports, in: before).map(\.id) == [second.id, first.id])
        // Once the list has an issue it shows only there.
        let after = [issue(11, for: second), issue(10, for: first)] + before
        #expect(BugReports.unlisted(reports, in: after).isEmpty)
        // Before any list, every filed report of this phone's.
        #expect(BugReports.unlisted(reports, in: []).map(\.id) == [second.id, first.id, listed.id, old.id])
    }
}
