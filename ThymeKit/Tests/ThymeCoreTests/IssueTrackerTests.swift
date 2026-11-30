import Foundation
import Testing
@testable import ThymeCore

struct IssueTrackerTests {
    @Test func trackerTrimsAndChecksRepository() {
        let tracker = IssueTracker(repository: " family/screenthyme-bugs ", token: "token\n", updatedAt: at(8, 0))
        #expect(tracker.repository == "family/screenthyme-bugs" && tracker.token == "token")
        #expect(tracker.isUsable)
        #expect(!IssueTracker.isValidRepository("screenthyme-bugs"))
        #expect(!IssueTracker.isValidRepository("family/bugs/extra"))
        #expect(!IssueTracker.isValidRepository("family/bu gs"))
        #expect(!IssueTracker(repository: "family/bugs", token: " ", updatedAt: at(8, 0)).isUsable)
    }
}
