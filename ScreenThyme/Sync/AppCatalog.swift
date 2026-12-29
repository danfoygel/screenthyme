import Foundation
import ManagedSettings
import Observation
import ThymeCore
import UIKit

/// Real names and icons for the bundle IDs and domains in Apple's data (PLAN.md §15.6), cached on each phone.
/// Apps come from the App Store's public lookup, which knows most of Apple's own apps too (`BuiltInApps` keeps their
/// short names); websites from the sites themselves. Apps take the store's icon first and then the matched scanned
/// item's, as the kid's phone draws it; Music, whose store icon isn't the phone's, takes the item's first (App Store
/// isn't in the store). Settings, which the scan never offers, gets a drawn gear. The family's own apps, installed from
/// Xcode, aren't in the store: the build copies their names and icons in from their projects on the Mac
/// (`Tools/OwnApps`). An icon a parent chose (`AppIcon`) comes before all of them.
@MainActor @Observable
final class AppCatalog {
    static let shared = AppCatalog()

    struct Entry: Codable {
        var name: String
        var icon: URL?
        /// The app's App Store listing, for its details screen; nil for an entry not from the store, or one cached
        /// before listings were kept (looked up again, as is a listing cached before advisories were kept).
        var store: AppStoreListing?
    }

    enum Icon {
        case remote(URL)
        case image(UIImage)
        case token(ApplicationToken)
        /// An SF Symbol on a gray tile, for an Apple app with no icon anywhere we can reach, or any other with none yet.
        case symbol(String)

        /// A gray tile in place of an app's or website's icon, so its name lines up with the others'.
        static func placeholder(for kind: ItemKind) -> Icon? {
            switch kind {
            case .app: .symbol("app.dashed")
            case .domain: .symbol("globe")
            case .category: nil
            }
        }
    }

    private static let symbols = ["com.apple.Preferences": "gearshape.fill", "com.apple.webapp": "globe"]
    /// Apple apps whose store icon isn't the phone's (Music's is a white tile).
    private static let tokenFirst: Set<String> = ["com.apple.Music"]

    /// By bundle ID.
    private(set) var entries: [String: Entry] = [:]
    /// By domain.
    private(set) var siteIcons: [String: URL] = [:]
    /// Item ID → the token of the scanned item matched to it.
    private var matchedTokens: [UUID: Data] = [:]
    /// `AppIcons.key` → the icon a parent chose, decoded once.
    private var customIcons: [String: UIImage] = [:]
    /// Scanned item ID → the key of its match, whose icon it shows.
    private var scannedKeys: [UUID: String] = [:]
    /// Looked up this launch and not found: apps the store says it lacks, sites with no icon that loaded.
    private var unknown: Set<String> = []
    private let url = URL.applicationSupportDirectory.appending(path: "app-catalog.json")
    private let sitesURL = URL.applicationSupportDirectory.appending(path: "site-icons.json")

    private init() {
        if let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode([String: Entry].self, from: data) {
            entries = saved
        }
        entries.merge(Self.ownApps.mapValues { Entry(name: $0.name) }) { _, own in own }
        if let data = try? Data(contentsOf: sitesURL), let saved = try? JSONDecoder().decode([String: URL].self, from: data) {
            siteIcons = saved
        }
    }

    /// The name to show and sort by: nickname, the App Store's name, or the item's own (a scanned app goes by its match).
    func name(of item: TrackedItem, in items: [UUID: TrackedItem]) -> String? {
        if let nickname = item.nickname { return nickname }
        if item.isScanned { return item.match.flatMap { items[$0] }.flatMap { name(of: $0, in: items) } }
        return item.kind == .app ? entries[item.identifier]?.name ?? item.displayName : item.displayName
    }

    /// The App Store's name or the item's own, without a parent's (a scanned item's is its match's).
    func appleName(of item: TrackedItem, in items: [UUID: TrackedItem]) -> String {
        var named = AppNames.named(item, in: items)
        named.nickname = nil
        return name(of: named, in: [:]) ?? named.displayName
    }

    /// The name to show where a parent's name could mislead (Edits): "Calculator (Gmail)" when a parent renamed it,
    /// else Apple's.
    func nameWithApple(of item: TrackedItem, in items: [UUID: TrackedItem]) -> String {
        AppNames.shown(name(of: item, in: items), apple: appleName(of: item, in: items))
    }

    /// The App Store listing of the app with this bundle ID; none for the family's own apps or one the store lacks.
    func listing(forBundle bundle: String) -> AppStoreListing? {
        Self.ownApps[bundle] == nil ? entries[bundle]?.store : nil
    }

    func icon(for item: TrackedItem) -> Icon? {
        if let custom = customIcon(for: item) { return .image(custom) }
        switch item.kind {
        case .app:
            // The store's icon is an ordinary image. A token's label is drawn outside the app, so the bug button's
            // screenshot leaves a gap, and it's a blank tile for an app this phone lacks.
            let token = TokenCoding.application(matchedTokens[item.id])
            if Self.tokenFirst.contains(item.identifier), let token { return .token(token) }
            if let own = Self.ownApps[item.identifier]?.icon { return .image(own) }
            if let url = entries[item.identifier]?.icon { return .remote(url) }
            if let token { return .token(token) }
            if item.identifier == Bundle.main.bundleIdentifier, let own = Self.ownIcon { return .image(own) }
            return Self.symbols[item.identifier].map(Icon.symbol)
        case .domain:
            return siteIcons[item.identifier].map(Icon.remote)
        case .category:
            return nil
        }
    }

    /// The icon a parent chose for the item's app or website (a scanned item's match's), if any.
    func customIcon(for item: TrackedItem) -> UIImage? {
        guard !customIcons.isEmpty else { return nil }
        let key = item.isScanned ? scannedKeys[item.id] : AppIcons.key(for: item, items: [:])
        return key.flatMap { customIcons[$0] }
    }

    /// The icons parents chose, from the family's records (`FamilyData`).
    func useCustomIcons(_ icons: some Sequence<AppIcon>) {
        customIcons = AppIcons.images(icons).compactMapValues { UIImage(data: $0) }
    }

    func lookUp(_ items: some Sequence<TrackedItem>) async {
        let items = Array(items)
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        scannedKeys = Dictionary(items.filter(\.isScanned).compactMap { item in
            AppIcons.key(for: item, items: byID).map { (item.id, $0) }
        }, uniquingKeysWith: { a, _ in a })
        matchedTokens = Dictionary(items.compactMap { item in item.match.flatMap { id in item.tokenData.map { (id, $0) } } },
                                   uniquingKeysWith: { a, _ in a })
        await lookUpApps(Set(items.filter { $0.kind == .app && !$0.isScanned }.map(\.identifier)))
        await lookUpSites(Set(items.filter { $0.kind == .domain && !$0.isScanned }.map(\.identifier)))
    }

    private func lookUpApps(_ bundles: Set<String>) async {
        // An entry cached before listings (or their advisories) were kept is looked up again; ScreenThyme and the
        // family's own apps aren't in the store.
        let bundles = bundles.filter { bundle in
            if bundle == Bundle.main.bundleIdentifier || Self.ownApps[bundle] != nil { return entries[bundle] == nil }
            return entries[bundle]?.store?.advisories == nil && !unknown.contains(bundle)
        }
        guard !bundles.isEmpty else { return }
        for bundle in bundles {
            if bundle == Bundle.main.bundleIdentifier {
                entries[bundle] = Entry(name: Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "ScreenThyme")
                continue
            }
            var components = URLComponents(string: "https://itunes.apple.com/lookup")!
            components.queryItems = [URLQueryItem(name: "bundleId", value: bundle)]
            // A lookup that fails (the network is down) keeps the entry already cached and is tried again at the next
            // one; only an app the store says it lacks waits for another launch.
            // Short, since a lookup that keeps failing is tried at every parent poll, which waits for it.
            let request = URLRequest(url: components.url!, timeoutInterval: 10)
            guard let (data, response) = try? await URLSession.shared.data(for: request) else { continue }
            switch AppStoreLookup.answer(data, status: (response as? HTTPURLResponse)?.statusCode) {
            case let .found(found):
                // The store says "Apple Music"; the phone says "Music".
                entries[bundle] = Entry(name: BuiltInApps.names[bundle] ?? found.trackName, icon: found.icon, store: found.listing)
            case .notInStore:
                unknown.insert(bundle)
            case .failed:
                continue
            }
        }
        try? JSONEncoder().encode(entries.filter { Self.ownApps[$0.key] == nil }).write(to: url, options: .atomic)
    }

    private func lookUpSites(_ domains: Set<String>) async {
        let domains = domains.filter { siteIcons[$0] == nil && !unknown.contains($0) }
        guard !domains.isEmpty else { return }
        let found = await withTaskGroup(of: (String, URL?).self) { group in
            for domain in domains {
                group.addTask { (domain, await Self.siteIcon(domain)) }
            }
            var found: [(String, URL?)] = []
            for await result in group { found.append(result) }
            return found
        }
        for (domain, icon) in found {
            if let icon { siteIcons[domain] = icon } else { unknown.insert(domain) }
        }
        try? JSONEncoder().encode(siteIcons).write(to: sitesURL, options: .atomic)
    }

    /// The first icon that loads: one the home page names, else a usual path, for the domain and then its parent's.
    private nonisolated static func siteIcon(_ domain: String) async -> URL? {
        let session = URLSession(configuration: {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 10
            return configuration
        }())
        defer { session.finishTasksAndInvalidate() }
        for host in SiteIcons.hosts(for: domain) {
            let home = URL(string: "https://\(host)/")!
            var candidates: [URL] = []
            if let (data, response) = try? await session.data(from: home) {
                candidates += SiteIcons.linked(in: String(decoding: data.prefix(500_000), as: UTF8.self),
                                               base: response.url ?? home)
            }
            for candidate in candidates + SiteIcons.fallbacks(host: host) {
                if let (data, response) = try? await session.data(from: candidate),
                   (response as? HTTPURLResponse)?.statusCode == 200,
                   let image = UIImage(data: data), image.size.width >= 16 {
                    return candidate
                }
            }
        }
        return nil
    }

    /// This phone's copy of ScreenThyme's icon (it isn't in the store).
    private static let ownIcon: UIImage? = {
        let icons = Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any]
        let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
        return (primary?["CFBundleIconFiles"] as? [String])?.last.flatMap { UIImage(named: $0) }
            ?? (primary?["CFBundleIconName"] as? String).flatMap { UIImage(named: $0) }
    }()

    /// The family's own apps by bundle ID, as this build copied them in (`Tools/OwnApps/own_apps.py`); none when the
    /// Mac that built it didn't have their projects.
    private static let ownApps: [String: (name: String, icon: UIImage?)] = {
        struct Listed: Decodable {
            var name: String
            var icon: String?
        }
        guard let folder = Bundle.main.url(forResource: "OwnApps", withExtension: nil),
              let data = try? Data(contentsOf: folder.appending(path: "own-apps.json")),
              let listed = try? JSONDecoder().decode([String: Listed].self, from: data) else { return [:] }
        return listed.mapValues { app in
            (app.name, app.icon.flatMap { UIImage(contentsOfFile: folder.appending(path: $0).path) })
        }
    }()
}
