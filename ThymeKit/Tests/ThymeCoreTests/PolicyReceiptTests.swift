import Foundation
import Testing
@testable import ThymeCore

/// What a kid's phone says it has taken in, and how parents' phones tell what hasn't arrived (PLAN.md §15.17).
struct PolicyReceiptTests {
    let request = TimeRequest(kidID: testKid.id, itemID: UUID(), reason: .limit(UUID()), minutes: 30, at: at(14, 0))

    /// The kid's requests, by id, as a parent's mirror has them.
    var requests: [UUID: TimeRequest] { [request.id: request] }

    func grant(_ approved: Bool = true, at time: Date = at(14, 5), request: TimeRequest? = nil) -> TimeGrant {
        TimeGrant(request: request ?? self.request, approved: approved, minutes: 20, at: time, by: "Mom")
    }

    func receipt(policy: Date?, received: Date? = nil, grants: [PolicyReceipt.Grant] = []) -> PolicyReceipt {
        PolicyReceipt(kidID: testKid.id, at: at(14, 30), policyUpdatedAt: policy, policyReceivedAt: received,
                      grants: grants)
    }

    @Test func roundTripsThroughJSON() throws {
        let original = receipt(policy: at(13, 0), received: at(13, 1),
                               grants: [PolicyReceipt.Grant(requestID: request.id, appliedAt: at(14, 6))])
        let data = try JSONEncoder.thyme.encode(original)
        let decoded = try JSONDecoder.thyme.decode(PolicyReceipt.self, from: data)
        #expect(decoded == original)
    }

    @Test func notingChangesOnlyWhenThePolicyOrAnswersDo() throws {
        let applied = AppliedGrant(grant: grant(), appliedAt: at(14, 6))
        // A first receipt can't tell when its policy came.
        let first = try #require(PolicyReceipt.noting(nil, kidID: testKid.id, policyUpdatedAt: at(13, 0), applied: [],
                                                      now: at(14, 0)))
        #expect(first.policyReceivedAt == nil)
        #expect(PolicyReceipt.noting(first, kidID: testKid.id, policyUpdatedAt: at(13, 0), applied: [], now: at(14, 1)) == nil)

        let newer = try #require(PolicyReceipt.noting(first, kidID: testKid.id, policyUpdatedAt: at(14, 2), applied: [],
                                                      now: at(14, 3)))
        #expect(newer.policyReceivedAt == at(14, 3))
        #expect(newer.at == at(14, 3))

        let answered = try #require(PolicyReceipt.noting(newer, kidID: testKid.id, policyUpdatedAt: at(14, 2),
                                                         applied: [applied], now: at(14, 6)))
        #expect(answered.applied(request.id)?.appliedAt == at(14, 6))
        #expect(answered.policyReceivedAt == at(14, 3))
        #expect(PolicyReceipt.noting(answered, kidID: testKid.id, policyUpdatedAt: at(14, 2), applied: [applied],
                                     now: at(14, 7)) == nil)

        // Answers older than the receipts keep are dropped.
        let later = at(14, 7).addingTimeInterval(Double(PolicyReceipt.keepDays + 1) * 86400)
        let pruned = try #require(PolicyReceipt.noting(answered, kidID: testKid.id, policyUpdatedAt: at(14, 2),
                                                       applied: [], now: later))
        #expect(pruned.grants.isEmpty)
    }

    @Test func aSaveIsOnThePhoneOnceTheReceiptHasIt() {
        let policy = Policy(kidID: testKid.id, updatedAt: at(14, 0))
        let received = PolicyDelivery.status(policy: policy, receipt: receipt(policy: at(14, 0), received: at(14, 1)),
                                             grants: [], requests: requests, now: at(14, 30), calendar: utc)
        #expect(received.policy == .onPhone(at: at(14, 1)))
        #expect(received.waiting.isEmpty)

        let waiting = PolicyDelivery.status(policy: policy, receipt: receipt(policy: at(13, 0)), grants: [],
                                            requests: requests, now: at(14, 30), calendar: utc)
        #expect(waiting.policy == .waiting(since: at(14, 0)))
        #expect(waiting.waiting == [PolicyDelivery.Waiting(since: at(14, 0), grant: nil)])
    }

    @Test(arguments: [0.0004, 0.001, 0.002])
    func aReceiptAFewMillisecondsBehindCountsAsOnThePhone(behind: TimeInterval) {
        // Older builds' copies of a save's time lost up to 2 ms, and this phone's own copy had part of one more.
        let policy = Policy(kidID: testKid.id, updatedAt: at(14, 0, 0.051))
        let status = PolicyDelivery.status(
            policy: policy, receipt: receipt(policy: at(14, 0, 0.051 - behind), received: at(14, 1)), grants: [],
            requests: requests, now: at(14, 30), calendar: utc)
        #expect(status.policy == .onPhone(at: at(14, 1)))
        #expect(status.waiting.isEmpty)
    }

    @Test func aSaveSoonAfterTheOneOnThePhoneWaits() {
        let policy = Policy(kidID: testKid.id, updatedAt: at(14, 0, 0.1))
        let status = PolicyDelivery.status(policy: policy, receipt: receipt(policy: at(14, 0)), grants: [],
                                           requests: requests, now: at(14, 30), calendar: utc)
        #expect(status.policy == .waiting(since: at(14, 0, 0.1)))
    }

    @Test func aReceiptNewerThanTheMirrorCountsAsOnThePhone() {
        // The other parent saved again, and this mirror hasn't fetched it yet.
        let policy = Policy(kidID: testKid.id, updatedAt: at(14, 0))
        let status = PolicyDelivery.status(policy: policy, receipt: receipt(policy: at(14, 10), received: at(14, 11)),
                                           grants: [], requests: requests, now: at(14, 30), calendar: utc)
        #expect(status.policy == .onPhone(at: at(14, 11)))
    }

    @Test func anOlderBuildIsUnknownAndNeverWaits() {
        let policy = Policy(kidID: testKid.id, updatedAt: at(14, 0))
        let status = PolicyDelivery.status(policy: policy, receipt: nil, grants: [grant()], requests: requests, now: at(16, 0), calendar: utc)
        #expect(status.policy == .unknown)
        #expect(status.grants[request.id] == .unknown)
        #expect(status.waiting.isEmpty)
        #expect(PolicyDelivery.status(policy: nil, receipt: nil, grants: [], requests: requests, now: at(16, 0), calendar: utc).policy == nil)
    }

    @Test func anAnswerAppliedBeforeALaterSaveStaysOnThePhone() {
        let answer = grant(at: at(14, 5))
        let policy = Policy(kidID: testKid.id, updatedAt: at(14, 20))
        let receipt = receipt(policy: at(13, 0), grants: [PolicyReceipt.Grant(requestID: request.id, appliedAt: at(14, 6))])
        let status = PolicyDelivery.status(policy: policy, receipt: receipt, grants: [answer], requests: requests, now: at(14, 30), calendar: utc)
        #expect(status.grants[request.id] == .onPhone(at: at(14, 6)))
        #expect(status.policy == .waiting(since: at(14, 20)))
        #expect(status.waiting == [PolicyDelivery.Waiting(since: at(14, 20), grant: nil)])
    }

    @Test func onlyTodaysParentApprovalsWait() {
        let other = TimeRequest(kidID: testKid.id, itemID: nil, reason: .limit(UUID()), minutes: 10, at: at(14, 0))
        let declined = grant(false, request: other)
        let approved = grant()
        let selfApproved = TimeGrant.selfApproved(
            TimeRequest(kidID: testKid.id, itemID: nil, reason: .limit(UUID()), minutes: 10, at: at(14, 0)),
            by: "Emma", because: "no one answered me", at: at(14, 5))
        let yesterdays = TimeRequest(kidID: testKid.id, itemID: nil, reason: .limit(UUID()), minutes: 10,
                                     at: at(14, 0).addingTimeInterval(-86400))
        let yesterday = grant(at: at(14, 5).addingTimeInterval(-86400), request: yesterdays)
        let all = Dictionary(uniqueKeysWithValues: [request, other, yesterdays].map { ($0.id, $0) })
        let status = PolicyDelivery.status(policy: nil, receipt: receipt(policy: nil),
                                           grants: [approved, declined, selfApproved, yesterday], requests: all, now: at(14, 30),
                                           calendar: utc)
        #expect(status.grants[approved.requestID] == .waiting(since: at(14, 5)))
        #expect(status.grants[declined.requestID] == .waiting(since: at(14, 5)))
        #expect(status.grants[selfApproved.requestID] == nil)
        #expect(status.grants[yesterday.requestID] == .unknown)
        #expect(status.waiting == [PolicyDelivery.Waiting(since: at(14, 5), grant: request.id)])
        // Ended early: nothing left to let through.
        let ended = PolicyDelivery.status(policy: nil, receipt: receipt(policy: nil),
                                          grants: [approved.ending(at: at(14, 10), by: "Dad")], requests: requests, now: at(14, 30),
                                          calendar: utc)
        #expect(ended.waiting.isEmpty)
    }

    @Test func anAnswerAfterMidnightToYesterdaysRequestNeverWaits() {
        // The kid's phone fetches answers only to today's requests, so this one never arrives.
        let late = TimeRequest(kidID: testKid.id, itemID: nil, reason: .limit(UUID()), minutes: 10,
                               at: at(23, 50).addingTimeInterval(-86400))
        let answer = grant(at: at(0, 5), request: late)
        let status = PolicyDelivery.status(policy: nil, receipt: receipt(policy: nil), grants: [answer],
                                           requests: [late.id: late], now: at(14, 30), calendar: utc)
        #expect(status.grants[late.id] == .unknown)
        #expect(status.waiting.isEmpty)
        // A request the mirror doesn't have can't wait either.
        let unknown = PolicyDelivery.status(policy: nil, receipt: receipt(policy: nil), grants: [grant()],
                                            requests: [:], now: at(14, 30), calendar: utc)
        #expect(unknown.grants[request.id] == .unknown)
    }

    @Test func healthWarnsAfterFifteenMinutesUntilTheReceiptCatchesUp() {
        let policy = Policy(kidID: testKid.id, updatedAt: at(14, 0))
        let heartbeat = Heartbeat(kidID: testKid.id, at: at(14, 20), source: .launch,
                                  authStatus: HealthEvaluator.dataAccessStatus, activeActivities: [],
                                  expectedActivities: [], appVersion: "1", backlogCount: 0, lastFireAt: nil)
        func issues(receipt: PolicyReceipt?, now: Date) -> [HealthIssue] {
            let status = PolicyDelivery.status(policy: policy, receipt: receipt, grants: [grant(at: at(14, 0))], requests: requests, now: now,
                                               calendar: utc)
            return HealthEvaluator.issues(latest: heartbeat, lastFireAt: nil, now: now, delivery: status.waiting,
                                          calendar: utc)
        }
        let behind = receipt(policy: at(13, 0))
        #expect(issues(receipt: behind, now: at(14, 10)).isEmpty)
        let late = issues(receipt: behind, now: at(14, 20))
        #expect(late == [.changeNotReceived(since: at(14, 0), grant: nil),
                         .changeNotReceived(since: at(14, 0), grant: request.id)])
        #expect(late.allSatisfy { $0.isUrgent })
        let caughtUp = receipt(policy: at(14, 0), grants: [PolicyReceipt.Grant(requestID: request.id, appliedAt: at(14, 21))])
        #expect(issues(receipt: caughtUp, now: at(14, 25)).isEmpty)
        #expect(issues(receipt: nil, now: at(16, 0)).isEmpty)
    }

    @Test func bundlesCarryOnlyTheKidsReceipt() {
        var bundle = LinkBundle()
        bundle.receipts = [receipt(policy: at(13, 0)),
                           PolicyReceipt(kidID: UUID(), at: at(14, 0), policyUpdatedAt: nil, policyReceivedAt: nil, grants: [])]
        #expect(bundle.only(kid: testKid.id).receipts?.count == 1)
        var filter = LinkSentFilter()
        #expect(filter.unsent(bundle).receipts?.count == 2)
        #expect(filter.unsent(bundle).receipts?.isEmpty == true)
    }
}
