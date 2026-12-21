import Foundation
import Testing
@testable import ThymeCore

/// Two parents' phones saving the same kid's policy from the same starting copy (`base`): the server has the other
/// phone's save, and this phone's (`ours`) is merged on top of it.
struct PolicyMergeTests {
    let kid = testKid.id
    let roblox = UUID(), youtube = UUID(), maps = UUID()
    let games = AppLimit(name: "Games", items: [UUID()], minutes: 60)
    let video = AppLimit(name: "Video", items: [UUID()], minutes: 30)
    let bedtime = DowntimeWindow(name: "Bedtime", startMinute: 21 * 60, endMinute: 7 * 60)

    var base: Policy { Policy(kidID: kid, updatedAt: at(9, 0), downtime: [bedtime], limits: [games, video]) }

    func edited(_ change: (inout Policy) -> Void) -> Policy {
        var policy = base
        change(&policy)
        return policy
    }

    @Test func editsToDifferentFieldsBothSurvive() {
        let server = edited { $0.downtime[0].endMinute = 8 * 60 }
        let ours = edited { $0.limits[0].minutes = 90 }
        let merged = server.merging(ours, base: base)
        #expect(merged.downtime[0].endMinute == 8 * 60)
        #expect(merged.limits[0].minutes == 90)
        #expect(merged.limits[1] == video)
    }

    @Test func theSameFieldGoesToTheLaterSave() {
        let server = edited { $0.limits[0].minutes = 45 }
        let ours = edited { $0.limits[0].minutes = 120 }
        #expect(server.merging(ours, base: base).limits[0].minutes == 120)
    }

    @Test func itemsAddedOnEachPhoneAreAllThere() {
        let server = edited { $0.alwaysAllowed = [maps] }
        let ours = edited { $0.alwaysAllowed = [youtube]; $0.blocked = [roblox] }
        let merged = server.merging(ours, base: base)
        #expect(merged.alwaysAllowed == [maps, youtube])
        #expect(merged.blocked == [roblox])
    }

    @Test func aLimitDeletedOnTheOtherPhoneStaysDeleted() {
        let server = edited { $0.limits.removeAll { $0.id == games.id } }
        let ours = edited { $0.limits[0].minutes = 90; $0.limits[1].minutes = 40 }
        let merged = server.merging(ours, base: base)
        #expect(merged.limits.map(\.id) == [video.id])
        #expect(merged.limits[0].minutes == 40)
    }

    @Test func aLimitAddedOnEachPhoneIsKept() {
        let homework = AppLimit(name: "Homework", items: [UUID()], minutes: 20)
        let social = AppLimit(name: "Social", items: [UUID()], minutes: 15)
        let server = edited { $0.limits.append(social) }
        let ours = edited { $0.limits.append(homework); $0.limits.removeAll { $0.id == video.id } }
        let merged = server.merging(ours, base: base)
        #expect(Set(merged.limits.map(\.id)) == [games.id, social.id, homework.id])
    }

    @Test func rulesetsMergeByIDAndAChoiceSurvivesARulesetEdit() {
        let withSets = base.withDefaultRuleSets()
        let first = withSets.ruleSets[0], second = withSets.ruleSets[1]
        var server = withSets
        server.ruleSets[0].limits[0].minutes = 75
        server.blocked = [roblox]
        var ours = withSets
        ours.ruleSets[1].downtime = []
        ours.ruleSetChoice = RuleSetChoice(ruleSet: second, days: 2, at: at(10, 0), by: "Parent", calendar: utc)
        let merged = server.merging(ours, base: withSets)
        #expect(merged.ruleSets.first { $0.id == first.id }?.limits[0].minutes == 75)
        #expect(merged.blocked == [roblox])
        #expect(merged.ruleSets.allSatisfy { $0.blocked == [roblox] })
        #expect(merged.ruleSets.first { $0.id == second.id }?.downtime.isEmpty == true)
        #expect(merged.ruleSetChoice?.ruleSetID == second.id)
    }

    @Test func anUnblockSurvivesARulesetEditOnTheOtherPhone() {
        let withSets = edited { $0.blocked = [roblox, youtube] }.withDefaultRuleSets()
        var unblocked = withSets
        unblocked.blocked.remove(roblox)
        var downtime = withSets
        downtime.ruleSets[1].downtime = []
        // Either order: the unblock stays, in the policy and every ruleset's copy, and so does the Downtime edit.
        for merged in [unblocked.merging(downtime, base: withSets), downtime.merging(unblocked, base: withSets)] {
            #expect(merged.blocked == [youtube])
            #expect(merged.ruleSets.allSatisfy { $0.blocked == [youtube] })
            #expect(merged.ruleSets[1].downtime.isEmpty)
            #expect(merged.ruleSets[0].downtime.map(\.name) == ["Bedtime"])
        }
    }

    @Test func temporaryChangesFromBothPhonesAreKept() {
        func temporary(_ after: Policy) -> TemporaryChange {
            TemporaryChange(id: UUID(), until: .distantFuture, before: base, after: after)
        }
        var server = edited { $0.limits[0].minutes = 90 }
        server.temporary = [temporary(server)]
        var ours = edited { $0.blocked = [roblox] }
        ours.temporary = [temporary(ours)]
        let merged = server.merging(ours, base: base)
        #expect(Set(merged.temporary.map(\.id)) == Set((server.temporary + ours.temporary).map(\.id)))
    }

    @Test func withoutAnotherSaveTheResultIsOurs() {
        var ours = edited { $0.limits[0].minutes = 90; $0.enabled = false; $0.restrictions.denySiri = true }
        ours.ruleSetChoice = nil
        #expect(base.merging(ours, base: base) == ours)
    }

    @Test func restrictionsMergeSettingBySetting() {
        let server = edited { $0.restrictions.denySiri = true }
        let ours = edited { $0.restrictions.denyAppRemoval = true }
        let merged = server.merging(ours, base: base)
        #expect(merged.restrictions.denySiri && merged.restrictions.denyAppRemoval)
    }
}
