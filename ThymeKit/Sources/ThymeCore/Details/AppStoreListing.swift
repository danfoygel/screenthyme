import Foundation

/// What an app's details screen shows from its App Store listing: age rating and the content behind it, price,
/// developer and a link to the listing (PLAN.md §4.5). From the App Store's public lookup (`AppStoreLookup`), cached with the app's name and icon.
/// The lookup says nothing about ads or in-app purchases, so neither is here.
public struct AppStoreListing: Codable, Equatable, Sendable {
    /// The listing on apps.apple.com, which opens in the App Store app.
    public var url: URL?
    /// As the store gives it: "4+", "9+", "12+", "17+".
    public var ageRating: String?
    /// The content behind the age rating, as the store words it: "Infrequent/Mild Cartoon or Fantasy Violence".
    /// Empty when the store lists none; nil for a listing cached before these were kept (looked up again).
    public var advisories: [String]?
    /// "Free", "$4.99", in the store's currency.
    public var price: String?
    public var developer: String?

    public init(url: URL? = nil, ageRating: String? = nil, advisories: [String]? = nil, price: String? = nil,
                developer: String? = nil) {
        self.url = url
        self.ageRating = ageRating
        self.advisories = advisories
        self.price = price
        self.developer = developer
    }

    public struct Row: Equatable, Sendable {
        public var label: String
        public var value: String
        /// Lines under the row: the age rating's advisories.
        public var details: [String] = []
    }

    /// The details screen's rows, in order, without the ones the store left empty. The advisories go under the age
    /// rating, or on their own row when the store gave no rating.
    public var rows: [Row] {
        let advisories = advisories ?? []
        var rows = [("Price", price), ("Developer", developer)].compactMap { label, value in
            value.map { Row(label: label, value: $0) }
        }
        if let ageRating {
            rows.insert(Row(label: "Age rating", value: ageRating, details: advisories), at: 0)
        } else if !advisories.isEmpty {
            rows.insert(Row(label: "Content", value: "", details: advisories), at: 0)
        }
        return rows
    }
}

/// The App Store's public lookup (`https://itunes.apple.com/lookup?bundleId=`): an app's name, icon and listing.
public struct AppStoreLookup: Decodable, Sendable {
    public struct App: Decodable, Sendable {
        public var trackName: String
        public var artworkUrl60: String?
        public var trackViewUrl: String?
        public var contentAdvisoryRating: String?
        public var advisories: [String]?
        public var formattedPrice: String?
        public var price: Double?
        public var artistName: String?

        public var icon: URL? { artworkUrl60.flatMap(URL.init(string:)) }

        public var listing: AppStoreListing {
            AppStoreListing(url: trackViewUrl.flatMap(Self.listingURL), ageRating: Self.text(contentAdvisoryRating),
                            advisories: (advisories ?? []).compactMap(Self.text), price: Self.text(formattedPrice) ?? (price == 0 ? "Free" : nil), developer: Self.text(artistName))
        }

        /// The listing's address without the store's tracking query ("?uo=4").
        static func listingURL(_ text: String) -> URL? {
            guard var components = URLComponents(string: text), components.scheme == "https", components.host != nil
            else { return nil }
            components.query = nil
            return components.url
        }

        private static func text(_ value: String?) -> String? {
            let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }
    }

    public var results: [App]

    public enum Answer: Sendable {
        case found(App)
        /// The store answered, with no app for the bundle ID.
        case notInStore
        /// No answer to go on (a status other than 200, or a body that isn't a lookup's): ask again.
        case failed
    }

    /// What a lookup's response says, with its HTTP status.
    public static func answer(_ data: Data, status: Int?) -> Answer {
        guard status == 200, let lookup = try? JSONDecoder().decode(AppStoreLookup.self, from: data) else { return .failed }
        return lookup.results.first.map(Answer.found) ?? .notInStore
    }
}
