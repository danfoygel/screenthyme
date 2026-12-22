import Foundation
import Testing
@testable import ThymeCore

struct AppNameListTests {
    let kid = UUID(), otherKid = UUID()
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    func item(_ identifier: String, _ name: String? = nil, kind: ItemKind = .app, kid: UUID? = nil) -> TrackedItem {
        TrackedItem(kidID: kid ?? self.kid, kind: kind, identifier: identifier, name: name, firstSeen: start)
    }

    func byID(_ items: TrackedItem...) -> [UUID: TrackedItem] {
        Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
    }

    /// Apple's name: the item's own, as `AppCatalog.appleName` gives with no App Store entry.
    func apple(_ item: TrackedItem) -> String {
        var item = item
        item.nickname = nil
        return item.displayName
    }

    @Test func oneRowForEachAppOrWebsiteAcrossKids() {
        let gmail = item("com.google.Gmail", "Gmail - Email by Google")
        let otherGmail = item("com.google.Gmail", "Gmail - Email by Google", kid: otherKid)
        let site = item("google.com", kind: .domain)
        let social = item("Social", kind: .category)
        var scanned = item(TrackedItem.scannedPrefix + "abc")
        scanned.match = gmail.id
        let rows = AppNameList.build([byID(gmail, site, social, scanned), byID(otherGmail)], names: AppNames(),
                                     appleName: apple)
        // Gmail once for both kids, the website apart from it; no category, and the scanned item goes by its match.
        #expect(rows.map(\.item.identifier) == ["com.google.Gmail", "google.com"])
        #expect(rows.first?.item.id == [gmail.id, otherGmail.id].min { $0.uuidString < $1.uuidString })
        #expect(rows.allSatisfy { !$0.isRenamed && !$0.isHidden })
    }

    @Test func parentsNamesShowAndSort() {
        let gmail = item("com.google.Gmail", "Gmail - Email by Google")
        let chess = item("com.chess.iphone", "Chess.com - Play and Learn")
        let ads = item("ads.example.com", kind: .domain)
        let names = AppNames().setting("Mail", for: gmail, in: [:])
        var moves = FamilyCategoryMoves()
        moves.move(ads, to: CustomCategories.hiddenKey)
        let items = names.applied(to: byID(gmail, chess, ads))
        let rows = AppNameList.build([items], names: names, moves: moves, appleName: apple)
        #expect(rows.map(\.shownName) == ["ads.example.com", "Chess.com - Play and Learn", "Mail"])
        let mail = rows.last
        #expect(mail?.name == "Mail")
        #expect(mail?.appleName == "Gmail - Email by Google")
        #expect(mail?.isRenamed == true)
        #expect(rows.first?.isHidden == true)
    }

    @Test func searchMatchesEitherNameOrIdentifier() {
        let gmail = item("com.google.Gmail", "Gmail - Email by Google")
        let chess = item("com.chess.iphone", "Échecs")
        let names = AppNames().setting("Mail", for: gmail, in: [:])
        let rows = AppNameList.build([byID(gmail, chess)], names: names, appleName: apple)
        #expect(AppNameList.matching(rows, query: "").count == 2)
        #expect(AppNameList.matching(rows, query: "  ").count == 2)
        #expect(AppNameList.matching(rows, query: "mail").map(\.item.identifier) == ["com.google.Gmail"])
        #expect(AppNameList.matching(rows, query: "email by").map(\.item.identifier) == ["com.google.Gmail"])
        #expect(AppNameList.matching(rows, query: "com.chess").map(\.item.identifier) == ["com.chess.iphone"])
        #expect(AppNameList.matching(rows, query: "echecs").map(\.item.identifier) == ["com.chess.iphone"])
        #expect(AppNameList.matching(rows, query: "instagram").isEmpty)
    }
}
