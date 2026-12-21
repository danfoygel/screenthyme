import Foundation
import Testing
@testable import ThymeCore

struct CategoryExamplesTests {
    let first = UUID()
    let second = UUID()
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    func item(_ kid: UUID, _ kind: ItemKind, _ identifier: String, category: String?) -> TrackedItem {
        TrackedItem(kidID: kid, kind: kind, identifier: identifier, category: category, firstSeen: start)
    }

    func use(_ pairs: [(TrackedItem, Double)], mirrored: Set<UUID> = []) -> CategoryExamples.KidUse {
        CategoryExamples.KidUse(seconds: Dictionary(uniqueKeysWithValues: pairs.map { ($0.0.id, $0.1) }),
                                items: Dictionary(uniqueKeysWithValues: pairs.map { ($0.0.id, $0.0) }),
                                mirrored: mirrored)
    }

    /// The same app on two kids' phones is one example with both kids' time, shown with the item of the kid who used it
    /// most; each category keeps its three most used, most first.
    @Test func addsUpAcrossKidsAndKeepsTheTopThree() {
        let robloxA = item(first, .app, "com.roblox.robloxmobile", category: "Games")
        let robloxB = item(second, .app, "com.roblox.robloxmobile", category: "Games")
        let chess = item(first, .app, "com.chess.iphone", category: "Games")
        let minecraft = item(second, .app, "com.mojang.minecraftpe", category: "Games")
        let solitaire = item(second, .app, "com.example.solitaire", category: "Games")
        let site = item(first, .domain, "www.example.com", category: "Entertainment")
        let kids = [
            use([(robloxA, 600), (chess, 1500), (site, 300)]),
            use([(robloxB, 1200), (minecraft, 900), (solitaire, 120)]),
        ]

        let examples = CategoryExamples.build(kids)

        #expect(examples["Games"]?.map(\.item.identifier) == ["com.roblox.robloxmobile", "com.chess.iphone",
                                                             "com.mojang.minecraftpe"])
        #expect(examples["Games"]?.first?.seconds == 1800)
        #expect(examples["Games"]?.first?.item.id == robloxB.id)
        #expect(examples["Entertainment"]?.map(\.item.id) == [site.id])
        #expect(examples.keys.sorted() == ["Entertainment", "Games"])
    }

    /// Under a minute in all isn't an example, though two kids' short use together can make one.
    @Test func leavesOutLittleUse() {
        let notesA = item(first, .app, "com.apple.mobilenotes", category: "Productivity & Finance")
        let notesB = item(second, .app, "com.apple.mobilenotes", category: "Productivity & Finance")
        let books = item(first, .app, "com.apple.iBooks", category: "Information & Reading")

        let examples = CategoryExamples.build([use([(notesA, 40), (books, 59)]), use([(notesB, 30)])])

        #expect(examples["Productivity & Finance"]?.map(\.seconds) == [70])
        #expect(examples["Information & Reading"] == nil)
    }

    /// Hidden apps, iOS's sheets over apps, apps that were Safari's on their website, scanned items and apps with no
    /// category aren't examples.
    @Test func leavesOutWhatListsLeaveOut() {
        let hiddenApp = item(first, .app, "com.example.hidden", category: "Games")
        let overlay = item(first, .app, "com.apple.ScreenshotServicesService",
                           category: "Utilities")
        let mirroredApp = item(first, .app, "com.example.mirrored", category: "Entertainment")
        let scanned = item(first, .app, TrackedItem.scannedPrefix + "abc", category: "Games")
        let uncategorized = item(first, .app, "com.example.new", category: nil)
        let kept = item(first, .app, "com.example.kept", category: "Games")
        let hidden = AppNames(hidden: [AppNames.key(kind: .app, identifier: "com.example.hidden")])

        let examples = CategoryExamples.build([use([(hiddenApp, 3600), (overlay, 3600), (mirroredApp, 3600),
                                                    (scanned, 3600), (uncategorized, 3600), (kept, 600)],
                                                   mirrored: [mirroredApp.id])], hidden: hidden)

        #expect(examples == ["Games": [CategoryExamples.Example(item: kept, seconds: 600)]])
    }

    /// A kid's item moved to another category (the family's moves) is an example of the category it was moved to.
    @Test func followsMoves() {
        let app = item(first, .app, "com.example.chat", category: "Social")
        let homework = Policy.categoryGroupID(kid: first, category: "Homework")
        var policy = Policy(kidID: first)
        policy.groups = [ItemGroup(id: homework, name: "Homework", category: "Homework", isOwn: true)]
        policy.move(app.id, to: homework, items: [app.id: app])
        let items = CustomCategories(policy: policy, items: [app.id: app]).categorizing([app.id: app])

        let examples = CategoryExamples.build([CategoryExamples.KidUse(seconds: [app.id: 300], items: items)])

        #expect(examples.keys.sorted() == ["Homework"])
    }

    /// A week of samples: the call screen counts as Phone and a browser's time on a website is the site's.
    @Test func weekSecondsAttributeLikeCategoryLists() {
        let phone = item(first, .app, BuiltInApps.phone, category: "Social")
        let call = item(first, .app, BuiltInApps.callScreen, category: "Social")
        let items = [phone.id: phone, call.id: call]
        func sample(_ item: TrackedItem, _ seconds: Double, day: Int) -> UsageSample {
            let from = start.addingTimeInterval(Double(day) * 86_400)
            return UsageSample(id: UUID(), kidID: first, itemID: item.id, day: DayKey(from), start: from,
                               end: from.addingTimeInterval(3600), seconds: seconds, reportedAt: from)
        }

        let seconds = CategoryUsage.seconds(days: [[sample(phone, 60, day: 0), sample(call, 120, day: 0)],
                                                   [sample(call, 30, day: 1)]], items: items)

        #expect(seconds == [phone.id: 210])
    }

    /// A category with fewer than three recent examples is filled from the longer window, without repeating an app;
    /// one with three keeps them, and one used only in the longer window shows it.
    @Test func fillsFromTheLongerWindow() {
        let a = item(first, .app, "com.a", category: "Games")
        let b = item(first, .app, "com.b", category: "Games")
        let c = item(first, .app, "com.c", category: "Games")
        let d = item(first, .app, "com.d", category: "Games")
        let e = item(first, .app, "com.e", category: "Social")
        let f = item(first, .app, "com.f", category: "Music")
        let recent = CategoryExamples.build([use([(a, 300), (f, 100), (item(first, .app, "com.g", category: "Music"), 90),
                                                  (item(first, .app, "com.h", category: "Music"), 80)])])
        let older = CategoryExamples.build([use([(a, 900), (b, 800), (c, 700), (d, 600), (e, 500), (f, 400)])])

        let filled = CategoryExamples.filling(recent, from: older)

        #expect(filled["Games"]?.map(\.item.identifier) == ["com.a", "com.b", "com.c"])
        #expect(filled["Games"]?.first?.seconds == 300)
        #expect(filled["Music"]?.map(\.item.identifier) == ["com.f", "com.g", "com.h"])
        #expect(filled["Social"]?.map(\.item.identifier) == ["com.e"])
    }
}
