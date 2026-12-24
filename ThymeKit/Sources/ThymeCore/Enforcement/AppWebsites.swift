import Foundation

/// An app's own websites, which a pass for the app (a grant, one more minute) lets through with it.
///
/// iOS shields an app whose own website is shielded by its token: with the Instagram app let through a used-up limit
/// that also named www.instagram.com, iOS still found Instagram "Shielded" (dmd's verdict lists each app's associated
/// sites) and showed its own "Restricted" page, which our shield extension isn't asked to draw (the token shields name
/// only the website). Category shields of websites don't do it: in Downtime's "every website but what's allowed", Always
/// Allowed apps with sites of their own stayed open.
///
/// No API gives an app's associated sites, so they're guessed from names: a website is the app's when its domain's name
/// ("instagram" in l.instagram.com, "youtube" in m.youtube.com) is a word of the app's bundle ID after its developer
/// ("instagram" in com.burbn.instagram, "youtube" in com.google.ios.youtube) or is Apple's name for the app ("Snapchat"
/// for com.toyopagroup.picaboo). Apple's own apps have none.
public enum AppWebsites {
    /// The website items (Apple's and the scanned ones, which hold the tokens) that are the own sites of `apps`' apps.
    public static func sites(of apps: Set<UUID>, items: [UUID: TrackedItem]) -> Set<UUID> {
        let keys = apps.reduce(into: Set<String>()) { keys, id in
            guard let item = items[id], item.kind == .app else { return }
            keys.formUnion(Self.keys(app: item, items: items))
        }
        guard !keys.isEmpty else { return [] }
        return Set(items.values.filter { item in
            guard item.kind == .domain, let host = resolved(item, items)?.identifier,
                  let key = siteKey(host: host) else { return false }
            return keys.contains(key)
        }.map(\.id))
    }

    /// Seconds used today on `app`'s own websites, by Apple's items (a scanned one has its match's use too).
    public static func seconds(of app: UUID, items: [UUID: TrackedItem], usage: [UUID: Double]) -> Double {
        sites(of: [app], items: items).reduce(0) { total, id in
            items[id]?.isScanned == false ? total + (usage[id] ?? 0) : total
        }
    }

    /// Words too common to name an app's website.
    static let genericWords: Set<String> = ["ios", "iphone", "ipad", "app", "apps", "mobile", "client", "free", "lite",
                                            "universal", "prod", "release", "main", "watchkitapp"]

    /// The names of `app`'s website, by its bundle ID and Apple's name for it.
    static func keys(app: TrackedItem, items: [UUID: TrackedItem]) -> Set<String> {
        let apple = resolved(app, items)
        guard let bundleID = apple?.identifier.lowercased(), !bundleID.hasPrefix("com.apple.") else { return [] }
        let words = bundleID.split(separator: ".").map(String.init)
        var keys = Set(words.count >= 3 ? words.dropFirst(2) : words.dropFirst(words.count > 1 ? 1 : 0))
        // Apple's name, unless it's only the developer's ("Google" for com.google.GoogleMobile): every site of the
        // developer's would be the app's.
        if let name = app.name ?? apple?.name {
            let key = String(name.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) })
            if words.count < 3 || key != words[1] || keys.contains(key) { keys.insert(key) }
        }
        return keys.filter { $0.count >= 4 && !genericWords.contains($0) }
    }

    /// The name in a website's domain: "instagram" for l.instagram.com, "bbc" for www.bbc.co.uk.
    static func siteKey(host: String) -> String? {
        let labels = host.lowercased().split(separator: ".").map(String.init)
        guard labels.count >= 2, let top = labels.last else { return nil }
        let second = labels[labels.count - 2]
        // A country's second level (co.uk, com.au): the name is one label further in.
        if labels.count >= 3, top.count == 2, second.count <= 3 { return labels[labels.count - 3] }
        return second
    }

    /// A scanned item stands for its match (Apple's item, which has the bundle ID or domain).
    private static func resolved(_ item: TrackedItem, _ items: [UUID: TrackedItem]) -> TrackedItem? {
        item.isScanned ? item.match.flatMap { items[$0] } : item
    }
}
