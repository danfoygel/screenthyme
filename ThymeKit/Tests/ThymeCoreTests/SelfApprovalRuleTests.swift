import Foundation
import Testing
@testable import ThymeCore

/// The parents' switch for self-approval and the wait before it (PLAN.md §15.11).
struct SelfApprovalRuleTests {
    let request = TimeRequest(kidID: testKid.id, itemID: UUID(), reason: .limit(UUID()), minutes: 30, at: at(16, 40))

    @Test func withNoWaitItOpensAtOnce() {
        #expect(SelfApprovalRule(waitMinutes: 0).availability(for: request, at: at(16, 40)) == .now)
    }

    @Test func byDefaultItOpensAfterTenMinutes() {
        #expect(SelfApprovalRule().availability(for: request, at: at(16, 40)) == .after(at(16, 50)))
        #expect(Policy(kidID: testKid.id).selfApproval == SelfApprovalRule(enabled: true, waitMinutes: 10))
    }

    @Test func aWaitCountsFromTheRequest() {
        let rule = SelfApprovalRule(waitMinutes: 10)
        #expect(rule.availability(for: request, at: at(16, 40)) == .after(at(16, 50)))
        #expect(rule.availability(for: request, at: at(16, 49)) == .after(at(16, 50)))
        #expect(rule.availability(for: request, at: at(16, 50)) == .now)
        #expect(rule.availability(for: request, at: at(17, 30)) == .now)
    }

    @Test func offMeansNever() {
        let rule = SelfApprovalRule(enabled: false, waitMinutes: 10)
        #expect(rule.availability(for: request, at: at(18, 0)) == .never)
    }

    @Test func blockedAndAlwaysAllowNeverOpen() {
        let blocked = TimeRequest(kidID: testKid.id, itemID: UUID(), reason: .blocked, minutes: 15, at: at(16, 40))
        let always = TimeRequest(kidID: testKid.id, itemID: UUID(), reason: .alwaysAllow, minutes: nil, at: at(16, 40))
        #expect(SelfApprovalRule().availability(for: blocked, at: at(17, 0)) == .never)
        #expect(SelfApprovalRule().availability(for: always, at: at(17, 0)) == .never)
    }

    @Test func policiesSavedBeforeTheSwitchGetTheDefaultWait() throws {
        let policy = Policy(kidID: testKid.id, selfApproval: SelfApprovalRule(enabled: false, waitMinutes: 15))
        var json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(policy)) as? [String: Any])
        json["selfApproval"] = nil
        let decoded = try JSONDecoder().decode(Policy.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded.selfApproval == SelfApprovalRule(enabled: true, waitMinutes: 10))
        #expect(try JSONDecoder().decode(Policy.self, from: JSONEncoder().encode(policy)).selfApproval == policy.selfApproval)
    }

    @Test func changesShowInTheHistory() {
        let old = Policy(kidID: testKid.id, selfApproval: SelfApprovalRule(waitMinutes: 0))
        var waits = old
        waits.selfApproval.waitMinutes = 15
        var off = waits
        off.selfApproval.enabled = false
        func describe(_ edits: [PolicyEdit]) -> [String] {
            edits.flatMap { edit in
                let line = edit.describe(calendar: utc) { _ in "?" }
                return [line.title] + line.details
            }
        }
        #expect(describe(PolicyEdit.between(old, waits))
            == ["Changed self-approval", "After 15 min with no answer", "Was At once"])
        #expect(describe(PolicyEdit.between(waits, off)) == ["Turned self-approval off", "Was After 15 min with no answer"])
        #expect(describe(PolicyEdit.between(off, waits)) == ["Turned self-approval on", "After 15 min with no answer"])
        // The wait doesn't matter while it's off.
        var offLonger = off
        offLonger.selfApproval.waitMinutes = 30
        #expect(PolicyEdit.between(off, offLonger).isEmpty)
    }

    @Test func temporaryChangesChangeBack() {
        let policy = Policy(kidID: testKid.id)
        var new = policy
        new.selfApproval = SelfApprovalRule(enabled: false)
        let change = TemporaryChange(id: UUID(), until: at(24, 0), before: policy, after: new)
        #expect(new.reverting(change).selfApproval == policy.selfApproval)
    }

    @Test func turningItOffSurvivesAnotherParentsSave() {
        let base = Policy(kidID: testKid.id)
        var ours = base
        ours.selfApproval.enabled = false
        var theirs = base
        theirs.limitWarningPercents = [75]
        let merged = theirs.merging(ours, base: base)
        #expect(!merged.selfApproval.enabled && merged.limitWarningPercents == [75])
        // Their save on top of ours, started before it, keeps it off too.
        #expect(!merged.merging(theirs, base: base).selfApproval.enabled)
    }

    @Test func anotherParentsSaveKeepsTheSwitch() {
        let base = Policy(kidID: testKid.id)
        var ours = base
        ours.selfApproval.waitMinutes = 20
        var theirs = base
        theirs.blocked = [UUID()]
        let merged = theirs.merging(ours, base: base)
        #expect(merged.selfApproval.waitMinutes == 20 && merged.blocked == theirs.blocked)
    }
}
