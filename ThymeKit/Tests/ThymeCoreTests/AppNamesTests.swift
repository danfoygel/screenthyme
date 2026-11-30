import Foundation
import Testing
@testable import ThymeCore

struct AppNamesTests {
    let kid = UUID(), otherKid = UUID()
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    func app(_ identifier: String, kid: UUID? = nil) -> TrackedItem {
        TrackedItem(kidID: kid ?? self.kid, kind: .app, identifier: identifier, name: "Gmail - Email by Google", firstSeen: start)
    }

    @Test func lookUpByKindAndIdentifier() {
        let gmail = app("com.google.Gmail"), site = TrackedItem(kidID: kid, kind: .domain, identifier: "com.google.Gmail",
                                                                 firstSeen: start)
        let names = AppNames().setting("Gmail", for: gmail, in: [:])
        #expect(names.name(for: gmail, in: [:]) == "Gmail")
        // Every kid's item for the same app, and only for apps.
        #expect(names.name(for: app("com.google.Gmail", kid: otherKid), in: [:]) == "Gmail")
        #expect(names.name(for: site, in: [:]) == nil)
        #expect(names.name(for: app("com.burbn.instagram"), in: [:]) == nil)
    }

    @Test func scannedItemGoesByItsMatch() {
        let gmail = app("com.google.Gmail")
        var scanned = TrackedItem(kidID: kid, kind: .app, identifier: TrackedItem.scannedPrefix + "abc", firstSeen: start)
        scanned.match = gmail.id
        let items = [gmail.id: gmail, scanned.id: scanned]
        // Named from the scanned item's screen, it names the match.
        let names = AppNames().setting("Gmail", for: scanned, in: items)
        #expect(names.names == [AppNames.key(kind: .app, identifier: "com.google.Gmail"): "Gmail"])
        #expect(names.name(for: scanned, in: items) == "Gmail")
        let applied = names.applied(to: items)
        #expect(applied[gmail.id]?.displayName == "Gmail")
        #expect(applied[scanned.id]?.displayName == "Gmail")
        #expect(names.applied(to: [gmail, scanned]).map(\.displayName) == ["Gmail", "Gmail"])
    }

    @Test func blankNamesGoBackToApples() {
        let gmail = app("com.google.Gmail")
        let names = AppNames().setting("  Gmail \n", for: gmail, in: [:])
        #expect(names.name(for: gmail, in: [:]) == "Gmail")
        #expect(names.setting("   ", for: gmail, in: [:]).names.isEmpty)
        #expect(names.setting(nil, for: gmail, in: [:]).names.isEmpty)
        #expect(names.setting("", for: gmail, in: [:]).applied(to: [gmail.id: gmail])[gmail.id]?.displayName
            == "Gmail - Email by Google")
        // A blank name already stored is ignored too.
        #expect(AppNames(names: [AppNames.key(kind: .app, identifier: "com.google.Gmail"): " "]).name(for: gmail, in: [:]) == nil)
    }

    @Test func codableRoundTrip() throws {
        let names = AppNames(names: [AppNames.key(kind: .app, identifier: "com.google.Gmail"): "Gmail"], updatedAt: start)
        let decoded = try JSONDecoder.thyme.decode(AppNames.self, from: JSONEncoder.thyme.encode(names))
        #expect(decoded == names)
        #expect(decoded.id == AppNames.fixedID)
    }

    @Test func nameFieldStartsFromApplesName() {
        let apple = "Gmail - Email by Google"
        #expect(AppNames.fieldText(saved: nil, apple: apple) == apple)
        #expect(AppNames.fieldText(saved: "  ", apple: apple) == apple)
        #expect(AppNames.fieldText(saved: "Gmail", apple: apple) == "Gmail")
        // Apple's name, left as it was or cleared, saves as no name; anything else saves trimmed.
        #expect(AppNames.nameToSave(apple, apple: apple) == nil)
        #expect(AppNames.nameToSave(" \(apple) ", apple: apple) == nil)
        #expect(AppNames.nameToSave("", apple: apple) == nil)
        #expect(AppNames.nameToSave("   ", apple: apple) == nil)
        #expect(AppNames.nameToSave(" Gmail ", apple: apple) == "Gmail")
    }
}
