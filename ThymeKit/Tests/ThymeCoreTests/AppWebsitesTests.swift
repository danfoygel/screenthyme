import Foundation
import Testing
@testable import ThymeCore

/// A limit naming Instagram and its websites: a grant for the app lifted only the app's token shield, and iOS kept the
/// app shielded through its www.instagram.com (with its own "Restricted" page). A pass for an app lets its own
/// websites through with it.
struct AppWebsitesTests {
    let kid = testKid.id
    let instagram = TrackedItem(kidID: testKid.id, kind: .app, identifier: "com.burbn.instagram", category: "Social",
                                firstSeen: dayStart)
    let www = TrackedItem(kidID: testKid.id, kind: .domain, identifier: "www.instagram.com", firstSeen: dayStart)
    let links = TrackedItem(kidID: testKid.id, kind: .domain, identifier: "l.instagram.com", firstSeen: dayStart)
    let reddit = TrackedItem(kidID: testKid.id, kind: .domain, identifier: "www.reddit.com", firstSeen: dayStart)
    // As Apple's lists give them: scanned items with tokens, matched to Apple's.
    var scannedInstagram: TrackedItem { scanned(.app, "i", match: instagram) }
    var scannedWWW: TrackedItem { scanned(.domain, "w", match: www) }
    var scannedLinks: TrackedItem { scanned(.domain, "l", match: links) }
    var scannedReddit: TrackedItem { scanned(.domain, "r", match: reddit) }
    var items: [UUID: TrackedItem] {
        Dictionary(uniqueKeysWithValues: [instagram, www, links, reddit, scannedInstagram, scannedWWW, scannedLinks,
                                          scannedReddit].map { ($0.id, $0) })
    }
    var instagramSites: Set<UUID> { [www.id, links.id, scannedWWW.id, scannedLinks.id] }

    func scanned(_ kind: ItemKind, _ hash: String, match: TrackedItem) -> TrackedItem {
        var item = TrackedItem(kidID: kid, kind: kind, identifier: TrackedItem.scannedPrefix + hash,
                               tokenData: Data([1]), firstSeen: dayStart)
        item.match = match.id
        return item
    }

    func grant(_ reason: BlockReason, _ item: UUID, at date: Date, usage: [UUID: Double] = [:]) -> AppliedGrant {
        let request = TimeRequest(kidID: kid, itemID: item, reason: reason, minutes: 5, at: date)
        let grant = TimeGrant(request: request, approved: true, minutes: 5, at: date, by: "Parent")
        return AppliedGrant(grant: grant, appliedAt: date, baselineSeconds: usage[item] ?? 0,
                            sitesBaselineSeconds: EnforcementPlanner.sitesBaseline(for: grant, items: items, usage: usage))
    }

    func plan(_ policy: Policy, usage: [UUID: Double] = [:], state: EnforcementDayState, at date: Date) -> EnforcementPlan {
        EnforcementPlanner.plan(policy: policy, items: items, usage: usage, state: state, now: date, calendar: utc)
    }

    @Test func anAppsSitesGoByItsBundleIDAndName() {
        #expect(AppWebsites.sites(of: [scannedInstagram.id], items: items) == instagramSites)
        #expect(AppWebsites.sites(of: [instagram.id], items: items) == instagramSites)
        #expect(AppWebsites.sites(of: [scannedWWW.id], items: items).isEmpty)
        let youtube = TrackedItem(kidID: kid, kind: .app, identifier: "com.google.ios.youtube", firstSeen: dayStart)
        #expect(AppWebsites.keys(app: youtube, items: [:]) == ["youtube"])
        // Its developer's name isn't the app's: com.google.Maps doesn't own every google.com site.
        let maps = TrackedItem(kidID: kid, kind: .app, identifier: "com.google.Maps", firstSeen: dayStart)
        #expect(AppWebsites.keys(app: maps, items: [:]) == ["maps"])
        let snapchat = TrackedItem(kidID: kid, kind: .app, identifier: "com.toyopagroup.picaboo", name: "Snapchat",
                                   firstSeen: dayStart)
        #expect(AppWebsites.keys(app: snapchat, items: [:]) == ["picaboo", "snapchat"])
        // Apple's name for it is only its developer's: every google.com site would be the app's.
        let google = TrackedItem(kidID: kid, kind: .app, identifier: "com.google.GoogleMobile", name: "Google",
                                 firstSeen: dayStart)
        #expect(AppWebsites.keys(app: google, items: [:]) == ["googlemobile"])
        let reddit = TrackedItem(kidID: kid, kind: .app, identifier: "com.reddit.Reddit", name: "Reddit", firstSeen: dayStart)
        #expect(AppWebsites.keys(app: reddit, items: [:]) == ["reddit"])
        let weather = TrackedItem(kidID: kid, kind: .app, identifier: "com.apple.weather", name: "Weather",
                                  firstSeen: dayStart)
        #expect(AppWebsites.keys(app: weather, items: [:]).isEmpty)
        #expect(AppWebsites.siteKey(host: "l.instagram.com") == "instagram")
        #expect(AppWebsites.siteKey(host: "www.bbc.co.uk") == "bbc")
        #expect(AppWebsites.siteKey(host: "localhost") == nil)
    }

    @Test func limitGrantForAnAppLetsItsWebsitesThrough() {
        let limit = AppLimit(name: "Instagram", items: [scannedInstagram.id, scannedWWW.id, scannedLinks.id,
                                                        scannedReddit.id], minutes: 60)
        let policy = Policy(kidID: kid, limits: [limit])
        var state = EnforcementDayState(day: testDay)
        state.limitFires[limit.id] = 60
        #expect(plan(policy, state: state, at: at(20, 0)).limitedItems
            == [scannedInstagram.id, scannedWWW.id, scannedLinks.id, scannedReddit.id])
        state.grants = [grant(.limit(limit.id), scannedInstagram.id, at: at(20, 45))]
        let given = plan(policy, state: state, at: at(20, 46))
        #expect(given.limitPasses == [limit.id: instagramSites.union([scannedInstagram.id])])
        // Reddit isn't Instagram's: it stays shielded.
        #expect(given.limitedItems == [scannedReddit.id])
        #expect(given.limitExceptions == instagramSites.union([scannedInstagram.id]))
    }

    /// The grant's minutes count the app's use and its websites' together, from when it was applied.
    @Test func anAppsWebsitesUseCountsAgainstItsGrant() {
        let limit = AppLimit(name: "Instagram", items: [scannedInstagram.id, scannedWWW.id], minutes: 60)
        let policy = Policy(kidID: kid, limits: [limit])
        var state = EnforcementDayState(day: testDay)
        state.limitFires[limit.id] = 60
        // A scanned item has its match's use (`UsageSnapshot.todayUsage`): Apple's items alone count.
        func usage(app: Double, site: Double) -> [UUID: Double] {
            [instagram.id: app, scannedInstagram.id: app, www.id: site, scannedWWW.id: site]
        }
        state.grants = [grant(.limit(limit.id), scannedInstagram.id, at: at(20, 45), usage: usage(app: 3600, site: 600))]
        #expect(state.grants[0].sitesBaselineSeconds == 600)
        #expect(plan(policy, usage: usage(app: 3660, site: 780), state: state, at: at(20, 50)).limitedItems.isEmpty)
        // 2 minutes in the app and 3 on its website: the 5 are used up.
        #expect(plan(policy, usage: usage(app: 3720, site: 780), state: state, at: at(20, 50)).limitedItems
            == [scannedInstagram.id, scannedWWW.id])
        // A grant applied by an older build counts the app's use only.
        state.grants[0].sitesBaselineSeconds = nil
        #expect(plan(policy, usage: usage(app: 3720, site: 780), state: state, at: at(20, 50)).limitedItems.isEmpty)
    }

    @Test func otherPassesForAnAppLetItsWebsitesThrough() {
        // One more minute over a limit.
        let limit = AppLimit(name: "Instagram", items: [scannedInstagram.id, scannedWWW.id], minutes: 60)
        var state = EnforcementDayState(day: testDay)
        state.limitFires[limit.id] = 60
        state.extraMinutes = [ExtraMinute(itemID: scannedInstagram.id, reason: .limit(limit.id), at: at(20, 0))]
        #expect(plan(Policy(kidID: kid, limits: [limit]), state: state, at: at(20, 0, 30)).limitedItems.isEmpty)

        // Downtime for some apps.
        let window = DowntimeWindow(name: "Homework", startMinute: 16 * 60, endMinute: 18 * 60,
                                    items: [scannedInstagram.id, scannedWWW.id, scannedReddit.id])
        var grant = grant(.downtime(window.id), scannedInstagram.id, at: at(16, 30))
        grant.windowStart = at(16, 0)
        state = EnforcementDayState(day: testDay)
        state.grants = [grant]
        let homework = plan(Policy(kidID: kid, downtime: [window]), state: state, at: at(16, 31))
        #expect(homework.scopedDowntime[0].items == [scannedReddit.id])

        // Blocked.
        state.grants = [self.grant(.blocked, scannedInstagram.id, at: at(12, 0))]
        let blocked = Policy(kidID: kid, blocked: [scannedInstagram.id, scannedWWW.id, scannedReddit.id])
        #expect(plan(blocked, state: state, at: at(12, 1)).blockedItems == [scannedReddit.id])
    }
}
