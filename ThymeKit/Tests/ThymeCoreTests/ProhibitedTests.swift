import Foundation
import Testing
@testable import ThymeCore

/// The categories the family policy in effect prohibits (PLAN.md "Family policies").
struct ProhibitedTests {
    let kid = testKid.id
    let games = TrackedItem(kidID: testKid.id, kind: .category, identifier: "Games", firstSeen: dayStart)
    let social = TrackedItem(kidID: testKid.id, kind: .category, identifier: "Social", firstSeen: dayStart)
    let roblox = TrackedItem(kidID: testKid.id, kind: .app, identifier: "com.roblox.robloxmobile", category: "Games",
                             firstSeen: dayStart)
    let chess = TrackedItem(kidID: testKid.id, kind: .app, identifier: "com.chess.iphone", category: "Games",
                            firstSeen: dayStart)
    let instagram = TrackedItem(kidID: testKid.id, kind: .app, identifier: "com.burbn.instagram", category: "Social",
                                firstSeen: dayStart)
    var items: [UUID: TrackedItem] {
        Dictionary(uniqueKeysWithValues: [games, social, roblox, chess, instagram].map { ($0.id, $0) })
    }
    var gamesGroup: ItemGroup {
        ItemGroup(id: Policy.categoryGroupID(kid: kid, category: "Games"), name: "Games", items: [games.id],
                  category: "Games")
    }
    var socialGroup: ItemGroup {
        ItemGroup(id: Policy.categoryGroupID(kid: kid, category: "Social"), name: "Social", items: [social.id],
                  category: "Social")
    }
    var policy: Policy { Policy(kidID: kid, groups: [gamesGroup, socialGroup]) }
    let swimming = FamilyPolicy(name: "Swimming", settings: ["Games": .prohibited, "Social": .allowed])

    func inEffect(_ family: FamilyPolicy? = nil, until: Date? = at(16, 45)) -> PolicyInEffect {
        PolicyInEffect(policy: family ?? swimming, mode: "Swimming", until: until)
    }

    func plan(policy: Policy? = nil, items: [UUID: TrackedItem]? = nil, state: EnforcementDayState? = nil,
              inEffect: PolicyInEffect?, now: Date = at(16, 0)) -> EnforcementPlan {
        EnforcementPlanner.plan(policy: policy ?? self.policy, items: items ?? self.items, usage: [:],
                                state: state ?? EnforcementDayState(day: testDay), now: now, inEffect: inEffect,
                                calendar: utc)
    }

    func granted(_ itemID: UUID?, policyID: UUID? = nil, minutes: Int? = nil, modeUntil: Date? = at(16, 45))
        -> EnforcementDayState {
        var state = EnforcementDayState(day: testDay)
        let request = TimeRequest(kidID: kid, itemID: itemID, reason: .prohibited(policyID ?? swimming.id),
                                  minutes: minutes, at: at(15, 50))
        state.grants = [AppliedGrant(grant: TimeGrant(request: request, approved: true, minutes: minutes, at: at(15, 55),
                                                      by: "Parent"),
                                     appliedAt: at(15, 55), modeUntil: modeUntil)]
        return state
    }

    @Test func thePolicyInEffectsProhibitedCategoriesAreShielded() {
        let result = plan(inEffect: inEffect())
        #expect(result.prohibited?.policyID == swimming.id)
        #expect(result.prohibited?.mode == "Swimming")
        #expect(result.prohibited?.until == at(16, 45))
        #expect(result.prohibited?.items == [games.id])
        #expect(result.prohibited?.exceptions == [])
    }

    @Test func nothingWithoutAPolicyOrAProhibitedCategory() {
        #expect(plan(inEffect: nil).prohibited == nil)
        let allowing = FamilyPolicy(name: "Weekend", settings: ["Games": .allowed])
        #expect(plan(inEffect: inEffect(allowing)).prohibited == nil)
        // A category the kid's phone has never seen has nothing to shield.
        let unseen = FamilyPolicy(name: "Travel", settings: ["Travel": .prohibited])
        #expect(plan(inEffect: inEffect(unseen)).prohibited == nil)
    }

    @Test func nothingWhileTheKidsPolicyIsOff() {
        var off = policy
        off.enabled = false
        #expect(plan(policy: off, inEffect: inEffect()).prohibited == nil)
    }

    @Test func alwaysAllowedPasses() {
        var allowing = policy
        allowing.alwaysAllowed = [chess.id]
        let result = plan(policy: allowing, inEffect: inEffect())
        #expect(result.prohibited?.items == [games.id])
        #expect(result.prohibited?.exceptions == [chess.id])
    }

    @Test func aMovedAppGoesWithItsNewCategory() {
        // Roblox moved to Social: shielded with Social, let through Games.
        var moved = policy
        moved.groups = [gamesGroup, ItemGroup(id: socialGroup.id, name: "Social", items: [social.id], category: "Social",
                                              moved: [roblox.id])]
        let socialBanned = FamilyPolicy(name: "Homework", settings: ["Social": .prohibited])
        #expect(plan(policy: moved, inEffect: inEffect(socialBanned)).prohibited?.items == [social.id, roblox.id])
        #expect(plan(policy: moved, inEffect: inEffect()).prohibited?.items == [games.id])
    }

    @Test func aFamilyCategoryShieldsItsApps() {
        var own = policy
        own.groups.append(ItemGroup(name: "Homework", category: "Homework", moved: [chess.id], isOwn: true))
        let homework = FamilyPolicy(name: "Bedtime", settings: ["Homework": .prohibited])
        #expect(plan(policy: own, inEffect: inEffect(homework)).prohibited?.items == [chess.id])
    }

    @Test func applesCategoryCountsWithoutACustomCategory() {
        let bare = Policy(kidID: kid)
        #expect(plan(policy: bare, inEffect: inEffect()).prohibited?.items == [games.id])
    }

    @Test func aGrantForAnAppLetsItThrough() {
        let result = plan(state: granted(roblox.id, minutes: 30), inEffect: inEffect())
        #expect(result.prohibited?.items == [games.id])
        #expect(result.prohibited?.exceptions == [roblox.id])
    }

    @Test func aGrantForTheCategoryLiftsIt() {
        #expect(plan(state: granted(games.id), inEffect: inEffect()).prohibited == nil)
        #expect(plan(state: granted(nil), inEffect: inEffect()).prohibited == nil)
    }

    @Test func aGrantEndsWithItsModeOrPolicy() {
        // The same policy later that day, in another stretch: the grant is over.
        let later = plan(state: granted(games.id), inEffect: inEffect(until: at(20, 0)), now: at(18, 0))
        #expect(later.prohibited?.items == [games.id])
        // A grant for another policy lets nothing through this one.
        #expect(plan(state: granted(games.id, policyID: UUID()), inEffect: inEffect()).prohibited?.items == [games.id])
        // Minutes of the clock for a category, which has no use of its own.
        #expect(plan(state: granted(games.id, minutes: 10), inEffect: inEffect(), now: at(16, 10)).prohibited?.items
            == [games.id])
    }

    @Test func noOneMoreMinute() {
        let state = EnforcementDayState(day: testDay)
        #expect(!state.canTakeExtraMinute(itemID: roblox.id, reason: .prohibited(swimming.id)))
        #expect(TimeRequest(kidID: kid, itemID: roblox.id, reason: .prohibited(swimming.id), minutes: 15, at: at(16, 0))
            .canSelfApprove)
        #expect(MoreTime.restLabel(for: .prohibited(swimming.id)) == "Until the scheduled policy ends")
    }

    @Test func theModeNowGivesItsPolicysProhibitedCategories() {
        let deleted = FamilyPolicy(name: "Old", settings: ["Games": .prohibited], deletedAt: at(9, 0))
        let policies = [swimming.id: swimming, deleted.id: deleted]
        #expect(ModeNow(defaultPolicy: swimming.id).prohibited(policies: policies) == ["Games"])
        #expect(ModeNow(defaultPolicy: deleted.id).prohibited(policies: policies) == [])
        #expect(ModeNow(defaultPolicy: nil).prohibited(policies: policies) == [])
        #expect(swimming.enforcesAnything)
        #expect(!FamilyPolicy(name: "Free").enforcesAnything)
    }

    @Test func theAppsDetailsSayWhy() {
        let details = AppDetails(item: roblox, items: items, policy: policy)
        let result = plan(inEffect: inEffect())
        #expect(details.status(in: result, policy: policy) == .prohibited(mode: "Swimming", until: at(16, 45)))
        let other = AppDetails(item: instagram, items: items, policy: policy)
        #expect(other.status(in: result, policy: policy) == .open)
    }

    @Test func oldPlansAndGrantsStillLoad() throws {
        let plan = try JSONDecoder().decode(EnforcementPlan.self, from: Data("{}".utf8))
        #expect(plan.prohibited == nil)
        let reason = try JSONDecoder().decode(BlockReason.self,
                                              from: JSONEncoder().encode(BlockReason.prohibited(swimming.id)))
        #expect(reason == .prohibited(swimming.id))
    }
}
