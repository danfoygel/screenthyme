import Foundation
import Testing
@testable import ThymeCore

/// Libby's in-app browser opens amazon.com for Kindle books; with Libby Always Allowed, the site goes through its shields.
struct InAppSitesTests {
    let kid = testKid.id
    let libby = TrackedItem(kidID: testKid.id, kind: .app, identifier: "com.overdrive.dewey",
                            category: "Information & Reading", firstSeen: dayStart)
    let amazonApp = TrackedItem(kidID: testKid.id, kind: .app, identifier: "com.amazon.Amazon", category: "Shopping & Food",
                                firstSeen: dayStart)
    let amazon = TrackedItem(kidID: testKid.id, kind: .domain, identifier: "www.amazon.com", firstSeen: dayStart)
    let reader = TrackedItem(kidID: testKid.id, kind: .domain, identifier: "read.amazon.com", firstSeen: dayStart)
    let ads = TrackedItem(kidID: testKid.id, kind: .domain, identifier: "c.amazon-adsystem.com", firstSeen: dayStart)
    let shopping = TrackedItem(kidID: testKid.id, kind: .category, identifier: "Shopping & Food", firstSeen: dayStart)
    let reading = TrackedItem(kidID: testKid.id, kind: .category, identifier: "Information & Reading", firstSeen: dayStart)
    // As Apple's lists give them: scanned items with tokens, matched to Apple's.
    var scannedLibby: TrackedItem { scanned(.app, "l", match: libby) }
    var scannedAmazon: TrackedItem { scanned(.domain, "a", match: amazon) }
    var scannedReader: TrackedItem { scanned(.domain, "r", match: reader) }
    var libbysAmazon: InAppSite { InAppSite(app: scannedLibby.id, sites: [scannedAmazon.id]) }
    var sites: Set<UUID> { [amazon.id, scannedAmazon.id, reader.id, scannedReader.id] }

    func scanned(_ kind: ItemKind, _ hash: String, match: TrackedItem, token: Bool = true) -> TrackedItem {
        var item = TrackedItem(kidID: kid, kind: kind, identifier: TrackedItem.scannedPrefix + hash,
                               tokenData: token ? Data([1]) : nil, firstSeen: dayStart)
        item.match = match.id
        return item
    }

    var items: [UUID: TrackedItem] {
        Dictionary(uniqueKeysWithValues: [libby, amazonApp, amazon, reader, ads, shopping, reading, scannedLibby,
                                          scannedAmazon, scannedReader].map { ($0.id, $0) })
    }

    func plan(_ policy: Policy, usage: [UUID: Double] = [:], at date: Date = at(1, 0)) -> EnforcementPlan {
        EnforcementPlanner.plan(policy: policy, items: items, usage: usage, state: EnforcementDayState(day: testDay),
                                now: date, calendar: utc)
    }

    @Test func anAllowedAppBringsItsSitesAndTheirSubdomains() {
        let entries = [libbysAmazon]
        #expect(InAppSites.sites(for: [scannedLibby.id], entries: entries, items: items) == sites)
        #expect(InAppSites.sites(for: [libby.id], entries: entries, items: items) == sites)
        #expect(InAppSites.sites(for: [reading.id], entries: entries, items: items) == sites)
        // Not for the Amazon app or its category, with no entries, or with nothing allowed.
        #expect(InAppSites.sites(for: [amazonApp.id, shopping.id], entries: entries, items: items).isEmpty)
        #expect(InAppSites.sites(for: [scannedLibby.id], entries: [], items: items).isEmpty)
        #expect(InAppSites.sites(for: [], entries: entries, items: items).isEmpty)
        // A subdomain stands for itself only: read.amazon.com doesn't bring www.amazon.com.
        let reader = [InAppSite(app: scannedLibby.id, sites: [scannedReader.id])]
        #expect(InAppSites.sites(for: [scannedLibby.id], entries: reader, items: items)
            == [self.reader.id, scannedReader.id])
    }

    @Test func downtimeAndLimitsLetTheSitesThrough() {
        let night = DowntimeWindow(name: "Night", startMinute: 0, endMinute: 6 * 60)
        let shoppingTime = DowntimeWindow(name: "Homework", startMinute: 0, endMinute: 6 * 60, items: [shopping.id, amazon.id])
        let shop = AppLimit(name: "Shopping", items: [shopping.id, scannedAmazon.id], minutes: 10)
        let policy = Policy(kidID: kid, downtime: [night, shoppingTime], alwaysAllowed: [scannedLibby.id], limits: [shop],
                            inAppSites: [libbysAmazon])
        let plan = plan(policy, usage: [amazonApp.id: 20 * 60.0])
        #expect(plan.alwaysAllowed == [scannedLibby.id])
        #expect(plan.downtimeExceptions == sites.union([scannedLibby.id]))
        #expect(plan.exhaustedLimits == [shop.id])
        #expect(plan.limitExceptions == sites)
        // Rules naming amazon.com itself still shield it, in Safari too: only the category shields let it through.
        #expect(plan.scopedDowntime.map(\.items) == [[shopping.id, amazon.id]])
        // The window names amazon.com, so it isn't among its exceptions (as Apple's item or the scanned one); the rest
        // of Libby's sites are.
        #expect(plan.scopedDowntime.first?.exceptions.isDisjoint(with: [amazon.id, scannedAmazon.id]) == true)
        #expect(plan.scopedDowntime.first?.exceptions.isSuperset(of: [reader.id, scannedReader.id]) == true)
        #expect(plan.limitedItems == [shopping.id, scannedAmazon.id])
    }

    @Test func blockedStillBlocksAndOtherAppsChangeNothing() {
        let blocked = Policy(kidID: kid, alwaysAllowed: [scannedLibby.id], blocked: [scannedAmazon.id],
                             inAppSites: [libbysAmazon])
        #expect(plan(blocked, at: at(12, 0)).blockedItems == [scannedAmazon.id])

        let night = DowntimeWindow(name: "Night", startMinute: 0, endMinute: 6 * 60)
        let amazonAllowed = Policy(kidID: kid, downtime: [night], alwaysAllowed: [amazonApp.id], inAppSites: [libbysAmazon])
        #expect(plan(amazonAllowed).downtimeExceptions == [amazonApp.id])
    }

    @Test func entriesFollowNewTokensAndShowInTheHistory() throws {
        // A later scan gave both new tokens.
        let oldLibby = scanned(.app, "l0", match: libby, token: false)
        let oldAmazon = scanned(.domain, "a0", match: amazon, token: false)
        let all = items.merging([oldLibby, oldAmazon].map { ($0.id, $0) }) { a, _ in a }
        let policy = Policy(kidID: kid, inAppSites: [InAppSite(app: oldLibby.id, sites: [oldAmazon.id])])
        let followed = policy.followingNewTokens(items: all)
        #expect(followed.inAppSites.map(\.app) == [scannedLibby.id])
        #expect(followed.inAppSites.map(\.sites) == [[scannedAmazon.id]])

        let decoded = try JSONDecoder().decode(Policy.self, from: JSONEncoder().encode(followed))
        #expect(decoded == followed)

        let edits = PolicyEdit.between(Policy(kidID: kid), followed)
        #expect(edits == [.inAppSites(app: scannedLibby.id, added: [scannedAmazon.id], removed: [])])
        #expect(edits.first?.describe(name: { $0 == scannedLibby.id ? "Libby" : "amazon.com" }).title
            == "Changed websites inside Libby")
    }
}
