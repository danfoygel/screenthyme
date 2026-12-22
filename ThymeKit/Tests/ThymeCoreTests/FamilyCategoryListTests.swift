import Foundation
import Testing
@testable import ThymeCore

/// The family's Categories screen: every kid's categories and use, as one list.
struct FamilyCategoryListTests {
    let first = UUID()
    let second = UUID()
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    func item(_ kid: UUID, _ kind: ItemKind, _ identifier: String, category: String? = nil) -> TrackedItem {
        TrackedItem(kidID: kid, kind: kind, identifier: identifier, category: category, firstSeen: start)
    }

    func items(_ list: [TrackedItem]) -> [UUID: TrackedItem] {
        Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) })
    }

    /// A kid with categories set up from the category items among `list`, and `seconds` of use.
    func kid(_ id: UUID, _ list: [TrackedItem], seconds: [(TrackedItem, Double)] = [],
             edit: (inout Policy, [UUID: TrackedItem]) -> Void = { _, _ in }) -> FamilyCategoryList.KidUse {
        let items = items(list)
        var policy = Policy(kidID: id).withCustomCategories(items: items)
        edit(&policy, items)
        return FamilyCategoryList.KidUse(policy: policy, items: items,
                                         seconds: Dictionary(uniqueKeysWithValues: seconds.map { ($0.0.id, $0.1) }))
    }

    /// The same app on two kids' phones is one row with both kids' time, shown with the item of the kid who used it
    /// most; categories either kid has set up are listed with the family's names, most used first; a little-used app
    /// isn't listed but counts; apps with no category get a row of their own.
    @Test func addsUpEveryKidsCategoriesAndUse() {
        let robloxA = item(first, .app, "com.roblox.robloxmobile", category: "Games")
        let chess = item(first, .app, "com.chess.iphone", category: "Games")
        let site = item(first, .domain, "www.example.com", category: "Other")
        let loose = item(first, .app, "com.example.loose")
        let robloxB = item(second, .app, "com.roblox.robloxmobile", category: "Games")
        let minecraft = item(second, .app, "com.mojang.minecraftpe", category: "Games")
        let kids = [
            kid(first, [item(first, .category, "Games"), robloxA, chess, site, loose],
                seconds: [(robloxA, 600), (chess, 30), (site, 300), (loose, 120)]),
            kid(second, [item(second, .category, "Games"), item(second, .category, "Other"), robloxB, minecraft],
                seconds: [(robloxB, 1200), (minecraft, 900)]) { policy, _ in policy.renameCategory("Games", to: "Gaming") },
        ]
        let family = FamilyCategories(policies: kids.map(\.policy))

        let rows = FamilyCategoryList.build(kids, family: family)

        #expect(rows.map(\.key) == ["Games", "Other", nil])
        #expect(rows.map(\.name) == ["Gaming", "Other", nil])
        #expect(rows.map(\.isSetUp) == [true, true, false])
        #expect(rows[0].seconds == 2730)
        #expect(rows[0].members.map(\.item.identifier) == ["com.roblox.robloxmobile", "com.mojang.minecraftpe"])
        #expect(rows[0].members[0].seconds == 1800)
        #expect(rows[0].members[0].item.id == robloxB.id)
        // The first kid has no Other category of its own: its website counts in the family's.
        #expect(rows[1].members.map(\.item.id) == [site.id])
        #expect(rows[2].members.map(\.item.id) == [loose.id])
    }

    /// A moved app or website shows in the category it was moved to, marked, even unused; its use counts there.
    @Test func listsMovedOnesWhereTheyWentEvenUnused() {
        let site = item(first, .domain, "www.example.com", category: "Other")
        let roblox = item(second, .app, "com.roblox.robloxmobile", category: "Games")
        let kids = [
            kid(first, [item(first, .category, "Games"), item(first, .category, "Other"), site]) { policy, items in
                policy.move(site.id, to: Policy.categoryGroupID(kid: first, category: "Games"), items: items)
            },
            kid(second, [item(second, .category, "Games"), item(second, .category, "Other"), roblox],
                seconds: [(roblox, 600)]) { policy, items in
                policy.move(roblox.id, to: Policy.categoryGroupID(kid: second, category: "Other"), items: items)
            },
        ]

        let rows = FamilyCategoryList.build(kids, family: FamilyCategories(policies: kids.map(\.policy)))

        let games = rows.first { $0.key == "Games" }
        let other = rows.first { $0.key == "Other" }
        #expect(games?.members.map(\.item.id) == [site.id])
        #expect(games?.members.first?.isMoved == true)
        #expect(games?.members.first?.seconds == 0)
        #expect(games?.members.first?.appleCategory == "Other")
        #expect(other?.seconds == 600)
        #expect(other?.members.map(\.item.id) == [roblox.id])
        #expect(other?.members.first?.isMoved == true)
        #expect(rows.map(\.key) == ["Other", "Games"])
    }

    /// Hides `item` in `policy` (a move to Hidden, as `setHidden` makes for every kid).
    func hide(_ item: TrackedItem, in policy: inout Policy, items: [UUID: TrackedItem]) {
        policy = policy.withFamilyCategories(FamilyCategories(policies: [policy]))
        policy.move(item.id, to: Policy.categoryGroupID(kid: policy.kidID, category: CustomCategories.hiddenKey), items: items)
    }

    /// Hidden apps count nowhere and aren't members of their Apple category. Hidden is listed like any other category,
    /// with no time and one member for each app across the kids, moved there. The family's own categories are marked,
    /// and set-up ones nobody used are still listed.
    @Test func hiddenAppsCountNowhereAndAreListedUnderHidden() {
        let robloxA = item(first, .app, "com.roblox.robloxmobile", category: "Games")
        let robloxB = item(second, .app, "com.roblox.robloxmobile", category: "Games")
        let chess = item(second, .app, "com.chess.iphone", category: "Games")
        let kids = [
            kid(first, [item(first, .category, "Games"), robloxA], seconds: [(robloxA, 300)]) { policy, items in
                policy.addOwnCategory("Homework")
                hide(robloxA, in: &policy, items: items)
            },
            kid(second, [item(second, .category, "Games"), robloxB, chess], seconds: [(robloxB, 300), (chess, 120)]) {
                policy, items in hide(robloxB, in: &policy, items: items)
            },
        ]

        let rows = FamilyCategoryList.build(kids, family: FamilyCategories(policies: kids.map(\.policy)))

        #expect(rows.map(\.key) == ["Games", "Hidden", "Homework"])
        #expect(rows[0].seconds == 120)
        #expect(rows[0].members.map(\.item.id) == [chess.id])
        #expect(rows[1].isHidden && rows[1].isOwn && rows[1].isSetUp && rows[1].seconds == 0)
        #expect(rows[1].members.map(\.item.identifier) == ["com.roblox.robloxmobile"])
        #expect(rows[1].members.allSatisfy { $0.isMoved && $0.seconds == 0 })
        #expect(!rows[2].isHidden && rows[2].isOwn && rows[2].isSetUp && rows[2].members.isEmpty)
    }

    /// A set-up category whose use is all under the minimum lists those apps, so its time isn't shown with no apps.
    @Test func setUpCategoryWithOnlySmallUseListsThoseApps() {
        let small = item(first, .app, "com.example.small", category: "Other")
        let tiny = item(first, .app, "com.example.tiny", category: "Other")
        let kids = [kid(first, [item(first, .category, "Other"), small, tiny], seconds: [(small, 40), (tiny, 20)])]

        let rows = FamilyCategoryList.build(kids, family: FamilyCategories(policies: kids.map(\.policy)))

        #expect(rows.count == 1)
        #expect(rows[0].seconds == 60)
        #expect(rows[0].members.map(\.item.id) == [small.id, tiny.id])
    }

    /// Use only in hidden apps leaves the category with no time and no members; Hidden lists them, with no time.
    @Test func setUpCategoryWithOnlyHiddenUseHasNoTime() {
        let secret = item(first, .app, "com.example.secret", category: "Other")
        let kids = [kid(first, [item(first, .category, "Other"), secret], seconds: [(secret, 30)]) { policy, items in
            hide(secret, in: &policy, items: items)
        }]

        let rows = FamilyCategoryList.build(kids, family: FamilyCategories(policies: kids.map(\.policy)))

        #expect(rows.map(\.key) == ["Hidden", "Other"])
        #expect(rows.allSatisfy { $0.seconds == 0 })
        #expect(rows[0].members.map(\.item.id) == [secret.id])
        #expect(rows[1].members.isEmpty)
    }

    /// A moved, unused app doesn't stop the little-used ones listing when none reaches the minimum.
    @Test func movedUnusedAppDoesNotHideSmallUse() {
        let small = item(first, .app, "com.example.small", category: "Other")
        let moved = item(first, .app, "com.example.moved", category: "Games")
        let kids = [kid(first, [item(first, .category, "Other"), item(first, .category, "Games"), small, moved],
                        seconds: [(small, 40)]) { policy, items in
            policy.move(moved.id, to: Policy.categoryGroupID(kid: first, category: "Other"), items: items)
        }]
        let rows = FamilyCategoryList.build(kids, family: FamilyCategories(policies: kids.map(\.policy)))
        let other = rows.first { $0.key == "Other" }
        #expect(other?.members.contains { $0.item.id == small.id } == true)
    }

    /// An app's "Move to" menu: every kid's set-up categories but the one it's in, by the family's names, with Apple's
    /// own category for it marked.
    @Test func moveChoicesListOtherCategoriesByName() {
        let site = item(first, .domain, "www.example.com", category: "Other")
        let kids = [
            kid(first, [item(first, .category, "Other"), item(first, .category, "Games"), site]) { policy, items in
                _ = policy.addOwnCategory("Homework")
                policy.move(site.id, to: Policy.categoryGroupID(kid: first, category: "Games"), items: items)
            },
            kid(second, [item(second, .category, "Education")]) { policy, _ in policy.renameCategory("Education", to: "School") },
        ]
        let family = FamilyCategories(policies: kids.map(\.policy))

        let choices = FamilyCategoryList.moveChoices(policies: kids.map(\.policy), family: family, current: "Games",
                                                     apple: site.category)

        #expect(choices.map(\.key) == ["Homework", "Other", "Education"])
        #expect(choices.map(\.title) == ["Homework", "Other (Apple's)", "School"])
    }

    /// One with no category can go to any of them; none is marked Apple's.
    @Test func moveChoicesForNoCategoryListEveryCategory() {
        let kids = [kid(first, [item(first, .category, "Games"), item(first, .category, "Other")])]
        let choices = FamilyCategoryList.moveChoices(policies: kids.map(\.policy),
                                                     family: FamilyCategories(policies: kids.map(\.policy)),
                                                     current: nil, apple: nil)
        #expect(choices.map(\.title) == ["Games", "Other"])
    }
}
