import Foundation

/// One of the family's bug reports as GitHub has it (PLAN.md §18): every phone's, for the parent's list. Its triage
/// labels say where it stands.
public struct FiledIssue: Sendable, Hashable, Identifiable {
    public var number: Int
    public var title: String
    public var url: URL
    /// "open" or "closed".
    public var state: String
    /// GitHub's "completed", "not_planned" and so on; nil while open.
    public var stateReason: String?
    public var labels: [String]
    public var createdAt: Date
    public var closedAt: Date?
    /// The report it was filed from, from the issue's hidden marker; nil for an issue made on GitHub itself.
    public var reportID: UUID?

    public var id: Int { number }

    public init(number: Int, title: String, url: URL, state: String, stateReason: String?, labels: [String],
                createdAt: Date, closedAt: Date?, reportID: UUID?) {
        self.number = number
        self.title = title
        self.url = url
        self.state = state
        self.stateReason = stateReason
        self.labels = labels
        self.createdAt = createdAt
        self.closedAt = closedAt
        self.reportID = reportID
    }

    /// Who filed it: the title's "<name>: " prefix (`GitHubIssues.title(of:)`).
    public var reporter: String? {
        guard let colon = title.range(of: ": ") else { return nil }
        let name = title[..<colon.lowerBound]
        return name.isEmpty ? nil : String(name)
    }

    /// The title without who filed it.
    public var summary: String {
        guard let colon = title.range(of: ": "), reporter != nil else { return title }
        return String(title[colon.upperBound...])
    }

    public var kind: BugReport.Kind? {
        BugReport.Kind.allCases.first { labels.contains($0.label) }
    }

    public var isOpen: Bool { state != "closed" }

    /// One line on where it stands: closed as done or not, or how far its triage and fix have got.
    public var status: String {
        if !isOpen { return stateReason == "completed" ? (kind ?? .bug).doneStatus : "Closed" }
        if labels.contains("pr-open") { return "Fix ready for review" }
        if labels.contains("fixing") { return "Being fixed" }
        if labels.contains("approved") { return "Fix approved" }
        if labels.contains("recommend-fix") { return "Triaged: fix planned" }
        if labels.contains("recommend-investigate") { return "Triaged: needs a look" }
        if labels.contains("recommend-close") { return "Triaged: suggests closing" }
        return "Open"
    }

    /// The report id in `GitHubIssues.fixMarker`'s JSON, or the "report <uuid>" line under every filed report.
    static func reportID(in body: String) -> UUID? {
        for pattern in [#""report":"([0-9A-Fa-f-]{36})""#, #"· report ([0-9A-Fa-f-]{36})"#] {
            if let match = body.firstMatch(of: try! Regex(pattern)), let id = match.output[1].substring {
                return UUID(uuidString: String(id))
            }
        }
        return nil
    }
}

extension GitHubIssues {
    /// Every issue in the repository, open and closed, newest first; pull requests left out. At most `pages` pages
    /// of 100.
    public func issues(pages: Int = 5) async throws -> [FiledIssue] {
        var all: [FiledIssue] = []
        for page in 1...Swift.max(pages, 1) {
            let (body, response) = try await transport(request("GET", "issues?state=all&per_page=100&page=\(page)"))
            guard response.statusCode == 200 else { throw Self.failure(response.statusCode, body) }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let items = try decoder.decode([ListedIssue].self, from: body)
            all += items.filter { $0.pullRequest == nil }.map {
                FiledIssue(number: $0.number, title: $0.title, url: $0.htmlURL, state: $0.state, stateReason: $0.stateReason,
                           labels: $0.labels.map(\.name), createdAt: $0.createdAt, closedAt: $0.closedAt,
                           reportID: $0.body.flatMap(FiledIssue.reportID(in:)))
            }
            if items.count < 100 { break }
        }
        return all.sorted { $0.createdAt > $1.createdAt }
    }

    private struct ListedIssue: Decodable {
        let number: Int
        let title: String
        let htmlURL: URL
        let state: String
        let stateReason: String?
        let labels: [Label]
        let createdAt: Date
        let closedAt: Date?
        let body: String?
        let pullRequest: PullRequest?

        struct Label: Decodable { let name: String }
        struct PullRequest: Decodable {}

        enum CodingKeys: String, CodingKey {
            case number, title, state, labels, body
            case htmlURL = "html_url", stateReason = "state_reason", createdAt = "created_at", closedAt = "closed_at"
            case pullRequest = "pull_request"
        }
    }
}
