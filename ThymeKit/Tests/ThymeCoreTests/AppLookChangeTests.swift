import Foundation
import Testing
@testable import ThymeCore

struct AppLookChangeTests {
    let at = Date(timeIntervalSince1970: 1_800_000_000)

    func rename(_ from: String?, _ to: String?) -> AppLookChange? {
        AppLookChange.rename(from: from, to: to, at: at, by: "Parent", kind: .app, identifier: "com.example.video",
                             appleName: "Video")
    }

    @Test func renameFromApplesName() throws {
        let change = try #require(rename(nil, "Calculator"))
        #expect(change.what == .name(from: nil, to: "Calculator"))
        #expect(change.describe().title == "Renamed Video: \u{201C}Calculator\u{201D}")
        #expect(change.describe().details == ["Was Apple's name"])
    }

    @Test func renameAgainAndBack() throws {
        let again = try #require(rename("Calculator", " Notes "))
        #expect(again.describe().title == "Renamed Video: \u{201C}Notes\u{201D}")
        #expect(again.describe().details == ["Was \u{201C}Calculator\u{201D}"])
        let back = try #require(rename("Notes", ""))
        #expect(back.what == .name(from: "Notes", to: nil))
        #expect(back.describe().title == "Renamed Video back to Apple's name")
        #expect(back.describe().details == ["Was \u{201C}Notes\u{201D}"])
    }

    @Test func noChangeIsNoEntry() {
        #expect(rename(nil, nil) == nil)
        #expect(rename(nil, "  ") == nil)
        #expect(rename(nil, "Video") == nil)
        #expect(rename("Notes", "Notes ") == nil)
    }

    @Test func iconChangeNamesBoth() {
        let chosen = AppLookChange(at: at, by: "Parent", kind: .app, identifier: "com.example.video", appleName: "Video",
                                   what: .icon(chosen: true, name: "Calculator"))
        #expect(chosen.describe().title == "Changed the icon of Calculator (Video)")
        let back = AppLookChange(at: at, by: "Parent", kind: .app, identifier: "com.example.video", appleName: "Video",
                                 what: .icon(chosen: false, name: nil))
        #expect(back.describe().title == "Put back Apple's icon for Video")
    }

    @Test func shownNameAddsApples() {
        #expect(AppNames.shown("Calculator", apple: "Video") == "Calculator (Video)")
        #expect(AppNames.shown(nil, apple: "Video") == "Video")
        #expect(AppNames.shown(" ", apple: "Video") == "Video")
        #expect(AppNames.shown("Video", apple: "Video") == "Video")
    }

    @Test func roundTrips() throws {
        let change = try #require(rename("Calculator", nil))
        let decoded = try JSONDecoder().decode(AppLookChange.self, from: JSONEncoder().encode(change))
        #expect(decoded == change)
    }
}
