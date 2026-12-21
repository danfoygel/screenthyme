import Foundation
import Testing
@testable import ThymeCore

struct FamilyPolicyTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func aCategoryItDoesntNameIsAllowed() {
        let policy = FamilyPolicy(name: "School", settings: ["Games": .prohibited])
        #expect(policy.setting(for: "Games") == .prohibited)
        #expect(policy.setting(for: "Social") == .allowed)
        #expect(policy.prohibited(of: ["Social", "Games", "Music"]) == ["Games"])
    }

    @Test func settingACategoryStampsTheSave() {
        let policy = FamilyPolicy(name: "School", updatedAt: t0)
            .setting("Games", to: .prohibited, at: t0 + 60)
            .setting("Music", to: .allowed, at: t0 + 120)
        #expect(policy.settings == ["Games": .prohibited, "Music": .allowed])
        #expect(policy.updatedAt == t0 + 120)
    }

    @Test func aBlankNameIsRefusedAndSpacesAreTidied() {
        let policy = FamilyPolicy(name: "School")
        #expect(policy.renamed("   ") == nil)
        #expect(policy.renamed("  Summer   break ", at: t0)?.name == "Summer break")
    }

    @Test func roundTripsAndDropsSettingsALaterBuildAdded() throws {
        let policy = FamilyPolicy(name: "School", settings: ["Games": .prohibited], updatedAt: t0)
        let data = try JSONEncoder.thyme.encode(policy)
        #expect(try JSONDecoder.thyme.decode(FamilyPolicy.self, from: data) == policy)

        var json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["settings"] = ["Games": "prohibited", "Social": "limited"]
        let later = try JSONDecoder.thyme.decode(FamilyPolicy.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(later.settings == ["Games": .prohibited])
    }

    @Test func theLaterSaveWinsAndADeletionWinsATie() {
        let policy = FamilyPolicy(name: "School", updatedAt: t0)
        let edited = policy.setting("Games", to: .prohibited, at: t0 + 60)
        let deleted = policy.deleted(at: t0 + 30)
        #expect(FamilyPolicy.newer(edited, deleted) == edited)
        #expect(FamilyPolicy.newer(deleted, edited) == edited)
        #expect(FamilyPolicy.newer(nil, deleted) == deleted)

        let deletedSameTime = edited.deleted(at: t0 + 60)
        #expect(FamilyPolicy.newer(edited, deletedSameTime).isDeleted)
        #expect(FamilyPolicy.newer(deletedSameTime, edited).isDeleted)
    }

    @Test func listsThoseNotDeletedByName() {
        var policies = FamilyPolicies()
        let school = FamilyPolicy(name: "school", updatedAt: t0)
        let weekend = FamilyPolicy(name: "Weekend", updatedAt: t0)
        let old = FamilyPolicy(name: "Old", updatedAt: t0)
        policies.merge([weekend, school, old])
        policies.merge([old.deleted(at: t0 + 1)])
        #expect(policies.listed.map(\.name) == ["school", "Weekend"])
        #expect(policies.all.count == 3)
        // An older copy arriving later doesn't undo the deletion.
        policies.merge([old])
        #expect(policies.listed.map(\.name) == ["school", "Weekend"])
    }

    @Test func namesAreOneEachIgnoringCaseAndSpaces() {
        var policies = FamilyPolicies()
        let school = FamilyPolicy(name: "School")
        policies.merge([school, FamilyPolicy(name: "New policy")])
        #expect(policies.isTaken(" school "))
        #expect(!policies.isTaken("School", except: school.id))
        #expect(policies.isTaken(""))
        #expect(policies.newName() == "New policy 2")
        // A deleted policy's name is free again.
        policies.merge([school.deleted()])
        #expect(!policies.isTaken("School"))
    }

    @Test func setsApplesCategoriesAndTheFamilysOwnByName() {
        let kid = UUID()
        let family = FamilyCategories(policies: [Policy(kidID: kid, groups: [
            ItemGroup(name: "Music", category: "Music", isOwn: true),
            ItemGroup(name: "Apps for school", category: "Education"),
        ])])
        let categories = FamilyPolicies.categories(family: family)
        #expect(Set(categories) == CustomCategories.appleCategories.union(["Music"]))
        // Sorted by the name each shows with: Education shows as "Apps for school".
        #expect(categories.first == "Education")
        #expect(categories.firstIndex(of: "Music")! < categories.firstIndex(of: "Other")!)
    }
}
