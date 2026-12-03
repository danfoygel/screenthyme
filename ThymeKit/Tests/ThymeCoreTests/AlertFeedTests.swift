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
        let shown = AlertFeed.alerts(alerts, requests: [request, later], grants: [selfApproved], rules: [:])
        #expect(shown.map(\.at) == [at(10, 0), at(12, 0)])
        // A rule's alert is never a request's, even at the same moment.
        #expect(AlertFeed.alerts([alert(at(9, 0), item: app, rule: UUID())], requests: [request], grants: [],
                                 rules: [:]).count == 1)
    }

    @Test func firstUsesGoUnderNewOnly() {
        let newApp = Rule(kidID: testKid.id, condition: .newApp)
        let daily = Rule(kidID: testKid.id, condition: .dailyThreshold(itemID: app, minutes: 60))
        let rules = [newApp.id: newApp, daily.id: daily]
        let first = AlertRecord(kidID: testKid.id, ruleID: newApp.id, itemID: app, at: at(9, 0), title: "Kid: new app",
                                body: "First time using Maps.")
        let over = AlertRecord(kidID: testKid.id, ruleID: daily.id, itemID: app, at: at(10, 0), title: "Kid: Maps over 60 min",
                               body: "60 min on Maps today.")
        // A deleted "New app used" rule's alert, told by its words; a deleted rule's other alerts stay Alerts'.
        let orphan = AlertRecord(kidID: testKid.id, ruleID: UUID(), itemID: app, at: at(11, 0), title: "Kid: new website",
                                 body: "First time using example.com.")
        let orphanOther = AlertRecord(kidID: testKid.id, ruleID: UUID(), itemID: app, at: at(11, 30),
                                      title: "Kid: long session", body: "On the phone for 61 min straight, mostly Maps.")
        // Not a rule's: the phone losing data access.
        let access = AlertRecord(kidID: testKid.id, ruleID: nil, itemID: nil, at: at(12, 0), title: "Kid: lost usage data",
                                 body: "First time using nothing.")
        let all = [first, over, orphan, orphanOther, access]
        #expect(AlertFeed.newApps(all, rules: rules).map(\.id) == [first.id, orphan.id])
        #expect(AlertFeed.alerts(all, requests: [], grants: [], rules: rules).map(\.id) == [over.id, orphanOther.id, access.id])
        // A rule's own kind wins over its words.
        let worded = AlertRecord(kidID: testKid.id, ruleID: daily.id, itemID: app, at: at(13, 0), title: "x",
                                 body: "First time using Maps.")
        #expect(!AlertFeed.isNewApp(worded, rules: rules))

        // Each part counts its own new ones.
        let seen = at(10, 30)
        let newCount = AlertFeed.unseen(AlertFeed.newApps(all, rules: rules).map { AlertFeedItem(at: $0.at) },
                                        seen: seen, me: "Dad", now: at(14, 0))
        let alertCount = AlertFeed.unseen(AlertFeed.alerts(all, requests: [], grants: [], rules: rules)
            .map { AlertFeedItem(at: $0.at) }, seen: seen, me: "Dad", now: at(14, 0))
        #expect(newCount == 1 && alertCount == 2)
    }

    @Test func newPartStartsWhereAlertsWasSeen() throws {
        var seen = AlertSeen(now: at(8, 0))
        seen.markSeen(.alerts, at: at(10, 0))
        // As saved before the New part: its date left out.
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(seen)) as? [String: Any])
        var dates = try #require(object["dates"] as? [Any])
        let index = try #require(dates.firstIndex { $0 as? String == AlertFeedKind.newApps.rawValue })
        dates.removeSubrange(index...index + 1)
        object["dates"] = dates
        let old = try JSONDecoder().decode(AlertSeen.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(old.seen(.newApps) == at(10, 0) && old.seen(.edits) == at(8, 0))
        var marked = old
        marked.markSeen(.newApps, at: at(11, 0))
        #expect(marked.seen(.newApps) == at(11, 0) && marked.seen(.alerts) == at(10, 0))
        // Opening Alerts before New is ever opened leaves New where it started, kept once saved again.
        var alertsFirst = old
        alertsFirst.markSeen(.alerts, at: at(12, 0))
        #expect(alertsFirst.seen(.newApps) == at(10, 0) && alertsFirst.seen(.alerts) == at(12, 0))
        let saved = try JSONDecoder().decode(AlertSeen.self, from: JSONEncoder().encode(alertsFirst))
        #expect(saved == alertsFirst && saved.seen(.newApps) == at(10, 0))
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
