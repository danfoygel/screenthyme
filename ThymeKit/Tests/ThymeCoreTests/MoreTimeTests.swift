import Foundation
import Testing
@testable import ThymeCore

/// How much more time a kid asks for and a parent gives, and how the Alerts list says what was asked and given.
struct MoreTimeTests {
    let request = TimeRequest(kidID: testKid.id, itemID: UUID(), reason: .limit(UUID()), minutes: 60, at: at(16, 41))

    @Test func stepsMoveToTheNextAmountAndStopAtTheEnds() {
        #expect(MoreTime.step(15, up: true) == 20)
        #expect(MoreTime.step(15, up: false) == 10)
        #expect(MoreTime.step(25, up: true) == 30)
        #expect(MoreTime.step(25, up: false) == 20)
        #expect(MoreTime.step(240, up: true) == 240)
        #expect(MoreTime.step(5, up: false) == 5)
    }

    @Test func amountsReadAsMinutesOrHours() {
        #expect(MoreTime.describe(minutes: 1) == "1 more minute")
        #expect(MoreTime.describe(minutes: 20) == "20 more minutes")
        #expect(MoreTime.describe(minutes: 60) == "1 more hour")
        #expect(MoreTime.describe(minutes: 90) == "1 h 30 min more")
        #expect(MoreTime.describe(minutes: 180) == "3 more hours")
        #expect(MoreTime.describe(minutes: nil) == "the rest of today")
    }

    @Test func outcomeSaysWhatWasGivenOnlyWhenItDiffers() {
        func answer(_ approved: Bool, _ minutes: Int?) -> TimeGrant {
            TimeGrant(request: request, approved: approved, minutes: minutes, at: at(16, 42), by: "Mom")
        }
        #expect(MoreTime.outcome(of: request, answer: nil) == "Asked for 1 more hour · not answered yet")
        #expect(MoreTime.outcome(of: request, answer: answer(true, 60)) == "Asked for 1 more hour · Mom said yes")
        #expect(MoreTime.outcome(of: request, answer: answer(true, 30))
            == "Asked for 1 more hour · Mom gave 30 more minutes")
        #expect(MoreTime.outcome(of: request, answer: answer(true, nil))
            == "Asked for 1 more hour · Mom gave the rest of today")
        #expect(MoreTime.outcome(of: request, answer: answer(false, nil)) == "Asked for 1 more hour · Mom said no")
        #expect(MoreTime.outcome(of: request, answer: answer(true, 30).ending(at: at(16, 50), by: "Dad"))
            == "Asked for 1 more hour · Mom gave 30 more minutes · Dad ended it early")
    }

    @Test func selfApprovalGivesWhatWasAskedAndSaysSo() {
        let grant = TimeGrant.selfApproved(request, by: "Sam", because: "Need the map to get home", at: at(16, 50))
        #expect(grant.approved && grant.minutes == 60 && grant.requestID == request.id && grant.itemID == request.itemID)
        #expect(grant.isSelfApproved && grant.by == "Sam")
        #expect(MoreTime.outcome(of: request, answer: grant) == "Asked for 1 more hour · self-approved, no parent answered")
        #expect(MoreTime.outcome(of: request, answer: grant.ending(at: at(16, 55), by: "Mom"))
            == "Asked for 1 more hour · self-approved, no parent answered · Mom ended it early")
        let parents = TimeGrant(request: request, approved: true, minutes: 60, at: at(16, 50), by: "Mom")
        #expect(!parents.isSelfApproved)
    }

    @Test func onlyDowntimeAndLimitRequestsCanBeSelfApproved() {
        func request(_ reason: BlockReason) -> TimeRequest {
            TimeRequest(kidID: testKid.id, itemID: UUID(), reason: reason, minutes: 15, at: at(16, 41))
        }
        #expect(request(.downtime(UUID())).canSelfApprove)
        #expect(request(.limit(UUID())).canSelfApprove)
        #expect(!request(.blocked).canSelfApprove)
        #expect(!request(.alwaysAllow).canSelfApprove)
    }

    @Test func grantsSavedBeforeSelfApprovalStillDecode() throws {
        let old = TimeGrant(request: request, approved: true, minutes: 30, at: at(16, 42), by: "Mom")
        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder.thyme.encode(old)) as? [String: Any])
        json["selfApproval"] = nil
        let decoded = try JSONDecoder.thyme.decode(TimeGrant.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded == old && !decoded.isSelfApproved)
    }

    @Test func selfApprovalAlertsFindTheirGrant() {
        let grant = TimeGrant.selfApproved(request, by: "Sam", because: "Need the map to get home", at: at(16, 50))
        let parents = TimeGrant(request: request, approved: true, minutes: 60, at: at(16, 50), by: "Mom")
        let alert = AlertRecord(kidID: testKid.id, ruleID: nil, itemID: request.itemID, at: grant.at, title: "", body: "")
        #expect(TimeGrant.selfApproved(with: alert, from: [parents, grant]) == grant)
        #expect(TimeGrant.selfApproved(with: alert, from: [parents]) == nil)
        var asked = alert
        asked.at = request.at
        #expect(TimeGrant.selfApproved(with: asked, from: [grant]) == nil)
    }

    @Test func alertsFindTheRequestTheyWereSentWith() {
        let other = TimeRequest(kidID: testKid.id, itemID: UUID(), reason: .blocked, minutes: 15, at: at(16, 41))
        let alert = AlertRecord(kidID: testKid.id, ruleID: nil, itemID: request.itemID,
                                at: request.at.addingTimeInterval(0.0004), title: "", body: "")
        #expect(TimeRequest.sent(with: alert, from: [other, request]) == request)
        var ruleAlert = alert
        ruleAlert.ruleID = UUID()
        #expect(TimeRequest.sent(with: ruleAlert, from: [request]) == nil)
        var later = alert
        later.at = request.at.addingTimeInterval(60)
        #expect(TimeRequest.sent(with: later, from: [request]) == nil)
    }

    @Test func listTitleDropsOnlyALeadingWarning() {
        func title(_ text: String) -> String {
            AlertRecord(kidID: testKid.id, ruleID: nil, itemID: nil, at: at(16, 41), title: text, body: "").listTitle
        }
        #expect(title("\u{26A0}\u{FE0F} Kid self-approved more time") == "Kid self-approved more time")
        #expect(title("\u{26A0} Kid self-approved more time") == "Kid self-approved more time")
        #expect(title("Kid asked for more time") == "Kid asked for more time")
        #expect(title("Kid \u{26A0}\u{FE0F} self-approved") == "Kid \u{26A0}\u{FE0F} self-approved")
    }

    @Test func alertsBodyNamesTheItemOrNot() {
        func alert(_ body: String) -> AlertRecord {
            AlertRecord(kidID: testKid.id, ruleID: nil, itemID: UUID(), at: at(16, 41), title: "", body: body)
        }
        let named = alert("Asked for 1 more hour for sound555 during Downtime.")
        #expect(named.namesItem("sound555"))
        #expect(named.namesItem("Sound555"))
        #expect(!named.namesItem("Maps"))
        #expect(!named.namesItem(""))
        #expect(!alert("Asked for 1 more hour for this app during Downtime.").namesItem("sound555"))
    }

    @Test func alertsBodyNamesTheItemOnlyInItsOwnWords() {
        func alert(_ body: String) -> AlertRecord {
            AlertRecord(kidID: testKid.id, ruleID: nil, itemID: UUID(), at: at(16, 41), title: "", body: body)
        }
        // The kid's note or reason doesn't count: the body itself says only "this app".
        let noted = alert("1 more hour for this app during Downtime. \u{201C}need my notes\u{201D}")
        #expect(!noted.namesItem("Notes"))
        let reasoned = alert("No parent answered. 1 more hour for this app during Downtime. Why: \u{201C}Maps homework\u{201D}")
        #expect(!reasoned.namesItem("Maps"))
        #expect(alert("Always allow Notes, even during Downtime and over limits. \u{201C}Notes for school\u{201D}")
            .namesItem("Notes"))
        // Only the whole name: a one-letter app isn't in "exam", nor "Map" in "Maps".
        let short = alert("1 more hour for this app during Downtime, next exam.")
        #expect(!short.namesItem("X"))
        #expect(alert("1 more hour for X during Downtime.").namesItem("x"))
        #expect(!alert("1 more hour for Maps during Downtime.").namesItem("Map"))
        // A later whole match still counts after an earlier partial one, and names ending in punctuation match.
        #expect(alert("Next, 1 more hour for X during Downtime.").namesItem("X"))
        #expect(alert("1 more hour for Disney+ during Downtime.").namesItem("Disney+"))
        #expect(alert("1 more hour for youtube.com, though it isn't allowed.").namesItem("youtube.com"))
    }

    @Test func alertsBodyNamesTheItemSpelledDifferently() {
        func alert(_ body: String) -> AlertRecord {
            AlertRecord(kidID: testKid.id, ruleID: nil, itemID: UUID(), at: at(16, 41), title: "", body: body)
        }
        // Apple's list and the alert can spell one app with different spaces or punctuation.
        #expect(alert("First time using Digi-Key.").namesItem("DigiKey"))
        #expect(alert("First time using DigiKey.").namesItem("Digi-Key"))
        #expect(alert("First time using Digi Key.").namesItem("digikey"))
        // Still only whole words: not a name that's part of a longer one, nor one made only of punctuation.
        #expect(!alert("First time using Digi-Keyboard.").namesItem("DigiKey"))
        #expect(!alert("First time using SuperDigi-Key.").namesItem("DigiKey"))
        #expect(!alert("First time using -.").namesItem("-"))
    }

    @Test func alertsBodyFindsAWebsitesNameForItsLink() {
        func alert(_ body: String) -> AlertRecord {
            AlertRecord(kidID: testKid.id, ruleID: nil, itemID: UUID(), at: at(16, 41), title: "", body: body)
        }
        let body = alert("First time using Example.com.")
        let range = body.rangeNaming(["Nickname", "example.com"])
        #expect(range.map { String(body.body[$0]) } == "Example.com")
        // Not in the kid's quoted words, and nil when the body names it by none of them.
        #expect(alert("First time using this. \u{201C}example.com\u{201D}").rangeNaming(["example.com"]) == nil)
        #expect(body.rangeNaming(["", "other.org"]) == nil)
        // Only a whole name: not "art" inside "Started", but the name later in the sentence.
        let started = alert("Started art over its limit.")
        let whole = started.rangeNaming(["art"])
        #expect(whole.map { started.body.distance(from: started.body.startIndex, to: $0.lowerBound) } == 8)
        #expect(alert("Started over its limit.").rangeNaming(["art"]) == nil)
        // Spelled differently, the range covers the body's own spelling.
        let spelled = alert("First time using Digi-Key.")
        #expect(spelled.rangeNaming(["DigiKey"]).map { String(spelled.body[$0]) } == "Digi-Key")
    }

    @Test func onlyWebsitesWithAPlainHostHaveAnAddress() {
        let site = TrackedItem(kidID: testKid.id, kind: .domain, identifier: "tickets.example-site.com", firstSeen: at(9, 0))
        #expect(site.webURL?.absoluteString == "https://tickets.example-site.com")
        #expect(TrackedItem(kidID: testKid.id, kind: .app, identifier: "com.example.app", firstSeen: at(9, 0)).webURL == nil)
        #expect(TrackedItem(kidID: testKid.id, kind: .domain, identifier: "example.com/path?x", firstSeen: at(9, 0)).webURL == nil)
        #expect(TrackedItem(kidID: testKid.id, kind: .domain, identifier: "", firstSeen: at(9, 0)).webURL == nil)
    }
}

/// A request that has no answer by the end of its day expires: it's neither open nor declined.
struct ExpiredRequestTests {
    let request = TimeRequest(kidID: testKid.id, itemID: UUID(), reason: .limit(UUID()), minutes: 60, at: at(16, 41))

    @Test func anUnansweredRequestStaysOpenUntilMidnight() {
        #expect(request.state(answer: nil, now: at(16, 41), calendar: utc) == .open)
        #expect(request.state(answer: nil, now: at(23, 59, 59), calendar: utc) == .open)
        #expect(request.state(answer: nil, now: at(24, 0), calendar: utc) == .expired)
        #expect(request.state(answer: nil, now: at(24 * 5, 0), calendar: utc) == .expired)
    }

    @Test func anAnswerIsKeptAfterItsDay() {
        let no = TimeGrant(request: request, approved: false, minutes: nil, at: at(16, 45), by: "Mom")
        #expect(request.state(answer: no, now: at(30, 0), calendar: utc) == .answered)
        #expect(MoreTime.outcome(of: request, answer: no, now: at(30, 0), calendar: utc) == "Asked for 1 more hour · Mom said no")
    }

    @Test func theDayEndsAtMidnightWhereThePhoneIs() {
        // 23:30 UTC is already the next day two hours east.
        var east = utc
        east.timeZone = TimeZone(secondsFromGMT: 2 * 3600)!
        let late = TimeRequest(kidID: testKid.id, itemID: nil, reason: .breakTime, minutes: 10, at: at(21, 30))
        #expect(late.state(answer: nil, now: at(23, 30), calendar: utc) == .open)
        #expect(late.state(answer: nil, now: at(23, 30), calendar: east) == .expired)
    }

    @Test func anExpiredRequestSaysSoNotDeclined() {
        #expect(MoreTime.outcome(of: request, answer: nil, now: at(24, 1), calendar: utc)
            == "Asked for 1 more hour · expired, not answered")
        let always = TimeRequest(kidID: testKid.id, itemID: UUID(), reason: .alwaysAllow, minutes: nil, at: at(9, 0))
        #expect(MoreTime.outcome(of: always, answer: nil, now: at(20, 0), calendar: utc) == "Not answered yet")
        #expect(MoreTime.outcome(of: always, answer: nil, now: at(33, 0), calendar: utc) == "Expired, not answered")
    }
}

private extension MoreTime {
    /// The same afternoon as the requests in `MoreTimeTests`.
    static func outcome(of request: TimeRequest, answer: TimeGrant?) -> String {
        outcome(of: request, answer: answer, now: at(17, 0), calendar: utc)
    }
}
