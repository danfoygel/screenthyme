import Foundation
import Testing
@testable import ThymeCore

/// Two parents' phones saving the same kid's policy from the same starting copy (`base`): the server has the other
/// phone's save, and this phone's (`ours`) is merged on top of it.
struct PolicyMergeTests {
    let kid = testKid.id
    let roblox = UUID(), youtube = UUID(), maps = UUID()
    let games = AppLimit(name: "Games", items: [UUID()], minutes: 60)
    let video = AppLimit(name: "Video", items: [UUID()], minutes: 30)
    let bedtime = DowntimeWindow(name: "Bedtime", startMinute: 21 * 60, endMinute: 7 * 60)

    var base: Policy { Policy(kidID: kid, updatedAt: at(9, 0), downtime: [bedtime], limits: [games, video]) }

    func edited(_ change: (inout Policy) -> Void) -> Policy {
        var policy = base
        change(&policy)
        return policy
    }

    @Test func editsToDifferentFieldsBothSurvive() {
        let server = edited { $0.downtime[0].endMinute = 8 * 60 }
        let ours = edited { $0.limits[0].minutes = 90 }
        let merged = server.merging(ours, base: base)
        #expect(merged.downtime[0].endMinute == 8 * 60)
        #expect(merged.limits[0].minutes == 90)
        #expect(merged.limits[1] == video)
    }

    @Test func theSameFieldGoesToTheLaterSave() {
        let server = edited { $0.limits[0].minutes = 45 }
        let ours = edited { $0.limits[0].minutes = 120 }
        #expect(server.merging(ours, base: base).limits[0].minutes == 120)
    }

    @Test func itemsAddedOnEachPhoneAreAllThere() {
        let server = edited { $0.alwaysAllowed = [maps] }
        let ours = edited { $0.alwaysAllowed = [youtube]; $0.blocked = [roblox] }
        let merged = server.merging(ours, base: base)
        #expect(merged.alwaysAllowed == [maps, youtube])
        #expect(merged.blocked == [roblox])
    }

    @Test func aLimitDeletedOnTheOtherPhoneStaysDeleted() {
        let server = edited { $0.limits.removeAll { $0.id == games.id } }
        let ours = edited { $0.limits[0].minutes = 90; $0.limits[1].minutes = 40 }
        let merged = server.merging(ours, base: base)
        #expect(merged.limits.map(\.id) == [video.id])
        #expect(merged.limits[0].minutes == 40)
    }

    @Test func aLimitAddedOnEachPhoneIsKept() {
        let homework = AppLimit(name: "Homework", items: [UUID()], minutes: 20)
        let social = AppLimit(name: "Social", items: [UUID()], minutes: 15)
        let server = edited { $0.limits.append(social) }
        let ours = edited { $0.limits.append(homework); $0.limits.removeAll { $0.id == video.id } }
        let merged = server.merging(ours, base: base)
        #expect(Set(merged.limits.map(\.id)) == [games.id, social.id, homework.id])
    }

    @Test func modesMergeByIDAndKeepTheirOrder() {
        let swim = ScheduleMode(name: "Swimming", times: [ModeTime(startMinute: 930, endMinute: 1005, weekdays: [3, 4, 5, 6])])
        let ski = ScheduleMode(name: "Skiing")
        var withModes = base
        withModes.schedule.modes = [swim, ski]
        var server = withModes
        server.schedule.modes[0].name = "Swim team"
        var ours = withModes
        ours.schedule.modes = [ski, swim]
        ours.schedule.modes[0].geofence = ModeGeofence(place: UUID(), miles: 2)
        let merged = server.merging(ours, base: withModes)
        #expect(merged.schedule.modes.map(\.name) == ["Skiing", "Swim team"])
        #expect(merged.schedule.modes[0].geofence?.miles == 2)
    }

    @Test func anUnblockSurvivesADowntimeEditOnTheOtherPhone() {
        let start = edited { $0.blocked = [roblox, youtube] }
        var unblocked = start
        unblocked.blocked.remove(roblox)
        var downtime = start
        downtime.downtime = []
        // Either order: the unblock stays, and so does the Downtime edit.
        for merged in [unblocked.merging(downtime, base: start), downtime.merging(unblocked, base: start)] {
            #expect(merged.blocked == [youtube])
            #expect(merged.downtime.isEmpty)
        }
    }

    @Test func temporaryChangesFromBothPhonesAreKept() {
        func temporary(_ after: Policy) -> TemporaryChange {
            TemporaryChange(id: UUID(), until: .distantFuture, before: base, after: after)
        }
        var server = edited { $0.limits[0].minutes = 90 }
        server.temporary = [temporary(server)]
        var ours = edited { $0.blocked = [roblox] }
        ours.temporary = [temporary(ours)]
        let merged = server.merging(ours, base: base)
        #expect(Set(merged.temporary.map(\.id)) == Set((server.temporary + ours.temporary).map(\.id)))
    }

    @Test func withoutAnotherSaveTheResultIsOurs() {
        var ours = edited { $0.limits[0].minutes = 90; $0.enabled = false; $0.restrictions.denySiri = true }
        #expect(base.merging(ours, base: base) == ours)
    }

    @Test func websitesInsideAppsMergeByApp() {
        let (libby, browser, amazon, short, wiki) = (UUID(), UUID(), UUID(), UUID(), UUID())
        // Added while the other parent saved something else.
        let added = InAppSite(app: libby, sites: [amazon])
        let limited = edited { $0.limits[0].minutes = 90 }
        let ours = edited { $0.inAppSites = [added] }
        #expect(limited.merging(ours, base: base).inAppSites == [added])
        #expect(limited.merging(ours, base: base).limits[0].minutes == 90)

        // Each parent adds a website to the same app; one also adds an app, and the other removes one.
        let old = InAppSite(app: browser, sites: [wiki])
        let start = edited { $0.inAppSites = [added, old] }
        var server = start
        server.inAppSites[0].sites.insert(wiki)
        server.inAppSites.removeAll { $0.id == old.id }
        var second = start
        second.inAppSites[0].sites = [short]
        let new = InAppSite(app: UUID(), sites: [amazon])
        second.inAppSites.append(new)
        let merged = server.merging(second, base: start)
        #expect(merged.inAppSites == [InAppSite(id: added.id, app: libby, sites: [short, wiki]), new])
    }

    // MARK: Every field

    /// Labels of the stored properties `a` and `b` have the same value of.
    func sameFields<T>(_ a: T, _ b: T) -> Set<String> {
        Set(zip(Mirror(reflecting: a).children, Mirror(reflecting: b).children).compactMap { a, b in
            a.value as? AnyHashable == b.value as? AnyHashable ? a.label : nil
        })
    }

    /// A field missing from `Policy.replaying` is lost in a merged save, and never changes back after a temporary one.
    /// A new field fails here until `after` changes it, and then until `replaying` carries it.
    @Test func everyFieldMergesAndChangesBack() throws {
        let ids = (0..<4).map { _ in UUID() }
        let (modeTime, override) = (ModeTime(startMinute: 60, endMinute: 120),
                                    PolicyOverride(policy: UUID(), name: "Homework", start: at(9, 0), end: nil, by: "Mom"))
        let before = Policy(kidID: kid, updatedAt: at(9, 0), downtime: [bedtime], alwaysAllowed: [ids[0]], uncounted: [ids[0]],
                            limits: [games], blocked: [ids[2]], groups: [ItemGroup(name: "Fun", items: [ids[0]])],
                            inAppSites: [InAppSite(app: ids[0], sites: [ids[1]])],
                            schedule: Schedule(modes: [ScheduleMode(name: "Swimming")]))
        var after = before
        after.updatedAt = at(10, 0)
        after.enabled.toggle()
        after.downtime[0].name = "Night"
        after.downtime[0].startMinute += 30
        after.downtime[0].endMinute += 30
        after.downtime[0].weekdays = [2, 3]
        after.downtime[0].items = [ids[1]]
        after.alwaysAllowed = [ids[1]]
        after.uncounted = [ids[1]]
        after.limits[0].name = "Play"
        after.limits[0].items = [ids[1]]
        after.limits[0].allApps.toggle()
        after.limits[0].minutes += 15
        after.limits[0].weekdayMinutes = [1: 90]
        after.limits[0].enabled.toggle()
        after.limits[0].goal = LimitGoal(minutes: 30)
        after.blocked = [ids[3]]
        after.groups[0].name = "Play"
        after.groups[0].items = [ids[1]]
        after.groups[0].moved = [ids[2]]
        after.groups[0].isOwn.toggle()
        after.breaks = BreakRule()
        after.limitWarningPercents = [75]
        after.inAppSites[0].app = ids[2]
        after.inAppSites[0].sites = [ids[3]]
        after.schedule.modes[0].name = "Skiing"
        after.schedule.modes[0].times = [modeTime]
        after.schedule.modes[0].geofence = ModeGeofence(place: ids[0])
        after.schedule.modes[0].policy = ids[1]
        after.schedule.defaultPolicy = ids[2]
        after.schedule.override = override
        after.selfApproval = SelfApprovalRule(enabled: false, waitMinutes: 5)
        after.restrictions.denyAppInstallation = true
        after.restrictions.denyAppRemoval = true
        after.restrictions.denyInAppPurchases = true
        after.restrictions.requirePasswordForPurchases = true
        after.restrictions.maximumAppRating = 300
        after.restrictions.denyExplicitContent = true
        after.restrictions.maximumMovieRating = 300
        after.restrictions.maximumTVShowRating = 300
        after.restrictions.denyBookstoreErotica = true
        after.restrictions.denyMusicService = true
        after.restrictions.webFilter = .allowedOnly(["pbskids.org"])
        after.restrictions.denySiri = true
        after.restrictions.denyMultiplayerGaming = true
        after.restrictions.denyAddingFriends = true
        after.restrictions.lockAccounts = true
        after.restrictions.lockPasscode = true
        after.restrictions.lockAppCellularData = true
        after.restrictions.lockCellularPlan = true
        after.restrictions.lockESIM = true
        after.restrictions.requireAutomaticDateAndTime = true
        after.restrictions.denySafariAutoFill = true
        let change = TemporaryChange(id: UUID(), until: at(24, 0), before: before, after: after)
        after.temporary = [change]

        // `after` changes every field of the policy and of what it holds, but the ids (a group's category is one too).
        #expect(sameFields(before, after) == ["kidID"])
        #expect(sameFields(before.restrictions, after.restrictions) == [])
        #expect(sameFields(before.schedule, after.schedule) == [])
        #expect(try sameFields(#require(before.schedule.modes.first), #require(after.schedule.modes.first)) == ["id"])
        #expect(try sameFields(#require(before.downtime.first), #require(after.downtime.first)) == ["id"])
        #expect(try sameFields(#require(before.limits.first), #require(after.limits.first)) == ["id"])
        #expect(try sameFields(#require(before.groups.first), #require(after.groups.first)) == ["id", "category"])
        #expect(try sameFields(#require(before.inAppSites.first), #require(after.inAppSites.first)) == ["id"])

        #expect(before.merging(after, base: before) == after)
        var back = after.reverting(change)
        back.temporary = []
        back.updatedAt = before.updatedAt
        #expect(back == before)
    }

    @Test func restrictionsMergeSettingBySetting() {
        let server = edited { $0.restrictions.denySiri = true }
        let ours = edited { $0.restrictions.denyAppRemoval = true }
        let merged = server.merging(ours, base: base)
        #expect(merged.restrictions.denySiri && merged.restrictions.denyAppRemoval)
    }
}
