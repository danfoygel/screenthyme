import Foundation
import Testing
@testable import ThymeCore

struct AppStoreListingTests {
    private static func app(_ json: String) -> AppStoreLookup.App? {
        if case let .found(app) = AppStoreLookup.answer(Data(json.utf8), status: 200) { app } else { nil }
    }

    @Test func aLookupGivesTheNameIconAndListing() throws {
        let json = """
        {"resultCount": 1, "results": [{"trackName": "Example Puzzles", "bundleId": "com.example.puzzles",
          "artworkUrl60": "https://is1-ssl.mzstatic.com/image/thumb/a/60x60bb.jpg",
          "trackViewUrl": "https://apps.apple.com/us/app/example-puzzles/id123456789?uo=4",
          "contentAdvisoryRating": "9+", "formattedPrice": "$2.99", "price": 2.99, "artistName": "Example Games Inc.",
          "advisories": ["Infrequent/Mild Contests", "Infrequent/Mild Cartoon or Fantasy Violence"],
          "primaryGenreName": "Games"}]}
        """
        let app = try #require(Self.app(json))
        #expect(app.trackName == "Example Puzzles")
        #expect(app.icon?.absoluteString == "https://is1-ssl.mzstatic.com/image/thumb/a/60x60bb.jpg")
        #expect(app.listing == AppStoreListing(url: URL(string: "https://apps.apple.com/us/app/example-puzzles/id123456789"),
                                               ageRating: "9+",
                                               advisories: ["Infrequent/Mild Contests", "Infrequent/Mild Cartoon or Fantasy Violence"],
                                               price: "$2.99", developer: "Example Games Inc."))
        #expect(app.listing.rows == [
            .init(label: "Age rating", value: "9+",
                  details: ["Infrequent/Mild Contests", "Infrequent/Mild Cartoon or Fantasy Violence"]),
            .init(label: "Price", value: "$2.99"),
            .init(label: "Developer", value: "Example Games Inc."),
        ])
    }

    @Test func missingAndBlankFieldsLeaveTheirRowsOut() throws {
        let json = """
        {"results": [{"trackName": "Bare", "contentAdvisoryRating": " ", "price": 0, "trackViewUrl": "not a url"}]}
        """
        let listing = try #require(Self.app(json)).listing
        #expect(listing.url == nil)
        #expect(listing.advisories == [])
        #expect(listing.rows == [.init(label: "Price", value: "Free")])
    }

    @Test func advisoriesWithoutARatingGetTheirOwnRow() throws {
        let json = """
        {"results": [{"trackName": "Unrated", "advisories": [" ", "Frequent/Intense Horror/Fear Themes"]}]}
        """
        let listing = try #require(Self.app(json)).listing
        #expect(listing.rows == [.init(label: "Content", value: "", details: ["Frequent/Intense Horror/Fear Themes"])])
    }

    @Test func aListingCachedBeforeAdvisoriesHasNone() throws {
        let old = #"{"ageRating": "12+", "price": "Free"}"#
        let listing = try JSONDecoder().decode(AppStoreListing.self, from: Data(old.utf8))
        #expect(listing.advisories == nil)
        #expect(listing.rows == [.init(label: "Age rating", value: "12+"), .init(label: "Price", value: "Free")])
    }

    @Test func onlyTheStoresOwnAnswerSaysAnAppIsNotInIt() {
        let empty = Data(#"{"resultCount": 0, "results": []}"#.utf8)
        guard case .notInStore = AppStoreLookup.answer(empty, status: 200) else { Issue.record("empty results"); return }
        let found = Data(#"{"results": [{"trackName": "Example"}]}"#.utf8)
        guard case let .found(app) = AppStoreLookup.answer(found, status: 200) else { Issue.record("a result"); return }
        #expect(app.trackName == "Example")
        for (data, status) in [(empty, 503), (empty, nil), (found, 403), (Data("<html>sign in</html>".utf8), 200), (Data(), 200)] {
            guard case .failed = AppStoreLookup.answer(data, status: status) else { Issue.record("status \(String(describing: status))"); return }
        }
    }

    @Test func aCachedListingRoundTrips() throws {
        let listing = AppStoreListing(url: URL(string: "https://apps.apple.com/us/app/x/id1"), ageRating: "4+", price: "Free")
        let decoded = try JSONDecoder().decode(AppStoreListing.self, from: JSONEncoder().encode(listing))
        #expect(decoded == listing)
    }
}
