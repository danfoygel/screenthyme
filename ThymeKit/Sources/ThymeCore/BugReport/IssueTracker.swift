import Foundation

/// Where family phones file bug reports (PLAN.md §18): a GitHub repository and a token that can write its issues.
/// One per family, saved by a parent as `IssueTracker.<fixed id>` and fetched by name on each phone that files one.
public struct IssueTracker: Codable, Sendable, Hashable, Identifiable {
    public static let fixedID = Replay.stableUUID("issue-tracker")

    public var id: UUID
    /// "owner/name".
    public var repository: String
    public var token: String
    public var updatedAt: Date

    public init(repository: String, token: String, updatedAt: Date) {
        self.id = Self.fixedID
        self.repository = repository.trimmingCharacters(in: .whitespacesAndNewlines)
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        self.updatedAt = updatedAt
    }

    public static func isValidRepository(_ repository: String) -> Bool {
        let parts = repository.split(separator: "/", omittingEmptySubsequences: false)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        return parts.count == 2 && parts.allSatisfy {
            !$0.isEmpty && $0.unicodeScalars.allSatisfy(allowed.contains)
        }
    }

    public var isUsable: Bool { Self.isValidRepository(repository) && !token.isEmpty }
}
