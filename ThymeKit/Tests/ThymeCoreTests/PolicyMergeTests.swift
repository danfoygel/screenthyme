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

    @Test func restrictionsMergeSettingBySetting() {
        let server = edited { $0.restrictions.denySiri = true }
        let ours = edited { $0.restrictions.denyAppRemoval = true }
        let merged = server.merging(ours, base: base)
        #expect(merged.restrictions.denySiri && merged.restrictions.denyAppRemoval)
    }
}
