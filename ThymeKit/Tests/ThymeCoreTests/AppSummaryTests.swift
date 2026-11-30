import Foundation
import Testing
@testable import ThymeCore

struct AppSummaryTests {
    let kid = UUID(), otherKid = UUID()
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    func item(_ kind: ItemKind, _ identifier: String, kid: UUID? = nil, seen: TimeInterval = 0) -> TrackedItem {
        TrackedItem(kidID: kid ?? self.kid, kind: kind, identifier: identifier, firstSeen: start.addingTimeInterval(seen))
    }

    // MARK: - Records

    @Test func oneRecordPerAppOrWebsiteForEveryKid() {
        let id = AppSummary.id(kind: .app, identifier: "com.example.game")
        #expect(AppSummary(kind: .app, identifier: "com.example.game", text: "A game.", origin: .appStore).id == id)
        #expect(AppSummary(kind: .domain, identifier: "com.example.game", text: nil, origin: .website).id != id)
        #expect(AppSummary.id(for: item(.app, "com.example.game", kid: otherKid), items: [:]) == id)
        #expect(AppSummary.id(for: item(.category, "Games"), items: [:]) == nil)
        // A scanned app goes by its match.
        let game = item(.app, "com.example.game")
        var scanned = item(.app, TrackedItem.scannedPrefix + "abc")
        scanned.match = game.id
        #expect(AppSummary.id(for: scanned, items: [game.id: game]) == id)
        // A different id space from icons'.
        #expect(id != AppIcon.id(kind: .app, identifier: "com.example.game"))
    }

    @Test func recordRoundTrips() throws {
        let summary = AppSummary(kind: .domain, identifier: "example.com", text: "A site.", origin: .website, madeAt: start)
        let data = try JSONEncoder.thyme.encode(summary)
        #expect(try JSONDecoder.thyme.decode(AppSummary.self, from: data) == summary)
    }

    // MARK: - What needs one

    @Test func neededSkipsSummarizedScannedAndCategoriesNewestFirst() {
        let done = AppSummary.id(kind: .app, identifier: "com.example.done")
        var scanned = item(.app, TrackedItem.scannedPrefix + "abc", seen: 500)
        scanned.match = UUID()
        let items = [
            item(.app, "com.example.old", seen: 10),
            item(.domain, "example.com", seen: 300),
            item(.app, "com.example.old", kid: otherKid, seen: 400), // the same app, seen later by another kid
            item(.app, "com.example.done", seen: 600),
            item(.category, "Games", seen: 700),
            scanned,
        ]
        let needed = AppSummaries.needed(items, have: { $0 == done })
        #expect(needed == [AppSummaries.Target(kind: .app, identifier: "com.example.old"),
                           AppSummaries.Target(kind: .domain, identifier: "example.com")])
    }

    // MARK: - Who writes them

    @Test func oneWriterAmongParentPhonesThatCan() {
        let now = start.addingTimeInterval(100_000)
        let low = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let high = UUID(uuidString: "FFFFFFFF-0000-0000-0000-000000000001")!
        func phone(_ id: UUID, writes: Bool, ago: TimeInterval = 60) -> ParentPhone {
            ParentPhone(id: id, name: "", deviceModel: "", appVersion: "1", at: now.addingTimeInterval(-ago), writesSummaries: writes)
        }
        // Alone, or with phones that can't, it writes.
        #expect(AppSummaries.isWriter(thisPhone: high, phones: [], now: now))
        #expect(AppSummaries.isWriter(thisPhone: high, phones: [phone(low, writes: false)], now: now))
        // Two that can: the smaller id writes; its own record doesn't count against it.
        #expect(!AppSummaries.isWriter(thisPhone: high, phones: [phone(low, writes: true), phone(high, writes: true)], now: now))
        #expect(AppSummaries.isWriter(thisPhone: low, phones: [phone(low, writes: true), phone(high, writes: true)], now: now))
        // One not heard from in a day doesn't hold the job.
        #expect(AppSummaries.isWriter(thisPhone: high, phones: [phone(low, writes: true, ago: 2 * 24 * 3600)], now: now))
    }

    @Test func parentPhoneFromBeforeSummariesDecodes() throws {
        let json = #"{"id":"00000000-0000-0000-0000-000000000001","name":"","deviceModel":"","appVersion":"1","at":"2026-11-30T10:00:00Z","pendingSaves":0,"nearbyKids":[],"isTest":false}"#
        let phone = try JSONDecoder.thyme.decode(ParentPhone.self, from: Data(json.utf8))
        #expect(!phone.writesSummaries)
        var changed = phone
        changed.writesSummaries = true
        #expect(changed.needsSave(after: phone))
    }

    // MARK: - Sources

    @Test func appStoreListing() {
        let json = #"""
        {"resultCount":1,"results":[{"trackName":"Example Game","description":"Build worlds.\n\nPlay with   friends.",
        "primaryGenreName":"Games","sellerName":"Example Inc.","artistName":"Example"}]}
        """#
        let source = AppSummaries.appStore(lookup: Data(json.utf8))
        #expect(source == AppSummaries.Source(origin: .appStore, name: "Example Game",
                                              facts: ["App Store category: Games", "Developer: Example Inc."],
                                              text: "Build worlds. Play with friends."))
        #expect(AppSummaries.appStore(lookup: Data(#"{"resultCount":0,"results":[]}"#.utf8)) == nil)
        #expect(AppSummaries.appStore(lookup: Data("not json".utf8)) == nil)
    }

    @Test func homePageTitleDescriptionAndVisibleText() {
        let html = """
        <!DOCTYPE html><html><head><title>Example &amp; Co &#8211; Home</title>
        <meta charset="utf-8"><META NAME="Description" CONTENT="Free puzzles for everyone.">
        <meta property="og:site_name" content="Example">
        <style>body { color: red; }</style><script>var x = "<b>not text</b>";</script></head>
        <body><!-- a comment --><h1>Daily puzzles</h1><p>Solve one&nbsp;every day.</p>
        <svg><text>icon</text></svg><noscript>Turn on JavaScript</noscript><script src="a.js" /><p>Share it.</p></body></html>
        """
        let source = AppSummaries.website(html: html)
        #expect(source.name == "Example")
        #expect(source.facts == ["The site describes itself as: Free puzzles for everyone.",
                                 "Home page title: Example & Co – Home"])
        #expect(source.text == "Daily puzzles Solve one every day. Share it.")
    }

    @Test func homePageWithOnlyOpenGraphDescription() {
        let html = #"<head><meta property='og:description' content='Videos &quot;for&quot; all'><title></title></head><body>Watch</body>"#
        let source = AppSummaries.website(html: html)
        #expect(source.name == nil)
        #expect(source.facts == [#"The site describes itself as: Videos "for" all"#])
        #expect(source.text == "Watch")
    }

    @Test func botCheckPageIsEmpty() {
        let html = "<html><head><title>Just a moment...</title></head><body>Enable JavaScript and cookies to continue</body></html>"
        #expect(AppSummaries.website(html: html).isEmpty)
        #expect(AppSummaries.website(html: "").isEmpty)
    }

    @Test func longPageTextIsCut() {
        let html = "<body>" + String(repeating: "word ", count: 5_000) + "</body>"
        let text = AppSummaries.website(html: html).text
        #expect(text.count <= AppSummaries.Page.textLimit + 1)
        #expect(text.hasSuffix("…"))
    }

    // MARK: - Prompt and answer

    @Test func promptNamesTheTargetAndCutsItsText() {
        let source = AppSummaries.Source(origin: .website, name: "Example", facts: ["The site describes itself as: Puzzles."],
                                         text: String(repeating: "abc ", count: 2_000))
        let prompt = AppSummaries.prompt(for: .init(kind: .domain, identifier: "example.com"), source: source, limit: 100)
        let lines = prompt.split(separator: "\n")
        #expect(lines.first == "Website: example.com")
        #expect(lines.contains("Name: Example"))
        #expect(lines.contains("The site describes itself as: Puzzles."))
        #expect(lines.contains { $0.hasPrefix("Text on its home page: abc") && $0.count < 130 && $0.hasSuffix("…") })
        #expect(lines.last == "Write the summary.")
        let app = AppSummaries.prompt(for: .init(kind: .app, identifier: "com.example.game"),
                                      source: .init(origin: .appStore, name: nil, text: "Build."))
        #expect(app.hasPrefix("App (bundle ID com.example.game)\nApp Store description: Build."))
    }

    @Test func answersAreTidied() {
        #expect(AppSummaries.cleaned("  \"A puzzle game.\"\n") == "A puzzle game.")
        #expect(AppSummaries.cleaned("Summary: A video site\nfor everyone") == "A video site for everyone.")
        #expect(AppSummaries.cleaned("NONE") == nil)
        #expect(AppSummaries.cleaned("none.") == nil)
        #expect(AppSummaries.cleaned("   ") == nil)
        let long = String(repeating: "This is a sentence about the app. ", count: 20)
        let cut = AppSummaries.cleaned(long)!
        #expect(cut.count <= 400)
        #expect(cut.hasSuffix("app."))
    }
}
