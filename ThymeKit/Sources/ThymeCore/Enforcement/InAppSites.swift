import Foundation

/// An app and the websites it opens in its own browser, which follow the app's rules rather than their own (Settings ›
/// the kid's Screen Time › Websites inside apps). Shields go by the website, not the app showing it: Downtime's "every
/// website but what's allowed" blocked Libby's amazon.com page (it sends Kindle books there) though Libby was Always
/// Allowed.
public struct InAppSite: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    /// A scanned app (it has a token).
    public var app: UUID
    /// Scanned websites; each stands for its subdomains too ("www.amazon.com" for "read.amazon.com").
    public var sites: Set<UUID>

    public init(id: UUID = UUID(), app: UUID, sites: Set<UUID> = []) {
        self.id = id
        self.app = app
        self.sites = sites
    }
}

/// Lets an app's own websites (`InAppSite`) through the "everything but" and category shields wherever the app goes.
/// iOS can't let a website through inside one app only, so a browser that isn't shielded (Safari, when it's allowed
/// too) opens the site as well. Their use still counts as Apple reports it, and a rule naming the site itself (Blocked,
/// a limit, a Downtime window for some apps) still shields it, in the app too.
public enum InAppSites {
    /// The websites that `entries`' apps in `allowed` open: Apple's items and the scanned ones (which hold the tokens)
    /// for each chosen site and its subdomains. An app is in `allowed` itself, through an item for the same app (Apple's
    /// or another scan's), or through its category.
    public static func sites(for allowed: Set<UUID>, entries: [InAppSite], items: [UUID: TrackedItem]) -> Set<UUID> {
        guard !entries.isEmpty, !allowed.isEmpty else { return [] }
        let categories = EnforcementPlanner.categoryNames(allowed, items: items)
        let apps = Set(allowed.compactMap { items[$0] }.filter { $0.kind == .app }.compactMap { identifier(of: $0, items) })
        let hosts = entries.reduce(into: Set<String>()) { hosts, entry in
            guard let app = items[entry.app] else { return }
            let apple = app.isScanned ? app.match.flatMap { items[$0] } : app
            let bundleID = identifier(of: app, items)
            guard allowed.contains(entry.app) || bundleID.map(apps.contains) == true
                    || apple?.category.map(categories.contains) == true else { return }
            for site in entry.sites {
                guard let host = items[site].flatMap({ identifier(of: $0, items) }) else { continue }
                hosts.insert(host.hasPrefix("www.") ? String(host.dropFirst(4)) : host)
            }
        }
        guard !hosts.isEmpty else { return [] }
        return Set(items.values.filter { item in
            guard item.kind == .domain, let host = identifier(of: item, items) else { return false }
            return hosts.contains { host == $0 || host.hasSuffix("." + $0) }
        }.map(\.id))
    }

    /// A bundle ID or domain: a scanned item's is its match's.
    private static func identifier(of item: TrackedItem, _ items: [UUID: TrackedItem]) -> String? {
        item.isScanned ? item.match.flatMap { items[$0] }?.identifier : item.identifier
    }
}
