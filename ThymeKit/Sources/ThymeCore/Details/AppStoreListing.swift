import Foundation

/// What an app's details screen shows from its App Store listing: age rating, price, developer and a link to the
/// listing (PLAN.md §4.5). From the App Store's public lookup (`AppStoreLookup`), cached with the app's name and icon.
/// The lookup says nothing about ads or in-app purchases, so neither is here.
public struct AppStoreListing: Codable, Equatable, Sendable {
    /// The listing on apps.apple.com, which opens in the App Store app.
    public var url: URL?
    /// "4+", "12+", "17+".
    public var ageRating: String?
    /// "Free", "$4.99", in the store's currency.
    public var price: String?
    public var developer: String?

    public init(url: URL? = nil, ageRating: String? = nil, price: String? = nil, developer: String? = nil) {
        self.url = url
        self.ageRating = ageRating
        self.price = price
        self.developer = developer
    }

    public struct Row: Equatable, Sendable {
        public var label: String
        public var value: String
    }

    /// The details screen's rows, in order, without the ones the store left empty.
    public var rows: [Row] {
        [("Age rating", ageRating), ("Price", price), ("Developer", developer)].compactMap { label, value in
            value.map { Row(label: label, value: $0) }
        }
    }
}

/// The App Store's public lookup (`https://itunes.apple.com/lookup?bundleId=`): an app's name, icon and listing.
public struct AppStoreLookup: Decodable, Sendable {
    public struct App: Decodable, Sendable {
        public var trackName: String
        public var artworkUrl60: String?
        public var trackViewUrl: String?
        public var contentAdvisoryRating: String?
        public var formattedPrice: String?
        public var price: Double?
        public var artistName: String?

        public var icon: URL? { artworkUrl60.flatMap(URL.init(string:)) }

        public var listing: AppStoreListing {
            AppStoreListing(url: trackViewUrl.flatMap(Self.listingURL), ageRating: Self.text(contentAdvisoryRating),
                            price: Self.text(formattedPrice) ?? (price == 0 ? "Free" : nil), developer: Self.text(artistName))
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

    /// The first app in a lookup's response; nil when the store doesn't know the bundle ID or the response isn't one.
    public static func firstApp(in data: Data) -> App? {
        (try? JSONDecoder().decode(AppStoreLookup.self, from: data))?.results.first
    }
}
