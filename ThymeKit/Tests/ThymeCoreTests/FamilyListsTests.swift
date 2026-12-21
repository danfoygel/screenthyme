import Foundation
import Testing
@testable import ThymeCore

/// The family's lists (PLAN.md §15.15, "The family's lists"): Always Allowed, Uncounted and Blocked compared between kids
/// by what their entries stand for, and changed for several kids at once.
struct FamilyListsTests {
    let anna = Kid(displayName: "Anna"), ben = Kid(displayName: "Ben"), cleo = Kid(displayName: "Cleo")

    /// A kid's phone: Apple's item for each app or website and a scanned one with a token matched to it.
    func phone(_ kid: Kid, _ apps: [String], sites: [String] = [], categories: [String] = []) -> [UUID: TrackedItem] {
        var items: [UUID: TrackedItem] = [:]
        for (kind, identifiers) in [(ItemKind.app, apps), (.domain, sites), (.category, categories)] {
            for identifier in identifiers {
                let data = TrackedItem(kidID: kid.id, kind: kind, identifier: identifier, firstSeen: dayStart)
                var scanned = TrackedItem(kidID: kid.id, kind: kind, identifier: TrackedItem.scannedPrefix + identifier,
                                          tokenData: Data(identifier.utf8), firstSeen: dayStart)
                scanned.match = data.id
                items[data.id] = data
                items[scanned.id] = scanned
            }
        }
        return items
    }

    /// The scanned item for `identifier` on `kid`'s phone: what a list holds.
    func token(_ kid: Kid, _ identifier: String, _ kind: ItemKind = .app) -> UUID {
        TrackedItem.id(kid: kid.id, kind: kind, identifier: TrackedItem.scannedPrefix + identifier)
    }

    @Test func entriesCompareByWhatTheyStandFor() {
        let annaItems = phone(anna, ["com.google.ios.youtube", "com.roblox"], sites: ["poki.com"])
        let benItems = phone(ben, ["com.google.ios.youtube", "com.roblox"], sites: ["poki.com"])
        let annaMember = FamilyMember(policy: Policy(kidID: anna.id), items: annaItems)
        let benMember = FamilyMember(policy: Policy(kidID: ben.id), items: benItems)
        let youtube = FamilyEntry.item(.app, "com.google.ios.youtube")
        #expect(annaMember.entry(of: token(anna, "com.google.ios.youtube")) == youtube)
        #expect(benMember.entry(of: token(ben, "com.google.ios.youtube")) == youtube)
        #expect(annaMember.entry(of: token(anna, "poki.com", .domain)) == .item(.domain, "poki.com"))
        #expect(benMember.id(for: youtube) == token(ben, "com.google.ios.youtube"))
        #expect(benMember.id(for: .item(.app, "com.netflix")) == nil)
    }

    @Test func groupsAndCategoriesCompareByName() {
        let group = ItemGroup(name: "Homework ", items: [])
        let annaGroup = ItemGroup(name: "homework", items: [])
        let games = ItemGroup(id: Policy.categoryGroupID(kid: ben.id, category: "Games"), name: "Games", category: "Games")
        let annaMember = FamilyMember(policy: Policy(kidID: anna.id, alwaysAllowed: [annaGroup.id], groups: [annaGroup]),
                                      items: phone(anna, [], categories: ["Games"]))
        let benMember = FamilyMember(policy: Policy(kidID: ben.id, groups: [group, games]), items: [:])
        #expect(annaMember.entry(of: annaGroup.id) == .group("homework"))
        #expect(benMember.id(for: .group("homework")) == group.id)
        // One kid's custom category and another's Apple category item are the same category.
        #expect(benMember.entry(of: games.id) == .category("Games"))
        #expect(annaMember.entry(of: token(anna, "Games", .category)) == .category("Games"))
        #expect(benMember.id(for: .category("Games")) == games.id)
        #expect(annaMember.id(for: .category("Games")) == token(anna, "Games", .category))
    }

    @Test func aListIsComparedOnlyWithKidsWhosePhoneHasTheApp() {
        let apps = ["com.google.ios.youtube", "com.roblox", "com.netflix"]
        let annaPolicy = Policy(kidID: anna.id, blocked: [token(anna, "com.google.ios.youtube"), token(anna, "com.roblox")])
        let benPolicy = Policy(kidID: ben.id, blocked: [token(ben, "com.google.ios.youtube"), token(ben, "com.netflix")])
        // Cleo has no Roblox: not listing it is no difference.
        let cleoPolicy = Policy(kidID: cleo.id, blocked: [token(cleo, "com.google.ios.youtube")])
        let annaMember = FamilyMember(policy: annaPolicy, items: phone(anna, apps))
        let others = [FamilyMember(policy: benPolicy, items: phone(ben, apps)),
                      FamilyMember(policy: cleoPolicy, items: phone(cleo, ["com.google.ios.youtube", "com.netflix"]))]
        let comparison = FamilyListComparison(.blocked, kid: annaMember, others: others)
        #expect(comparison.leftOutBy == [token(anna, "com.roblox"): [ben.id]])
        #expect(comparison.onlyIn == [token(anna, "com.netflix"): [ben.id]])
        // Each kid's own list matches theirs once everyone's are the same.
        let same = FamilyListComparison(.blocked, kid: others[0], others: [others[0]])
        #expect(same.isEmpty)
    }

    @Test func entriesNoLongerOnThePhoneAreLeftOut() {
        var items = phone(anna, ["com.roblox"])
        items[token(anna, "com.roblox")]?.tokenData = nil
        let annaMember = FamilyMember(policy: Policy(kidID: anna.id, blocked: [token(anna, "com.roblox")]), items: items)
        let benMember = FamilyMember(policy: Policy(kidID: ben.id), items: phone(ben, ["com.roblox"]))
        #expect(FamilyListComparison(.blocked, kid: annaMember, others: [benMember]).isEmpty)
    }

    @Test func uncountedComparesOnlyWhereItsAlwaysAllowed() {
        let apps = ["com.spotify", "com.apple.Music"]
        let anna = FamilyMember(policy: Policy(kidID: self.anna.id, alwaysAllowed: [token(self.anna, "com.spotify")],
                                               uncounted: [token(self.anna, "com.spotify")]), items: phone(self.anna, apps))
        let ben = FamilyMember(policy: Policy(kidID: self.ben.id), items: phone(self.ben, apps))
        let comparison = FamilyListComparison(.uncounted, kid: anna, others: [ben])
        #expect(comparison.isEmpty)
        let spotify = FamilyEntry.item(.app, "com.spotify")
        #expect(ben.applying(FamilyListEdit(kidID: self.ben.id, list: .uncounted, entry: spotify, adding: true)) == nil)
        let allowed = ben.applying(FamilyListEdit(kidID: self.ben.id, list: .alwaysAllowed, entry: spotify, adding: true))!
        let both = FamilyMember(policy: allowed, items: ben.items)
            .applying(FamilyListEdit(kidID: self.ben.id, list: .uncounted, entry: spotify, adding: true))
        #expect(both?.uncounted == [token(self.ben, "com.spotify")])
    }

    @Test func anEditAddsOrRemovesWhatItStandsFor() {
        let apps = ["com.google.ios.youtube"]
        let ben = FamilyMember(policy: Policy(kidID: self.ben.id), items: phone(self.ben, apps))
        let youtube = FamilyEntry.item(.app, "com.google.ios.youtube")
        let added = ben.applying(FamilyListEdit(kidID: self.ben.id, list: .blocked, entry: youtube, adding: true))
        #expect(added?.blocked == [token(self.ben, "com.google.ios.youtube")])
        // Twice changes nothing more.
        let again = FamilyMember(policy: added!, items: ben.items)
        #expect(again.applying(FamilyListEdit(kidID: self.ben.id, list: .blocked, entry: youtube, adding: true)) == added)
        let removed = again.applying(FamilyListEdit(kidID: self.ben.id, list: .blocked, entry: youtube, adding: false))
        #expect(removed?.blocked == [])
        // A phone without the app: nothing to add, and nothing to remove.
        let netflix = FamilyEntry.item(.app, "com.netflix")
        #expect(ben.applying(FamilyListEdit(kidID: self.ben.id, list: .blocked, entry: netflix, adding: true)) == nil)
        #expect(ben.applying(FamilyListEdit(kidID: self.ben.id, list: .blocked, entry: netflix, adding: false)) == ben.policy)
        // Off Always Allowed is off Uncounted too.
        let both = Policy(kidID: self.ben.id, alwaysAllowed: [token(self.ben, "com.google.ios.youtube")],
                          uncounted: [token(self.ben, "com.google.ios.youtube")])
        let off = FamilyMember(policy: both, items: ben.items)
            .applying(FamilyListEdit(kidID: self.ben.id, list: .alwaysAllowed, entry: youtube, adding: false))
        #expect(off?.uncounted == [])
    }

    @Test func groupsMatchByNameWhateverTheyHold() throws {
        // Each kid's "Games" is that kid's own: an edit adds Ben's group, with Ben's apps, not Anna's.
        let annaGames = ItemGroup(name: "Games", items: [token(anna, "com.roblox")])
        let benGames = ItemGroup(name: "Games", items: [token(ben, "com.minecraft")])
        let annaMember = FamilyMember(policy: Policy(kidID: anna.id, blocked: [annaGames.id], groups: [annaGames]),
                                      items: phone(anna, ["com.roblox"]))
        let benMember = FamilyMember(policy: Policy(kidID: ben.id, groups: [benGames]), items: phone(ben, ["com.minecraft"]))
        let entry = try #require(annaMember.entry(of: annaGames.id))
        let added = benMember.applying(FamilyListEdit(kidID: ben.id, list: .blocked, entry: entry, adding: true))
        #expect(added?.blocked == [benGames.id])
        #expect(added?.groups == [benGames])
        // A kid without a group of that name gets nothing.
        let cleoMember = FamilyMember(policy: Policy(kidID: cleo.id), items: phone(cleo, ["com.roblox"]))
        #expect(cleoMember.applying(FamilyListEdit(kidID: cleo.id, list: .blocked, entry: entry, adding: true)) == nil)
    }

    @Test func anAppScannedTwiceIsOneEntry() {
        var items = phone(ben, ["com.roblox"])
        let data = TrackedItem.id(kid: ben.id, kind: .app, identifier: "com.roblox")
        var again = TrackedItem(kidID: ben.id, kind: .app, identifier: TrackedItem.scannedPrefix + "roblox-again",
                                tokenData: Data([9]), firstSeen: dayStart)
        again.match = data
        items[again.id] = again
        let both = Policy(kidID: ben.id, blocked: [token(ben, "com.roblox"), again.id])
        let benMember = FamilyMember(policy: both, items: items)
        let roblox = FamilyEntry.item(.app, "com.roblox")
        #expect(benMember.ids(of: roblox, in: .blocked) == [token(ben, "com.roblox"), again.id])
        // Removing takes both; adding what's there changes nothing; a comparison counts it once.
        #expect(benMember.applying(FamilyListEdit(kidID: ben.id, list: .blocked, entry: roblox, adding: false))?.blocked == [])
        #expect(benMember.applying(FamilyListEdit(kidID: ben.id, list: .blocked, entry: roblox, adding: true)) == both)
        let annaMember = FamilyMember(policy: Policy(kidID: anna.id), items: phone(anna, ["com.roblox"]))
        #expect(FamilyListComparison(.blocked, kid: annaMember, others: [benMember]).onlyIn
                == [token(anna, "com.roblox"): [ben.id]])
        // Only one is added where neither is listed: the one already listed first, else the same one each time.
        let none = FamilyMember(policy: Policy(kidID: ben.id), items: items)
        #expect(none.applying(FamilyListEdit(kidID: ben.id, list: .blocked, entry: roblox, adding: true))?.blocked.count == 1)
    }

    @Test func removingAnAppLeavesTheGroupThatHoldsIt() {
        // Ben blocks Roblox through his "Games" group: removing Roblox for everyone removes only what lists Roblox
        // itself, so Ben's group still blocks it, and the Save sheet shows no change for Ben.
        let games = ItemGroup(name: "Games", items: [token(ben, "com.roblox")])
        let policy = Policy(kidID: ben.id, blocked: [games.id], groups: [games])
        let benMember = FamilyMember(policy: policy, items: phone(ben, ["com.roblox"]))
        let roblox = FamilyEntry.item(.app, "com.roblox")
        #expect(benMember.applying(FamilyListEdit(kidID: ben.id, list: .blocked, entry: roblox, adding: false)) == policy)
    }

    @Test func eachKidGetsOnlyTheirOwnEdits() {
        let apps = ["com.google.ios.youtube", "com.spotify"]
        let ben = FamilyMember(policy: Policy(kidID: self.ben.id), items: phone(self.ben, apps))
        let cleo = FamilyMember(policy: Policy(kidID: self.cleo.id, blocked: [token(self.cleo, "com.google.ios.youtube")]),
                                items: phone(self.cleo, apps))
        let youtube = FamilyEntry.item(.app, "com.google.ios.youtube"), spotify = FamilyEntry.item(.app, "com.spotify")
        let edits = [FamilyListEdit(kidID: self.ben.id, list: .blocked, entry: youtube, adding: true),
                     FamilyListEdit(kidID: self.ben.id, list: .alwaysAllowed, entry: spotify, adding: true),
                     FamilyListEdit(kidID: self.ben.id, list: .uncounted, entry: spotify, adding: true)]
        let changed = ben.applying(edits).policy
        #expect(changed.blocked == [token(self.ben, "com.google.ios.youtube")])
        // In order: Uncounted after Always Allowed holds it.
        #expect(changed.uncounted == [token(self.ben, "com.spotify")])
        // Cleo has none of them: untouched.
        #expect(cleo.applying(edits).policy == cleo.policy)
        // Ticked and unticked before Save: no edit left, so Cleo, who blocked it already, keeps it.
        var pending = FamilyListEdit.appending(FamilyListEdit(kidID: self.cleo.id, list: .blocked, entry: youtube, adding: true), to: [])
        pending = FamilyListEdit.appending(FamilyListEdit(kidID: self.cleo.id, list: .blocked, entry: youtube, adding: false), to: pending)
        #expect(pending.isEmpty)
        #expect(cleo.applying(pending).policy == cleo.policy)
    }

    @Test func theOppositeEditUndoesTheFirst() {
        let youtube = FamilyEntry.item(.app, "com.google.ios.youtube")
        let add = FamilyListEdit(kidID: ben.id, list: .blocked, entry: youtube, adding: true)
        var remove = add
        remove.adding = false
        let edits = FamilyListEdit.appending(add, to: [])
        #expect(edits == [add])
        #expect(FamilyListEdit.appending(add, to: edits) == [add])
        #expect(FamilyListEdit.appending(remove, to: edits).isEmpty)
        var other = add
        other.kidID = cleo.id
        #expect(FamilyListEdit.appending(other, to: edits) == [add, other])
    }
}
