import Foundation
import Testing
@testable import ThymeCore

/// The one-line summaries on a parent's Settings: a ruleset's rules, and each family phone's health.
struct SettingsSummaryTests {
    let bedtime = DowntimeWindow(name: "Bedtime", startMinute: 21 * 60, endMinute: 7 * 60)
    let games = AppLimit(name: "Games", items: [UUID()], minutes: 60)
    let relative: (Date) -> String = { date in "\(Int(at(12, 0).timeIntervalSince(date) / 60)) min ago" }
    let now = at(12, 0)

    // MARK: Rulesets

    @Test func aRulesetWithNoRulesSaysSo() {
        #expect(PolicyRuleSet(name: "Weekday").summary == "No rules")
    }

    @Test func aRulesetCountsEachKindSingularOrPlural() {
        let one = PolicyRuleSet(name: "Weekday", downtime: [bedtime], limits: [games], blocked: [UUID()],
                                limitWarningPercents: [50])
        // Blocked is the kid's, in every ruleset: not a ruleset's rule.
        #expect(one.summary == "1 Downtime · 1 limit · 1 warning")
        let more = PolicyRuleSet(name: "Weekday", downtime: [bedtime, bedtime], limits: [games, games],
                                 blocked: [UUID(), UUID()], limitWarningPercents: [50, 90])
        #expect(more.summary == "2 Downtime · 2 limits · 2 warnings")
    }

    @Test func breaksShowLast() {
        #expect(PolicyRuleSet(name: "Weekday", limits: [games], breaks: BreakRule()).summary == "1 limit · breaks")
        #expect(PolicyRuleSet(name: "Weekday", breaks: BreakRule()).summary == "breaks")
    }

    @Test func aPolicyNamesTheRulesetInEffect() {
        let policy = Policy(kidID: UUID(), downtime: [bedtime]).withDefaultRuleSets()
        // 2026-11-14 is a Saturday: Weekend, a copy of the same rules.
        #expect(policy.ruleSetSummary(on: at(12, 0), calendar: utc) == "Weekend: 1 Downtime")
    }

    @Test func aPolicyFromBeforeRulesetsUsesItsOwnRules() {
        let policy = Policy(kidID: UUID(), limits: [games])
        #expect(policy.ruleSetSummary(on: at(12, 0), calendar: utc) == "1 limit")
    }

    @Test func aPolicyTurnedOffIsNotEnforced() {
        let policy = Policy(kidID: UUID(), enabled: false, downtime: [bedtime]).withDefaultRuleSets()
        #expect(policy.ruleSetSummary(on: at(12, 0), calendar: utc) == "Not enforced")
    }

    // MARK: Kids' phones

    @Test func aKidNeverSeenIsAWarning() {
        let badge = HealthBadge.kid(issues: [.neverReported], lastSeen: nil, battery: nil, now: now, relative: relative)
        #expect(badge == HealthBadge(isWarning: true, caption: "Never seen"))
    }

    @Test func aHealthyKidIsAllGood() {
        let badge = HealthBadge.kid(issues: [], lastSeen: at(11, 58), battery: BatteryReading(level: 0.64, at: at(11, 58)),
                                    now: now, relative: relative)
        #expect(badge == HealthBadge(isWarning: false, caption: "All good · seen 2 min ago · battery 64%"))
    }

    @Test func issuesWarnWithTheFirstOnesText() {
        let one = HealthBadge.kid(issues: [.dataAccessLost], lastSeen: at(11, 58), battery: nil, now: now,
                                  relative: relative)
        #expect(one.isWarning)
        #expect(one.caption == "No usage data access: was Screen Time set up in Settings? · seen 2 min ago")
        let two = HealthBadge.kid(issues: [.notAuthorized(status: "denied"), .backlog(60)], lastSeen: at(11, 58),
                                  battery: nil, now: now, relative: relative)
        #expect(two.caption == "2 problems: Screen Time access is denied, … · seen 2 min ago")
    }

    @Test func aLowBatteryShowsInTheCaption() {
        let badge = HealthBadge.kid(issues: [], lastSeen: at(11, 50), battery: BatteryReading(level: 0.15, at: at(11, 50)),
                                    now: now, relative: relative)
        #expect(badge == HealthBadge(isWarning: true, caption: "Battery low · seen 10 min ago · battery 15%"))
    }

    @Test func anOldBatteryReadingIsLeftOut() {
        let badge = HealthBadge.kid(issues: [], lastSeen: at(11, 58), battery: BatteryReading(level: 0.1, at: at(8, 0)),
                                    now: now, relative: relative)
        #expect(badge == HealthBadge(isWarning: false, caption: "All good · seen 2 min ago"))
    }

    // MARK: Parents' phones

    func phone(at date: Date = at(11, 55), synced: Date? = at(11, 54), battery: Double? = 0.8, pending: Int = 0,
               notifications: PermissionState? = .allowed) -> ParentPhone {
        ParentPhone(id: UUID(), name: "Mom", deviceModel: "iPhone18,3", appVersion: "0.1.0", at: date,
                    batteryLevel: battery, lastSyncAt: synced, pendingSaves: pending, notifications: notifications)
    }

    @Test func aHealthyParentPhoneIsAllGood() {
        let badge = HealthBadge.parent(phone(), now: now, relative: relative)
        #expect(badge == HealthBadge(isWarning: false, caption: "All good · seen 5 min ago · battery 80%"))
    }

    @Test func thisPhoneLeavesOutWhenItWasSeen() {
        let badge = HealthBadge.parent(phone(at: now, synced: at(11, 59), pending: 1), isThisPhone: true, now: now,
                                       relative: relative)
        #expect(badge.caption == "All good · synced 1 min ago · 1 change waiting · battery 80%")
    }

    @Test func aParentPhoneNotSeenForADayIsAWarning() {
        let badge = HealthBadge.parent(phone(at: now.addingTimeInterval(-25 * 3600), synced: now.addingTimeInterval(-25 * 3600)),
                                       now: now, relative: relative)
        #expect(badge.isWarning)
        #expect(badge.caption == "Last seen 1500 min ago")
    }

    @Test func aParentPhoneBehindOnSyncIsAWarning() {
        // Another phone saves only after a fetch that worked: when it saved is when it synced.
        // It refreshes only when iOS lets it, so a couple of hours is normal; half a day isn't.
        #expect(!HealthBadge.parent(phone(at: at(10, 0), synced: at(10, 0)), now: now, relative: relative).isWarning)
        let old = now.addingTimeInterval(-13 * 3600)
        let badge = HealthBadge.parent(phone(at: old, synced: old, pending: 3), now: now, relative: relative)
        #expect(badge == HealthBadge(isWarning: true, caption: "Last synced 780 min ago · 3 changes waiting · battery 80%"))
        let mine = HealthBadge.parent(phone(at: now, synced: at(10, 0)), isThisPhone: true, now: now, relative: relative)
        #expect(mine.caption == "Last synced 120 min ago · battery 80%")
        #expect(HealthBadge.parent(phone(at: now, synced: nil), isThisPhone: true, now: now, relative: relative)
            .caption.hasPrefix("Never synced"))
    }

    @Test func notificationsOffAndALowBatteryAreProblems() {
        let badge = HealthBadge.parent(phone(battery: 0.1, notifications: .denied), now: now, relative: relative)
        #expect(badge.caption == "2 problems: Notifications are off, … · seen 5 min ago · battery 10%")
    }

    // MARK: Saving a parent phone's status

    @Test func aStatusIsSavedOnChangeOrAfterTenMinutes() {
        let saved = phone(at: at(11, 0), synced: at(11, 0), battery: 0.83)
        var next = saved
        next.at = at(11, 5)
        next.lastSyncAt = at(11, 5)
        #expect(!next.needsSave(after: saved))
        #expect(next.needsSave(after: nil))
        var waiting = next
        waiting.pendingSaves = 1
        #expect(waiting.needsSave(after: saved))
        var drained = next
        drained.batteryLevel = 0.81
        #expect(!drained.needsSave(after: saved))
        drained.batteryLevel = 0.79
        #expect(drained.needsSave(after: saved))
        next.at = at(11, 10)
        #expect(next.needsSave(after: saved))
    }

    @Test func otherPhonesLeaveOutThisOneAndOldOnes() {
        let mine = phone(), old = phone(at: now.addingTimeInterval(-15 * 24 * 3600))
        var dad = phone()
        dad.name = "Dad"
        #expect(ParentPhone.others([mine, old, dad], thisPhone: mine.id, now: now).map(\.id) == [dad.id])
    }

    @Test func aStatusDecodesWithoutItsOptionalFields() throws {
        let json = #"{"id":"6A1F0A3C-1E5B-4E7A-9D1A-2C1B3F4E5D6A","at":"2026-11-14T12:00:00Z"}"#
        let decoded = try JSONDecoder.thyme.decode(ParentPhone.self, from: Data(json.utf8))
        #expect(decoded.displayName == "A parent")
        #expect(decoded.nearbyKids.isEmpty)
        #expect(decoded.pendingSaves == 0)
        let original = phone()
        #expect(try JSONDecoder.thyme.decode(ParentPhone.self, from: JSONEncoder.thyme.encode(original)) == original)
    }
}
