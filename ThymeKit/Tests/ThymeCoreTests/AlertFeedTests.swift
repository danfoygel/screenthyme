import Foundation
import Testing
@testable import ThymeCore

struct AlertFeedTests {
    let app = UUID()

    func alert(_ at: Date, item: UUID? = nil, rule: UUID? = nil) -> AlertRecord {
        AlertRecord(kidID: testKid.id, ruleID: rule, itemID: item, at: at, title: "Alert", body: "")
    }

    @Test func requestAlertsGoUnderRequestsOnly() {
        let request = TimeRequest(kidID: testKid.id, itemID: app, reason: .blocked, minutes: 15, at: at(9, 0))
        let later = TimeRequest(kidID: testKid.id, itemID: app, reason: .blocked, minutes: 15, at: at(11, 0))
        let selfApproved = TimeGrant.selfApproved(later, by: "Kid", because: "Homework", at: at(11, 5))
        let newApp = alert(at(10, 0), item: app, rule: UUID())
        let alerts = [alert(at(9, 0), item: app), newApp, alert(at(11, 5), item: app), alert(at(12, 0))]
        let shown = AlertFeed.alerts(alerts, requests: [request, later], grants: [selfApproved])
        #expect(shown.map(\.at) == [at(10, 0), at(12, 0)])
        // A rule's alert is never a request's, even at the same moment.
        #expect(AlertFeed.alerts([alert(at(9, 0), item: app, rule: UUID())], requests: [request], grants: []).count == 1)
    }

    @Test func unseenCountsWhatOthersDidSinceLastSeen() {
        let items = [
            AlertFeedItem(at: at(8, 0), by: "Mom"),
            AlertFeedItem(at: at(10, 0), by: "Mom"),
            AlertFeedItem(at: at(10, 30), by: "Dad"),
            AlertFeedItem(at: at(11, 0)),
            AlertFeedItem(at: at(11, 30), isMine: true),
            // Still to come: a temporary change changing back tonight.
            AlertFeedItem(at: at(23, 0), by: "Mom"),
        ]
        #expect(AlertFeed.unseen(items, seen: at(9, 0), me: "Dad", now: at(12, 0)) == 2)
        #expect(AlertFeed.unseen(items, seen: at(9, 0), me: nil, now: at(12, 0)) == 3)
        #expect(AlertFeed.unseen(items, seen: at(12, 0), me: "Dad", now: at(12, 0)) == 0)
    }

    @Test func firstStartHasNothingNewAndSeenOnlyMovesOn() throws {
        var seen = AlertSeen(now: at(12, 0))
        let items = [AlertFeedItem(at: at(8, 0), by: "Mom"), AlertFeedItem(at: at(11, 59))]
        for kind in AlertFeedKind.allCases {
            #expect(AlertFeed.unseen(items, seen: seen.seen(kind), me: "Dad", now: at(12, 0)) == 0)
        }
        seen.markSeen(.bugs, at: at(13, 0))
        seen.markSeen(.bugs, at: at(10, 0))
        #expect(seen.seen(.bugs) == at(13, 0) && seen.seen(.edits) == at(12, 0))
        let data = try JSONEncoder().encode(seen)
        #expect(try JSONDecoder().decode(AlertSeen.self, from: data) == seen)
    }
}
