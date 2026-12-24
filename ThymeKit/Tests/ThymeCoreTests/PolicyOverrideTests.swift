import Foundation
import Testing
@testable import ThymeCore

/// A favorite family policy applied to a kid in place of the schedule (PLAN.md "Overrides"). `at(0, 0)` is Saturday
/// 14 November 2026, in UTC.
struct PolicyOverrideTests {
    let homework = FamilyPolicy(name: "Homework", settings: ["Games": .prohibited], isFavorite: true)
    let school = FamilyPolicy(name: "School", utilization: Utilization(percent: 50))
    let swimming = ScheduleMode(name: "Swimming", times: [ModeTime(startMinute: 15 * 60, endMinute: 17 * 60)],
                                policy: UUID())

    func override(_ end: Date?, policy: FamilyPolicy? = nil, start: Date = at(14, 0)) -> PolicyOverride {
        let policy = policy ?? homework
        return PolicyOverride(policy: policy.id, name: policy.name, start: start, end: end, by: "Parent")
    }

    @Test func anOverrideTakesThePlaceOfEveryModeAndDefault() {
        var schedule = Schedule(modes: [swimming], defaultPolicy: school.id)
        schedule.override = override(at(16, 0))
        let during = schedule.now(at: at(15, 30), location: nil, places: [], calendar: utc)
        #expect(during.policy == homework.id)
        #expect(during.name == "Homework")
        #expect(during.inEffect == nil)
        #expect(during.override?.policy == homework.id)
        // Its end is the next change, whatever the schedule does before then.
        #expect(schedule.nextChange(after: at(15, 30), now: during, calendar: utc) == at(16, 0))
        // After it, the schedule again.
        let after = schedule.now(at: at(16, 0), location: nil, places: [], calendar: utc)
        #expect(after.name == "Swimming")
        #expect(after.override == nil)
        let evening = schedule.now(at: at(18, 0), location: nil, places: [], calendar: utc)
        #expect(evening.policy == school.id)
    }

    @Test func anIndefiniteOverrideHasNoNextChange() {
        let schedule = Schedule(modes: [swimming], override: override(nil))
        let now = schedule.now(at: at(15, 30), location: nil, places: [], calendar: utc)
        #expect(now.policy == homework.id)
        #expect(schedule.nextChange(after: at(15, 30), now: now, calendar: utc) == nil)
        // Days later, still.
        #expect(schedule.now(at: at(24 * 5, 0), location: nil, places: [], calendar: utc).policy == homework.id)
    }

    @Test func anOverrideIsInEffectUntilItsEnd() {
        let schedule = Schedule(override: override(at(16, 0)))
        #expect(schedule.override(at: at(15, 0)) != nil)
        #expect(schedule.override(at: at(16, 0)) == nil)
        #expect(Schedule().override(at: at(15, 0)) == nil)
        // The kid's phone keeps the override's policy, as it does the modes'.
        #expect(schedule.familyPolicyIDs == [homework.id])
    }

    @Test func aPhoneWhoseClockIsBehindStillEnforcesIt() {
        let schedule = Schedule(override: override(at(16, 0), start: at(14, 0)))
        #expect(schedule.now(at: at(13, 59, 50), location: nil, places: [], calendar: utc).policy == homework.id)
    }

    @Test func theOverridesPolicyIsEnforced() {
        let policies = [homework.id: homework, school.id: school]
        let now = Schedule(defaultPolicy: school.id, override: override(at(16, 0)))
            .now(at: at(15, 0), location: nil, places: [], calendar: utc)
        #expect(now.prohibited(policies: policies) == ["Games"])
        #expect(now.utilization(policies: policies) == nil)
    }

    @Test func aDeletedOrMissingPolicyLeavesTheKidOnTheSchedule() {
        let schedule = Schedule(modes: [swimming], defaultPolicy: school.id, override: override(nil))
        let policies = [homework.id: homework, school.id: school]
        func now(_ policies: [UUID: FamilyPolicy], at date: Date = at(18, 0)) -> ModeNow {
            schedule.now(at: date, location: nil, places: [], policies: policies, calendar: utc)
        }
        #expect(now(policies).policy == homework.id)
        #expect(schedule.override(at: at(18, 0), policies: policies) != nil)
        // Deleted: Default's policy, not none.
        let deleted = [homework.id: homework.deleted(at: at(17, 0)), school.id: school]
        #expect(now(deleted).override == nil)
        #expect(now(deleted).familyPolicy(policies: deleted)?.id == school.id)
        #expect(schedule.override(at: at(18, 0), policies: deleted) == nil)
        // Not on this phone yet: the mode in effect.
        let during = now([school.id: school], at: at(16, 0))
        #expect(during.name == "Swimming")
        #expect(schedule.nextChange(after: at(16, 0), now: during, calendar: utc) == at(17, 0))
    }

    @Test func lengthsEnd() {
        #expect(PolicyOverride.Length.minutes(120).end(from: at(14, 0), calendar: utc) == at(16, 0))
        // A time of day today, or tomorrow once it's passed.
        #expect(PolicyOverride.Length.until(minuteOfDay: 20 * 60).end(from: at(14, 0), calendar: utc) == at(20, 0))
        #expect(PolicyOverride.Length.until(minuteOfDay: 8 * 60).end(from: at(14, 0), calendar: utc) == at(32, 0))
        #expect(PolicyOverride.Length.until(minuteOfDay: 14 * 60).end(from: at(14, 0), calendar: utc) == at(38, 0))
        #expect(PolicyOverride.Length.indefinitely.end(from: at(14, 0), calendar: utc) == nil)
        #expect(PolicyOverride.Length.minutesText(90) == "1 h 30 min")
        #expect(PolicyOverride.Length.minutesText(120) == "2 h")
        #expect(PolicyOverride.Length.minutesText(30) == "30 min")
    }

    @Test func untilText() {
        #expect(override(at(20, 0)).untilText(now: at(14, 0), calendar: utc) == "until 20:00")
        #expect(override(at(33, 30)).untilText(now: at(14, 0), calendar: utc) == "until Sun 9:30")
        #expect(override(nil).untilText(now: at(14, 0), calendar: utc) == "until a parent ends it")
    }

    @Test func anOldScheduleLoadsWithoutOne() throws {
        let json = #"{"modes":[],"defaultPolicy":null}"#
        let schedule = try JSONDecoder().decode(Schedule.self, from: Data(json.utf8))
        #expect(schedule.override == nil)
        let round = try JSONDecoder().decode(Schedule.self, from: JSONEncoder().encode(Schedule(override: override(nil))))
        #expect(round.override == override(nil))
    }

    @Test func anotherParentsSaveKeepsTheOverride() {
        let kid = UUID()
        let base = Policy(kidID: kid)
        // One parent applies an override; the other, from the same copy, changes Default's policy.
        var applied = base
        applied.schedule.override = override(at(16, 0))
        var other = base
        other.schedule.defaultPolicy = school.id
        let merged = applied.merging(other, base: base)
        #expect(merged.schedule.override == override(at(16, 0)))
        #expect(merged.schedule.defaultPolicy == school.id)
        // Ending it on top of the other's save ends it.
        var ended = applied
        ended.schedule.override = nil
        #expect(merged.merging(ended, base: applied).schedule.override == nil)
    }

    @Test func theChangeHistoryNamesIt() {
        let kid = UUID()
        let names = [homework.id: "Homework", school.id: "School"]
        func describe(_ old: PolicyOverride?, _ new: PolicyOverride?) -> (title: String, details: [String])? {
            var before = Policy(kidID: kid)
            before.schedule.override = old
            var after = before
            after.schedule.override = new
            return PolicyEdit.between(before, after).first?.describe(calendar: utc) { names[$0] ?? "?" }
        }
        let applied = describe(nil, override(at(16, 0)))
        #expect(applied?.title == "Applied \u{201C}Homework\u{201D} in place of the schedule")
        #expect(applied?.details == ["Until 16:00"])
        let changed = describe(override(at(16, 0)), override(nil))
        #expect(changed?.title == "Changed when \u{201C}Homework\u{201D} ends")
        #expect(changed?.details == ["Until 16:00 → until a parent ends it"])
        let replaced = describe(override(at(16, 0)), override(at(18, 0), policy: school, start: at(15, 0)))
        #expect(replaced?.title == "Applied \u{201C}School\u{201D} in place of the schedule")
        #expect(replaced?.details == ["Until 18:00", "Instead of \u{201C}Homework\u{201D}"])
        // The same policy the next day, after the first ended: applied anew, not a change of its end.
        let again = describe(override(at(16, 0)), override(at(44, 0), start: at(38, 0)))
        #expect(again?.title == "Applied \u{201C}Homework\u{201D} in place of the schedule")
        #expect(again?.details == ["Until 20:00"])
        let ended = describe(override(at(16, 0)), nil)
        #expect(ended?.title == "Ended \u{201C}Homework\u{201D}")
        #expect(describe(nil, nil) == nil)
    }

    @Test func favoritesMergeAndList() {
        let base = FamilyPolicy(name: "Homework", updatedAt: at(9, 0))
        let ours = base.setting(favorite: true, at: at(9, 1))
        let server = base.setting(utilization: Utilization(percent: 50), at: at(9, 2))
        let saved = FamilyPolicy.toSave(ours, base: base, server: server, now: at(9, 5))
        #expect(saved.isFavorite)
        #expect(saved.utilization == Utilization(percent: 50))
        let policies = FamilyPolicies([homework.id: homework, school.id: school])
        #expect(policies.favorites.map(\.name) == ["Homework"])
        // Saved before favorites: not one.
        let json = #"{"id":"\#(UUID().uuidString)","name":"Old","updatedAt":0}"#
        #expect(try! JSONDecoder().decode(FamilyPolicy.self, from: Data(json.utf8)).isFavorite == false)
    }

    @Test func colorSavesAndLoads() throws {
        let purple = homework.setting(color: .purple, at: at(9, 1))
        #expect(purple.updatedAt == at(9, 1))
        #expect(try JSONDecoder().decode(FamilyPolicy.self, from: JSONEncoder().encode(purple)) == purple)
        #expect(purple.setting(color: nil, at: at(9, 2)).color == nil)
        // Saved before colors: none. One a later build added, or not a name at all: none, and the rest still loads.
        for color in ["", #","color":"chartreuse""#, #","color":7"#, #","color":null"#] {
            let json = #"{"id":"\#(UUID().uuidString)","name":"Old","isFavorite":true,"updatedAt":0\#(color)}"#
            let policy = try JSONDecoder().decode(FamilyPolicy.self, from: Data(json.utf8))
            #expect(policy.color == nil)
            #expect(policy.isFavorite)
        }
    }

    @Test func colorMerges() {
        let base = FamilyPolicy(name: "Homework", isFavorite: true, color: .red, updatedAt: at(9, 0))
        let renamed = base.renamed("Study", at: at(9, 2))!
        // Ours changed it, or took it off: kept with the other phone's edit.
        let ours = FamilyPolicy.toSave(base.setting(color: .teal, at: at(9, 1)), base: base, server: renamed, now: at(9, 5))
        #expect(ours.color == .teal)
        #expect(ours.name == "Study")
        #expect(FamilyPolicy.toSave(base.setting(color: nil, at: at(9, 1)), base: base, server: renamed,
                                    now: at(9, 5)).color == nil)
        // Theirs did and ours didn't: theirs stays.
        let theirs = base.setting(color: .blue, at: at(9, 1))
        #expect(FamilyPolicy.toSave(renamed, base: base, server: theirs, now: at(9, 5)).color == .blue)
        // Both did: the later save wins.
        #expect(FamilyPolicy.toSave(base.setting(color: .pink, at: at(9, 3)), base: base, server: theirs,
                                    now: at(9, 5)).color == .pink)
    }
}
