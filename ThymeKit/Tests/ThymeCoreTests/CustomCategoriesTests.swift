import Foundation
import Testing
@testable import ThymeCore

/// Custom categories (PLAN.md §15.14): Apple's categories as groups, with apps and websites moved between them.
struct CustomCategoriesTests {
    let kid = testKid.id

    func item(_ kind: ItemKind, _ identifier: String, category: String? = nil) -> TrackedItem {
        TrackedItem(kidID: testKid.id, kind: kind, identifier: identifier, category: category, firstSeen: dayStart)
    }

    func scanned(_ kind: ItemKind, _ name: String, match: TrackedItem) -> TrackedItem {
        var item = TrackedItem(kidID: testKid.id, kind: kind, identifier: TrackedItem.scannedPrefix + name,
                               tokenData: Data(name.utf8), firstSeen: dayStart)
        item.match = match.id
        return item
    }

    var games: TrackedItem { item(.category, "Games") }
    var other: TrackedItem { item(.category, "Other") }
    var roblox: TrackedItem { item(.app, "com.roblox.robloxmobile", category: "Games") }
    var site: TrackedItem { item(.domain, "realenginesimulator.com", category: "Other") }
    var maps: TrackedItem { item(.domain, "maps.example.com", category: "Other") }
    var scannedGames: TrackedItem { scanned(.category, "games", match: games) }
    var scannedOther: TrackedItem { scanned(.category, "other", match: other) }
    var scannedSite: TrackedItem { scanned(.domain, "site", match: site) }

    var items: [UUID: TrackedItem] {
        Dictionary(uniqueKeysWithValues: [games, other, roblox, site, maps, scannedGames, scannedOther, scannedSite]
            .map { ($0.id, $0) })
    }

    var gamesID: UUID { Policy.categoryGroupID(kid: kid, category: "Games") }
    var otherID: UUID { Policy.categoryGroupID(kid: kid, category: "Other") }

    /// A policy with a limit on each of Apple's categories (as scanned items, which hold tokens), set up and with the
    /// website moved from Other to Games.
    func movedPolicy() -> Policy {
        let policy = Policy(kidID: kid, limits: [
            AppLimit(name: "Games", items: [scannedGames.id], minutes: 60),
            AppLimit(name: "Other", items: [scannedOther.id], minutes: 30),
        ])
        var moved = policy.withCustomCategories(items: items)
        moved.move(site.id, to: gamesID, items: items)
        return moved
    }

    @Test func settingUpMakesAGroupPerCategoryAndConvertsItsUses() {
        let policy = Policy(kidID: kid, alwaysAllowed: [scannedOther.id, roblox.id], uncounted: [scannedOther.id],
                            limits: [AppLimit(name: "Games", items: [scannedGames.id, roblox.id], minutes: 60)],
                            groups: [ItemGroup(name: "Fun", items: [scannedGames.id])])
        let set = policy.withCustomCategories(items: items)
        let categories = set.groups.filter(\.isCategory)
        #expect(categories.map(\.name) == ["Games", "Other"])
        #expect(categories.first { $0.id == gamesID }?.items == [games.id, scannedGames.id])
        #expect(set.limits[0].items == [gamesID, roblox.id])
        #expect(set.alwaysAllowed == [otherID, roblox.id])
        #expect(set.uncounted == [otherID])
        // The parents' own groups keep Apple's categories: groups don't nest.
        #expect(set.groups.first { $0.name == "Fun" }?.items == [scannedGames.id])
        // Twice changes nothing, and another phone gets the same ids.
        #expect(set.withCustomCategories(items: items) == set)
        #expect(PolicyEdit.between(policy, set).contains(.categoriesAdded(["Games", "Other"])))
    }

    @Test func movingAndMovingBack() {
        var policy = movedPolicy()
        #expect(policy.groups.first { $0.id == gamesID }?.moved == [site.id])
        let custom = CustomCategories(policy: policy, items: items)
        // The scanned website follows its match.
        #expect(custom.moved[scannedSite.id]?.id == gamesID)
        #expect(custom.categoryName(of: site) == "Games")
        #expect(custom.group(of: maps)?.id == otherID)
        #expect(custom.movedOut(of: ["Other"], items: items) == [site.id, scannedSite.id])
        #expect(custom.movedOut(of: ["Games"], items: items).isEmpty)

        // Moving it to Other, Apple's own category for it, is moving it back.
        policy.move(site.id, to: otherID, items: items)
        #expect(policy.groups.allSatisfy { $0.moved.isEmpty })
    }

    @Test func aMoveIsInTheChangeHistory() {
        let before = Policy(kidID: kid).withCustomCategories(items: items)
        var after = before
        after.move(site.id, to: gamesID, items: items)
        let edits = PolicyEdit.between(before, after)
        #expect(edits == [.categoryMove(item: site.id, from: nil, to: gamesID)])
        let names = [site.id: "realenginesimulator.com", gamesID: "Games"]
        let line = edits[0].describe { names[$0] ?? "?" }
        #expect(line.title == "Moved realenginesimulator.com to Games")
        #expect(line.details == ["From Apple's category"])
        #expect(PolicyEdit.between(after, before) == [.categoryMove(item: site.id, from: gamesID, to: nil)])
    }

    @Test func limitsCountAndShieldByCustomCategory() {
        let policy = movedPolicy()
        let usage = [site.id: 40 * 60.0, maps.id: 10 * 60.0, roblox.id: 30 * 60.0]
        let plan = EnforcementPlanner.plan(policy: policy, items: items, usage: usage,
                                           state: EnforcementDayState(day: testDay), now: at(12, 0), calendar: utc)
        let games = policy.limits[0], other = policy.limits[1]
        // The website counts toward Games, not Other.
        #expect(plan.used[games.id] == 70)
        #expect(plan.used[other.id] == 10)
        // Games is used up: its category and the website's token are shielded.
        #expect(plan.exhaustedLimits == [games.id])
        #expect(plan.limitedItems.isSuperset(of: [scannedGames.id, scannedSite.id]))
        // iOS's event for Other would count the website: Other gets none. Games' event names its token.
        let resolved = policy.resolved(items: items)
        #expect(EnforcementPlanner.eventMiscounts(resolved.limits[1], policy: resolved, items: items))
        #expect(!EnforcementPlanner.eventMiscounts(resolved.limits[0], policy: resolved, items: items))
        #expect(resolved.limits[0].items.contains(scannedSite.id))
    }

    @Test func appleCategoriesNamedElsewhereStandForTheCustomOnes() {
        var policy = movedPolicy()
        policy.blocked = [scannedGames.id]
        #expect(policy.resolved(items: items).blocked.isSuperset(of: [scannedGames.id, site.id, scannedSite.id]))
    }

    @Test func detailsGiveTheCustomCategory() {
        let policy = movedPolicy()
        let details = AppDetails(item: site, items: items, policy: policy)
        #expect(details.categoryName == "Games")
        #expect(details.limits.map(\.limit.name) == ["Games"])
    }

    /// A second kid's copy of `item`'s app or website.
    func sibling(_ item: TrackedItem, kid: UUID) -> TrackedItem {
        TrackedItem(kidID: kid, kind: item.kind, identifier: item.identifier, category: item.category, firstSeen: dayStart)
    }

    @Test func movesAreTheFamilys() {
        let twin = UUID()
        let siblingSite = sibling(site, kid: twin), siblingRoblox = sibling(roblox, kid: twin)
        let siblingItems = Dictionary(uniqueKeysWithValues: [siblingSite, siblingRoblox, sibling(other, kid: twin)]
            .map { ($0.id, $0) })
        let all = items.merging(siblingItems) { a, _ in a }
        let siblingPolicy = Policy(kidID: twin).withCustomCategories(items: siblingItems)

        // Moved for one kid, the same website moves for the other, into a Games category their phone hasn't seen yet.
        let moves = FamilyCategoryMoves(policies: [movedPolicy(), siblingPolicy], items: all)
        #expect(moves.category(of: siblingSite) == "Games")
        #expect(moves.category(of: siblingRoblox) == nil)
        let shared = siblingPolicy.withFamilyMoves(moves, items: siblingItems)
        let siblingGames = Policy.categoryGroupID(kid: twin, category: "Games")
        #expect(shared.groups.first { $0.id == siblingGames }?.moved == [siblingSite.id])
        #expect(CustomCategories(policy: shared, items: siblingItems).categoryName(of: siblingSite) == "Games")
        // Twice changes nothing; once their phone sees Games, set-up fills its items and keeps the move.
        #expect(shared.withFamilyMoves(moves, items: siblingItems) == shared)
        let siblingGamesItem = sibling(games, kid: twin)
        let seen = shared.withCustomCategories(items: siblingItems.merging([siblingGamesItem.id: siblingGamesItem]) { a, _ in a })
        #expect(seen.groups.first { $0.id == siblingGames }?.items == [siblingGamesItem.id])
        #expect(seen.groups.first { $0.id == siblingGames }?.moved == [siblingSite.id])

        // Moving it back, from either kid, moves it back for both.
        var back = moves
        back.move(siblingSite, to: "Other")
        #expect(back.category(of: siblingSite) == nil && back.category(of: site) == nil)
        #expect(shared.withFamilyMoves(back, items: siblingItems).groups.allSatisfy { $0.moved.isEmpty })
        #expect(movedPolicy().withFamilyMoves(back, items: items).groups.allSatisfy { $0.moved.isEmpty })
    }

    /// Apple can file one app differently on each kid's phone, or not at all: a move to one kid's Apple category still
    /// moves it for the kid whose phone has it elsewhere.
    @Test func aMoveToOneKidsAppleCategoryMovesTheOthers() throws {
        let twin = UUID()
        let unfiled = TrackedItem(kidID: twin, kind: .domain, identifier: site.identifier, firstSeen: dayStart)
        let all = items.merging([unfiled.id: unfiled]) { a, _ in a }
        var moves = FamilyCategoryMoves(policies: [], items: all)
        moves.move(site, to: "Other")
        #expect(moves.category(of: site) == nil)
        #expect(moves.category(of: unfiled) == "Other")
        let theirs = Policy(kidID: twin).withFamilyMoves(moves, items: all)
        #expect(CustomCategories(policy: theirs, items: all).categoryName(of: unfiled) == "Other")
        // The same through a plan.
        let plan = CategoryPlan(moves: [.init(kind: .domain, identifier: site.identifier, to: "Other")])
        let applied = try plan.applied(to: [Policy(kidID: kid), Policy(kidID: twin)], items: all)
        #expect(CustomCategories(policy: applied[1], items: all).categoryName(of: unfiled) == "Other")
        #expect(CustomCategories(policy: applied[0], items: all).categoryName(of: site) == "Other")
    }

    @Test func disagreeingMovesGoToTheNewestPolicy() {
        let twin = UUID()
        let siblingSite = sibling(site, kid: twin)
        let siblingItems = [siblingSite.id: siblingSite]
        var mine = movedPolicy()
        mine.updatedAt = dayStart
        var theirs = Policy(kidID: twin, updatedAt: dayStart.addingTimeInterval(60))
        theirs.groups = [ItemGroup(id: Policy.categoryGroupID(kid: twin, category: "Education"), name: "Education",
                               category: "Education", moved: [siblingSite.id])]
        let all = items.merging(siblingItems) { a, _ in a }
        #expect(FamilyCategoryMoves(policies: [mine, theirs], items: all).category(of: site) == "Education")
        mine.updatedAt = dayStart.addingTimeInterval(120)
        #expect(FamilyCategoryMoves(policies: [mine, theirs], items: all).category(of: site) == "Games")
        // Scanned items and categories never move between kids.
        #expect(FamilyCategoryMoves(policies: [mine], items: all).category(of: scannedSite) == nil)
    }

    // MARK: Names and the family's own categories

    @Test func anOwnCategoryCountsAndShieldsItsApps() {
        var policy = Policy(kidID: kid).withCustomCategories(items: items)
        let id = policy.addOwnCategory("  Web   toys ")!
        #expect(policy.groups.first { $0.id == id }.map { ($0.name, $0.category, $0.isOwn) }! == ("Web toys", "Web toys", true))
        #expect(policy.addOwnCategory("Web toys") == nil)
        policy.move(site.id, to: id, items: items)
        policy.limits = [AppLimit(name: "Toys", items: [id], minutes: 30)]
        policy.blocked = [id]
        let resolved = policy.resolved(items: items)
        // The website and the scanned item holding its token, though the category has no Apple item to go by.
        #expect(resolved.limits[0].items == [site.id, scannedSite.id])
        #expect(resolved.blocked == [site.id, scannedSite.id])
        let custom = CustomCategories(policy: policy, items: items)
        #expect(custom.categoryName(of: site) == "Web toys")
        #expect(custom.movedOut(of: ["Other"], items: items) == [site.id, scannedSite.id])

        // Removing it takes its uses with it, and the website goes back to Other.
        var removed = policy
        removed.removeOwnCategory("Web toys")
        #expect(!removed.groups.contains { $0.id == id })
        #expect(removed.limits[0].items.isEmpty && removed.blocked.isEmpty)
        #expect(CustomCategories(policy: removed, items: items).categoryName(of: site) == "Other")
        #expect(PolicyEdit.between(policy, removed).contains(.categoriesRemoved(["Web toys"])))
    }

    @Test func renamingKeepsTheKeyAndIsInTheHistory() {
        let before = movedPolicy()
        var after = before
        after.renameCategory("Games", to: "Video games")
        let custom = CustomCategories(policy: after, items: items)
        #expect(custom.name(of: "Games") == "Video games")
        #expect(custom.name(of: "Social") == "Social")
        // Moves and counting still go by the key.
        #expect(custom.categoryName(of: site) == "Games")
        #expect(PolicyEdit.between(before, after) == [.categoryRenamed(from: "Games", to: "Video games")])
        #expect(PolicyEdit.categoryRenamed(from: "Games", to: "Video games").describe { _ in "" }.title
                == "Renamed category \u{201C}Games\u{201D} to \u{201C}Video games\u{201D}")
        // An empty name is the key again.
        after.renameCategory("Games", to: " ")
        #expect(after.groups.first { $0.id == gamesID }?.name == "Games")
    }

    @Test func namesAndOwnCategoriesAreTheFamilys() {
        let twin = UUID()
        var mine = movedPolicy()
        mine.renameCategory("Games", to: "Video games")
        mine.addOwnCategory("Music")
        mine.updatedAt = dayStart.addingTimeInterval(60)
        let theirs = Policy(kidID: twin, updatedAt: dayStart)
        let family = FamilyCategories(policies: [theirs, mine])
        #expect(family.names == ["Games": "Video games"])
        #expect(family.own == ["Music", CustomCategories.hiddenKey])
        #expect(family.isTaken("video GAMES") && family.isTaken("Games") && family.isTaken("music"))
        #expect(family.isTaken("Social"))
        #expect(!family.isTaken("Video games", except: "Games"))
        #expect(!family.isTaken("Weather"))
        #expect(family.isTaken("  "))

        let shared = theirs.withFamilyCategories(family)
        let music = shared.groups.first { $0.category == "Music" }
        #expect(music?.isOwn == true && music?.id == Policy.categoryGroupID(kid: twin, category: "Music"))
        #expect(shared.withFamilyCategories(family) == shared)
        // Their Games category, once their phone sees it, takes the family's name.
        let siblingGames = sibling(games, kid: twin)
        let seen = shared.withCustomCategories(items: [siblingGames.id: siblingGames]).withFamilyCategories(family)
        #expect(seen.groups.first { $0.category == "Games" }?.name == "Video games")
    }

    /// A move that adds a category to a kid's policy must add it with the family's name: that kid's policy is then the
    /// newest, and `FamilyCategories` goes by the newest.
    @Test func aMoveKeepsTheFamilysName() throws {
        let twin = UUID()
        let siblingSite = sibling(site, kid: twin)
        let siblingItems = [siblingSite.id: siblingSite]
        let all = items.merging(siblingItems) { a, _ in a }
        var mine = movedPolicy()
        mine.renameCategory("Games", to: "Video games")
        mine.addOwnCategory("Music")
        mine.updatedAt = dayStart
        // Their phone hasn't seen Games: the rename left their policy as it was.
        let theirs = Policy(kidID: twin, updatedAt: dayStart.addingTimeInterval(60))
        let family = FamilyCategories(policies: [mine, theirs])
        let moves = FamilyCategoryMoves(policies: [mine, theirs], items: all)

        // Without the family's names, the Games the move adds is "Games", and the rename is gone for everyone.
        var lost = theirs.withFamilyMoves(moves, items: siblingItems)
        lost.updatedAt = dayStart.addingTimeInterval(120)
        #expect(FamilyCategories(policies: [mine, lost]).name(of: "Games") == "Games")

        var saved = theirs.withFamilyMoves(moves, items: siblingItems).withFamilyCategories(family)
        saved.updatedAt = dayStart.addingTimeInterval(120)
        #expect(saved.groups.first { $0.category == "Games" }?.name == "Video games")
        #expect(FamilyCategories(policies: [mine, saved]).name(of: "Games") == "Video games")

        // Removing a category: set-up doesn't add it back.
        var removing = family
        removing.remove("Music")
        #expect(!theirs.withFamilyCategories(removing).groups.contains { $0.category == "Music" })

        // A plan that doesn't repeat the rename keeps it too.
        let plan = CategoryPlan(moves: [.init(kind: .domain, identifier: site.identifier, to: "Games")])
        let applied = try plan.applied(to: [mine, theirs], items: all)
        #expect(applied.allSatisfy { $0.groups.first { $0.category == "Games" }?.name == "Video games" })
    }

    /// A rule on an own category shields its apps by their tokens, Downtime included; Apple's category the app came
    /// from lets it through (its moved-out apps are its exceptions).
    @Test func ownCategoryRulesShieldByToken() {
        var policy = Policy(kidID: kid).withCustomCategories(items: items)
        let toys = policy.addOwnCategory("Web toys")!
        policy.move(site.id, to: toys, items: items)
        policy.blocked = [toys]
        policy.limits = [AppLimit(name: "Toys", items: [toys], minutes: 30)]
        let ownWindow = DowntimeWindow(name: "Toys", startMinute: 11 * 60, endMinute: 13 * 60, items: [toys])
        let otherWindow = DowntimeWindow(name: "Other", startMinute: 11 * 60, endMinute: 13 * 60, items: [otherID])
        policy.downtime = [ownWindow, otherWindow]
        let plan = EnforcementPlanner.plan(policy: policy, items: items, usage: [site.id: 40 * 60.0],
                                           state: EnforcementDayState(day: testDay), now: at(12, 0), calendar: utc)
        #expect(plan.blockedItems.contains(scannedSite.id))
        #expect(plan.exhaustedLimits == [policy.limits[0].id] && plan.limitedItems.contains(scannedSite.id))
        let own = plan.scopedDowntime.first(where: { $0.windowID == ownWindow.id })?.items ?? []
        #expect(own.contains(scannedSite.id))
        // Other's window shields Apple's Other category; the website left it, so it's that shield's exception.
        let other = plan.scopedDowntime.first(where: { $0.windowID == otherWindow.id })?.items ?? []
        #expect(other.contains(scannedOther.id) && !other.contains(scannedSite.id))
        let custom = CustomCategories(policy: policy, items: items)
        let movedOut = custom.movedOut(of: EnforcementPlanner.categoryNames(other, items: items), items: items)
        #expect(movedOut.contains(scannedSite.id))
    }

    @Test func applesCategoriesAreNeverOwn() {
        var policy = movedPolicy()
        policy.limits[0].items = [gamesID]
        // Marked own by mistake: still not removable, and not the family's own.
        if let index = policy.groups.firstIndex(where: { $0.id == gamesID }) { policy.groups[index].isOwn = true }
        var removed = policy
        removed.removeOwnCategory("Games")
        #expect(removed == policy)
        #expect(FamilyCategories(policies: [policy]).own == [CustomCategories.hiddenKey])
    }

    @Test func renamingDoesntChangeWhereAnAppCounts() {
        var policy = movedPolicy()
        // The website in two categories' moved, as only a merge could leave it: the first by key wins, whatever
        // their names.
        let toys = policy.addOwnCategory("Toys")!
        if let index = policy.groups.firstIndex(where: { $0.id == toys }) { policy.groups[index].moved.insert(site.id) }
        #expect(CustomCategories(policy: policy, items: items).categoryName(of: site) == "Games")
        policy.renameCategory("Games", to: "Zzz")
        policy.renameCategory("Toys", to: "Aaa")
        #expect(CustomCategories(policy: policy, items: items).categoryName(of: site) == "Games")
    }

    /// Two parents saving at once (`Policy.merging`): one's rename and own category survive the other's save.
    @Test func renamesAndOwnCategoriesSurviveAMerge() {
        let base = movedPolicy()
        var ours = base
        ours.renameCategory("Games", to: "Video games")
        ours.addOwnCategory("Music")
        var theirs = base
        theirs.limits[1].minutes = 45
        let merged = theirs.merging(ours, base: base)
        #expect(merged.groups.first { $0.id == gamesID }?.name == "Video games")
        #expect(merged.groups.contains { $0.category == "Music" && $0.isOwn })
        #expect(merged.limits[1].minutes == 45)
        // A rule listed after another still finds its own category's apps (rules go by id, not place).
        var policy = Policy(kidID: kid).withCustomCategories(items: items)
        let toys = policy.addOwnCategory("Toys")!
        policy.move(site.id, to: toys, items: items)
        policy.limits = [AppLimit(name: "Games", items: [gamesID], minutes: 60), AppLimit(name: "Toys", items: [toys], minutes: 5)]
        #expect(policy.resolved(items: items).limits[1].items == [site.id, scannedSite.id])
    }

    var hiddenID: UUID { Policy.categoryGroupID(kid: kid, category: CustomCategories.hiddenKey) }

    /// Hidden is every family's own category, fixed: set-up adds it, and it can't be renamed, removed or named again.
    @Test func hiddenIsAFixedCategoryOfEveryFamily() {
        let family = FamilyCategories(policies: [])
        #expect(family.own == [CustomCategories.hiddenKey])
        #expect(family.isTaken("hidden"))
        var policy = Policy(kidID: kid).withCustomCategories(items: items).withFamilyCategories(family)
        let hidden = policy.groups.first { $0.id == hiddenID }
        #expect(hidden?.isOwn == true && hidden?.name == "Hidden" && hidden?.category == "Hidden")
        policy.renameCategory("Hidden", to: "Secret")
        policy.removeOwnCategory("Hidden")
        #expect(policy.groups.first { $0.id == hiddenID }?.name == "Hidden")
        var removed = family
        removed.remove("Hidden")
        #expect(removed.own.contains("Hidden"))
        // A policy that renamed it (an older build's) doesn't rename it for the family.
        var renamed = policy
        renamed.groups[renamed.groups.firstIndex { $0.id == hiddenID }!].name = "Secret"
        #expect(FamilyCategories(policies: [renamed]).name(of: "Hidden") == "Hidden")
    }

    /// Hiding is a move to Hidden, for every kid: lists leave the item out (a scanned one through its match), and moving
    /// it back to Apple's category shows it again.
    @Test func hidingIsAMoveToHidden() {
        var moves = FamilyCategoryMoves()
        moves.move(site, to: CustomCategories.hiddenKey)
        let policy = Policy(kidID: kid).withCustomCategories(items: items).withFamilyCategories(FamilyCategories(policies: []))
            .withFamilyMoves(moves, items: items)
        #expect(policy.groups.first { $0.id == hiddenID }?.moved == [site.id])
        let family = FamilyCategoryMoves(policies: [policy], items: items)
        #expect(family.hidden == [FamilyCategoryMoves.Key(site)])
        #expect(family.isHidden(site, in: items) && family.isHidden(scannedSite, in: items))
        #expect(family.listed([site, maps, roblox], in: items) == [maps, roblox])
        let custom = CustomCategories(policy: policy, items: items)
        #expect(custom.isHidden(site) && custom.isHidden(scannedSite) && !custom.isHidden(maps))
        // Like any move, it leaves its Apple category's shields.
        #expect(custom.movedOut(of: ["Other"], items: items) == [site.id, scannedSite.id])
        moves.move(site, to: nil)
        #expect(!FamilyCategoryMoves(policies: [policy.withFamilyMoves(moves, items: items)], items: items)
            .isHidden(site, in: items))
    }

    /// Records from before Hidden was a category keep their hidden apps, under `legacyHidden`, until a parent's phone
    /// moves them; old Edits entries for hiding still read.
    @Test func legacyHiddenAppsDecode() throws {
        let json = #"{"id":"\#(AppNames.fixedID)","names":{},"hidden":["domain:realenginesimulator.com","app:com.x"],"updatedAt":"2026-01-01T00:00:00Z"}"#
        let names = try JSONDecoder.thyme.decode(AppNames.self, from: Data(json.utf8))
        #expect(names.legacyHiddenKeys == [FamilyCategoryMoves.Key(kind: .app, identifier: "com.x"),
                                           FamilyCategoryMoves.Key(kind: .domain, identifier: "realenginesimulator.com")])
        #expect(try JSONDecoder.thyme.decode(AppNames.self, from: JSONEncoder.thyme.encode(names)) == names)
        let cleared = names.withoutLegacyHidden(at: dayStart)
        #expect(cleared.legacyHidden.isEmpty && cleared.updatedAt == dayStart)
        // A record saved before hiding existed.
        let old = #"{"id":"\#(AppNames.fixedID)","names":{},"updatedAt":"2026-01-01T00:00:00Z"}"#
        #expect(try JSONDecoder.thyme.decode(AppNames.self, from: Data(old.utf8)).legacyHidden.isEmpty)
        let change = AppLookChange(at: dayStart, by: "Parent", kind: .domain, identifier: site.identifier,
                                   appleName: site.identifier, what: .hidden(true, name: nil))
        #expect(change.describe().title == "Hid realenginesimulator.com from lists")
        #expect(change.describe().details.isEmpty)
    }

    @Test func aPlanSortsTheWholeFamily() throws {
        let twin = UUID()
        let siblingSite = sibling(site, kid: twin), siblingRoblox = sibling(roblox, kid: twin)
        let all = items.merging([siblingSite.id: siblingSite, siblingRoblox.id: siblingRoblox]) { a, _ in a }
        let policies = [Policy(kidID: kid), Policy(kidID: twin)]
        let json = """
        {"renamed": {"Games": "Video games"}, "custom": ["Web toys"],
         "moves": [{"kind": "domain", "identifier": "realenginesimulator.com", "to": "Web toys"},
                   {"kind": "app", "identifier": "com.roblox.robloxmobile", "to": "Other"},
                   {"kind": "app", "identifier": "com.example.notseen", "to": "Video games"}],
         "hidden": [{"kind": "domain", "identifier": "maps.example.com"}]}
        """
        let plan = try JSONDecoder().decode(CategoryPlan.self, from: Data(json.utf8))
        let updated = try plan.applied(to: policies, items: all)
        let moves = FamilyCategoryMoves(policies: updated, items: all)
        #expect(moves.category(of: site) == "Web toys" && moves.category(of: siblingSite) == "Web toys")
        #expect(moves.category(of: roblox) == "Other" && moves.category(of: siblingRoblox) == "Other")
        for policy in updated {
            #expect(policy.groups.contains { $0.category == "Web toys" && $0.isOwn })
            #expect(policy.groups.first { $0.category == "Games" }.map(\.name) ?? "Video games" == "Video games")
        }
        #expect(updated[0].groups.first { $0.id == gamesID }?.name == "Video games")
        #expect(moves.category(of: maps) == CustomCategories.hiddenKey)
        #expect(updated.allSatisfy { $0.groups.contains { $0.category == CustomCategories.hiddenKey && $0.isOwn } })
        // Again changes nothing.
        #expect(try plan.applied(to: updated, items: all) == updated)

        // Mistakes are refused before anything changes.
        #expect(throws: CategoryPlan.Problem.unknownCategory("Nope")) {
            try CategoryPlan(moves: [.init(kind: .app, identifier: "x", to: "Nope")]).applied(to: policies, items: all)
        }
        #expect(throws: CategoryPlan.Problem.nameTaken("Social")) {
            try CategoryPlan(custom: ["Social"]).applied(to: policies, items: all)
        }
        #expect(throws: CategoryPlan.Problem.notAppleCategory("Fun")) {
            try CategoryPlan(renamed: ["Fun": "More fun"]).applied(to: policies, items: all)
        }
    }

    /// A Screen Time draft saved after the family's categories changed keeps those changes and its own edits; with no
    /// edits of its own it's the saved policy as it is now.
    @Test func aDraftKeepsTheCategoriesSavedSince() {
        let fun = ItemGroup(name: "Fun", items: [roblox.id])
        var start = Policy(kidID: kid, groups: [fun]).withCustomCategories(items: items)
        start.addOwnCategory("Homework")
        let homeworkID = Policy.categoryGroupID(kid: kid, category: "Homework")
        start.limits = [AppLimit(name: "Homework", items: [homeworkID], minutes: 30)]
        // Settings › Categories, while the draft is open: a move, a rename and the family's own category removed.
        var current = start
        current.move(site.id, to: gamesID, items: items)
        current.renameCategory("Games", to: "Gaming")
        current.removeOwnCategory("Homework")
        // The draft's own edits: a new group and a limit.
        var draft = start
        draft.groups.append(ItemGroup(name: "School", items: [maps.id]))
        draft.limits.append(AppLimit(name: "Fun", items: [fun.id], minutes: 60))

        let saved = draft.keepingCategories(of: current)

        #expect(saved.groups.filter(\.isCategory) == current.groups.filter(\.isCategory))
        #expect(saved.groups.first { $0.id == gamesID }?.moved == [site.id])
        #expect(saved.groups.map(\.name).contains("School"))
        #expect(saved.groups.contains { $0.id == fun.id })
        #expect(!saved.groups.contains { $0.id == homeworkID })
        #expect(saved.limits.map(\.items) == [[], [fun.id]])
        #expect(start.keepingCategories(of: current) == current)
    }
}
