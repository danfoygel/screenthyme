import Foundation
import Testing
@testable import ThymeCore

struct PolicyChangeTests {
    let kid = testKid.id
    let roblox = UUID(), youtube = UUID(), games = UUID()
    var names: [UUID: String] { [roblox: "Roblox", youtube: "YouTube", games: "Games"] }

    func describe(_ edit: PolicyEdit) -> (title: String, details: [String]) {
        edit.describe(calendar: utc) { names[$0] ?? "?" }
    }

    @Test func groupsAndScopedDowntimeAreDescribed() {
        let group = ItemGroup(name: "Fun", items: [roblox])
        let window = DowntimeWindow(name: "Homework", startMinute: 16 * 60, endMinute: 18 * 60)
        let old = Policy(kidID: kid, downtime: [window], groups: [group])
        var new = old
        new.groups[0].items.insert(youtube)
        new.downtime[0].items = [games]
        new.groups.append(ItemGroup(name: "School", items: []))
        let edits = PolicyEdit.between(old, new)
        #expect(edits.map { describe($0).title } == ["Changed Downtime \u{201C}Homework\u{201D}",
                                                     "Changed list \u{201C}Fun\u{201D}", "Added list \u{201C}School\u{201D}"])
        #expect(describe(edits[0]).details == ["Now only Games"])
        #expect(describe(edits[1]).details == ["Added YouTube"])
    }

    @Test func policyInForceAtATime() {
        let first = Policy(kidID: kid, blocked: [roblox])
        let current = Policy(kidID: kid, blocked: [games])
        let changes = [PolicyChange(kidID: kid, at: at(12, 0), by: "Dad", before: first, after: Policy(kidID: kid, blocked: [youtube])),
                       PolicyChange(kidID: kid, at: at(9, 0), by: "Mom", before: nil, after: first)]
        #expect(PolicyChange.policy(at: at(8, 0), changes: changes, current: current) == nil)
        #expect(PolicyChange.policy(at: at(10, 0), changes: changes, current: current) == first)
        #expect(PolicyChange.policy(at: at(11, 59), changes: changes, current: current) == first)
        #expect(PolicyChange.policy(at: at(12, 0), changes: changes, current: current) == current)
        #expect(PolicyChange.policy(at: at(8, 0), changes: [], current: current) == current)
    }

    @Test func unchangedPolicyHasNoEdits() {
        let policy = Policy(kidID: kid, downtime: [DowntimeWindow(name: "Bedtime", startMinute: 1290, endMinute: 420)],
                            blocked: [roblox])
        var later = policy
        later.updatedAt = later.updatedAt.addingTimeInterval(60)
        #expect(PolicyEdit.between(policy, later).isEmpty)
    }

    @Test func firstPolicyIsComparedWithAnEmptyOne() {
        let window = DowntimeWindow(name: "Bedtime", startMinute: 21 * 60 + 30, endMinute: 7 * 60)
        let change = PolicyChange(kidID: kid, at: dayStart, by: "Mom", before: nil,
                                  after: Policy(kidID: kid, downtime: [window], blocked: [roblox]))
        #expect(change.edits == [.downtimeAdded(window), .blocked(added: [roblox], removed: [])])
        #expect(describe(change.edits[0]).title == "Added Downtime \u{201C}Bedtime\u{201D}")
        #expect(describe(change.edits[0]).details == ["21:30–7:00, every day"])
        #expect(describe(change.edits[1]).details == ["Added Roblox"])
    }

    @Test func windowsAndLimitsMatchByID() {
        let window = DowntimeWindow(name: "School", startMinute: 8 * 60, endMinute: 15 * 60, weekdays: [2, 3])
        let limit = AppLimit(name: "Games", items: [games], minutes: 60)
        let old = Policy(kidID: kid, downtime: [window], limits: [limit])
        var new = old
        new.downtime[0].endMinute = 14 * 60
        new.downtime[0].name = "Classes"
        new.limits[0].minutes = 45
        new.limits[0].weekdayMinutes = [7: 120]
        new.limits[0].items = [games, roblox]
        let edits = PolicyEdit.between(old, new)
        #expect(edits.count == 2)
        #expect(describe(edits[0]).title == "Changed Downtime \u{201C}Classes\u{201D}")
        #expect(describe(edits[0]).details == ["Renamed from \u{201C}School\u{201D}",
                                              "8:00–15:00, Mon Tue → 8:00–14:00, Mon Tue"])
        #expect(describe(edits[1]).details == ["1 h 0 min → 45 min a day", "\(utc.weekdaySymbols[6]): same → 2 h 0 min", "Added Roblox"])
    }

    @Test func removalsComeBeforeAdditions() {
        let a = AppLimit(name: "A", items: [games], minutes: 30), b = AppLimit(name: "B", items: [youtube], minutes: 30)
        let edits = PolicyEdit.between(Policy(kidID: kid, limits: [a]), Policy(kidID: kid, limits: [b]))
        #expect(edits == [.limitRemoved(a), .limitAdded(b)])
    }

    @Test func enforcementAndListsAndRestrictions() {
        let old = Policy(kidID: kid, alwaysAllowed: [youtube])
        var new = Policy(kidID: kid, enabled: false, alwaysAllowed: [roblox, games])
        new.restrictions.denySiri = true
        new.restrictions.maximumAppRating = 300
        new.restrictions.webFilter = .allowedOnly(["pbskids.org"])
        let edits = PolicyEdit.between(old, new)
        #expect(edits == [
            .enforcement(on: false),
            .alwaysAllowed(added: [roblox, games], removed: [youtube]),
            .restriction(name: "Apps up to", from: "All", to: "12+"),
            .restriction(name: "Websites", from: "Unrestricted", to: "Allowed websites only"),
            .restriction(name: "Block Siri", from: "Off", to: "On"),
            .websites(list: "allowed websites", added: ["pbskids.org"], removed: []),
        ])
        #expect(describe(edits[1]).details == ["Added Games, Roblox", "Removed YouTube"])
        #expect(describe(edits[2]).title == "Apps up to: 12+")
    }

    @Test func roundTripsThroughJSON() throws {
        let change = PolicyChange(kidID: kid, at: dayStart, by: "Dad", before: Policy(kidID: kid, updatedAt: dayStart),
                                  after: Policy(kidID: kid, updatedAt: at(9, 30), blocked: [roblox]))
        let decoded = try JSONDecoder.thyme.decode(PolicyChange.self, from: JSONEncoder.thyme.encode(change))
        #expect(decoded == change)
    }

    // Saves made before schedules replaced rulesets: their policies hold Weekday, Weekend and Travel, and `Policy`
    // loads only Weekday's rules.

    let weekdayID = UUID(), weekendID = UUID(), travelID = UUID()

    func ruleSets(weekend limit: AppLimit, weekendBlocked: Set<UUID> = []) -> [LegacyRuleSet] {
        [LegacyRuleSet(id: weekdayID, name: "Weekday", weekdays: [2, 3, 4, 5, 6], blocked: [roblox]),
         LegacyRuleSet(id: weekendID, name: "Weekend", weekdays: [1, 7], limits: [limit], blocked: weekendBlocked),
         LegacyRuleSet(id: travelID, name: "Travel")]
    }

    /// A policy's payload as saved with `sets` (nil: saved before rulesets).
    func legacyPolicy(_ sets: [LegacyRuleSet]?, choice: LegacyRuleSetChoice? = nil) throws -> [String: Any] {
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(Policy(kidID: kid, blocked: [roblox])))
            as? [String: Any])
        if let sets { json["ruleSets"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(sets)) }
        if let choice { json["ruleSetChoice"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(choice)) }
        return json
    }

    func legacyChange(before: [String: Any], after: [String: Any]) throws -> PolicyChange {
        let change = PolicyChange(kidID: kid, at: dayStart, by: "Mom", before: Policy(kidID: kid), after: Policy(kidID: kid))
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(change)) as? [String: Any])
        (json["before"], json["after"]) = (before, after)
        return try JSONDecoder().decode(PolicyChange.self, from: JSONSerialization.data(withJSONObject: json))
    }

    @Test func anEditOnlyInWeekendShowsWithItsRuleset() throws {
        let limit = AppLimit(name: "All apps", items: [], allApps: true, minutes: 5)
        var off = limit
        (off.enabled, off.minutes) = (false, 0)
        let change = try legacyChange(before: legacyPolicy(ruleSets(weekend: limit)),
                                      after: legacyPolicy(ruleSets(weekend: off)))
        // As loaded, the two policies are the same: only the rulesets tell them apart.
        #expect(PolicyEdit.between(try #require(change.before), change.after).isEmpty)
        #expect(change.edits == [.inRuleSet("Weekend", .limitChanged(from: limit, to: off))])
        #expect(describe(change.edits[0]).title == "Weekend: Changed limit \u{201C}All apps\u{201D}")
        #expect(describe(change.edits[0]).details == ["Turned off", "5 min → 0 min a day"])
    }

    @Test func blockedInWeekendShowsThoughWeekdayBlocksItToo() throws {
        let limit = AppLimit(name: "Games", items: [games], minutes: 30)
        let change = try legacyChange(before: legacyPolicy(ruleSets(weekend: limit)),
                                      after: legacyPolicy(ruleSets(weekend: limit, weekendBlocked: [roblox])))
        #expect(change.edits == [.inRuleSet("Weekend", .blocked(added: [roblox], removed: []))])
        #expect(describe(change.edits[0]).title == "Weekend: Changed Blocked")
    }

    /// The parents' mirror saves changes again: the rulesets stay, under the change's own keys, and its policies
    /// never carry them.
    @Test func keptRulesetsSurviveSavingTheChangeAgain() throws {
        let limit = AppLimit(name: "Games", items: [games], minutes: 30)
        var longer = limit
        longer.minutes = 60
        let change = try legacyChange(before: legacyPolicy(ruleSets(weekend: limit)),
                                      after: legacyPolicy(ruleSets(weekend: longer)))
        let data = try JSONEncoder().encode(change)
        let again = try JSONDecoder().decode(PolicyChange.self, from: data)
        #expect(again == change)
        #expect(again.edits == [.inRuleSet("Weekend", .limitChanged(from: limit, to: longer))])
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let after = try #require(json["after"] as? [String: Any])
        #expect(after["ruleSets"] == nil)
        #expect(json["afterRuleSets"] != nil)
    }

    @Test func savesWithoutRulesetsKeepNone() throws {
        let change = PolicyChange(kidID: kid, at: dayStart, by: "Mom", before: Policy(kidID: kid),
                                  after: Policy(kidID: kid, blocked: [roblox]))
        let json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(change)) as? [String: Any])
        #expect(json["beforeRuleSets"] == nil && json["afterRuleSets"] == nil)
        let decoded = try JSONDecoder().decode(PolicyChange.self, from: JSONEncoder().encode(change))
        #expect(decoded.beforeRuleSets == nil && decoded.afterRuleSets == nil)
        #expect(decoded.edits == [.blocked(added: [roblox], removed: [])])
    }

    @Test func settingUpRulesetsAndChoosingOneAreShown() throws {
        let limit = AppLimit(name: "Games", items: [games], minutes: 30)
        let setUp = try legacyChange(before: legacyPolicy(nil), after: legacyPolicy(ruleSets(weekend: limit)))
        #expect(setUp.edits == [.ruleSetsSetUp(["Weekday", "Weekend", "Travel"])])
        #expect(describe(setUp.edits[0]) == ("Set up rulesets", ["Weekday, Weekend, Travel"]))

        let choice = LegacyRuleSetChoice(ruleSetID: travelID, name: "Travel", from: dayStart,
                                         until: dayStart.addingTimeInterval(86_400))
        let chosen = try legacyChange(before: legacyPolicy(ruleSets(weekend: limit)),
                                      after: legacyPolicy(ruleSets(weekend: limit), choice: choice))
        #expect(chosen.edits == [.ruleSetChosen(choice)])
        #expect(describe(chosen.edits[0]) == ("Switched to \u{201C}Travel\u{201D}", ["Today only"]))

        var sets = ruleSets(weekend: limit)
        sets[1].weekdays = [6, 7, 1]
        let moved = try legacyChange(before: legacyPolicy(ruleSets(weekend: limit)), after: legacyPolicy(sets))
        #expect(describe(try #require(moved.edits.first)) == ("Changed ruleset \u{201C}Weekend\u{201D}",
                                                              ["Sat Sun → Fri Sat Sun"]))
    }

    /// A ruleset saved before each had its own limit warnings has the policy's.
    @Test func warningsSavedBeforeRulesetsHadTheirOwnAreThePolicys() throws {
        var before = try legacyPolicy([LegacyRuleSet(id: weekdayID, name: "Weekday")])
        before["limitWarningPercents"] = [50]
        var sets = try #require(before["ruleSets"] as? [[String: Any]])
        sets[0]["limitWarningPercents"] = nil
        before["ruleSets"] = sets
        let after = try legacyPolicy([LegacyRuleSet(id: weekdayID, name: "Weekday", limitWarningPercents: [50, 90])])
        let change = try legacyChange(before: before, after: after)
        #expect(change.edits == [.inRuleSet("Weekday", .limitWarnings(from: [50], to: [50, 90]))])
    }
}
