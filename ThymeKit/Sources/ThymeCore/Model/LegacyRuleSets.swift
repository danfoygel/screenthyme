import Foundation

/// The rulesets (Weekday, Weekend, Travel) of a policy saved before schedules replaced them, for the change history
/// only. `Policy` loads such a policy with one ruleset's rules (`Policy.init(from:)`), so an edit made only in
/// another ruleset left the history nothing to show. `PolicyChange` keeps what its `before` and `after` held here,
/// with its own keys, so the parents' mirror keeps them after it saves the change again; `Policy` never holds them, so
/// no policy saved from now on carries them back to the kids' phones.
public struct LegacyRuleSets: Codable, Sendable, Hashable {
    public var ruleSets: [LegacyRuleSet]
    /// A ruleset a parent chose for some days.
    public var choice: LegacyRuleSetChoice?

    public init(ruleSets: [LegacyRuleSet], choice: LegacyRuleSetChoice? = nil) {
        self.ruleSets = ruleSets
        self.choice = choice
    }

    /// What a policy's payload held of rulesets: nil for one saved without them.
    struct InPolicy: Decodable {
        var value: LegacyRuleSets?

        private enum CodingKeys: String, CodingKey { case ruleSets, ruleSetChoice, limitWarningPercents, breaks }

        /// The policy's own limit warnings and breaks stand for a ruleset's saved before each had its own, as they did
        /// when rulesets were loaded.
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let sets = try container.decodeIfPresent([LegacyRuleSet.Saved].self, forKey: .ruleSets) ?? []
            guard !sets.isEmpty else { return }
            let percents = try container.decodeIfPresent([Int].self, forKey: .limitWarningPercents) ?? []
            let breaks = try container.decodeIfPresent(BreakRule.self, forKey: .breaks) ?? BreakRule(enabled: false)
            value = LegacyRuleSets(
                ruleSets: sets.map {
                    LegacyRuleSet(id: $0.id, name: $0.name, weekdays: $0.weekdays ?? [], downtime: $0.downtime ?? [],
                                  limits: $0.limits ?? [], blocked: $0.blocked ?? [],
                                  limitWarningPercents: $0.limitWarningPercents ?? percents, breaks: $0.breaks ?? breaks)
                },
                choice: try container.decodeIfPresent(LegacyRuleSetChoice.self, forKey: .ruleSetChoice))
        }
    }
}

/// One ruleset's rules, as a policy saved before schedules held them.
public struct LegacyRuleSet: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var name: String
    /// Calendar numbering, 1 = Sunday; empty: only when a parent chose it.
    public var weekdays: Set<Int>
    public var downtime: [DowntimeWindow]
    public var limits: [AppLimit]
    public var blocked: Set<UUID>
    public var limitWarningPercents: [Int]
    public var breaks: BreakRule

    public init(id: UUID = UUID(), name: String, weekdays: Set<Int> = [], downtime: [DowntimeWindow] = [],
                limits: [AppLimit] = [], blocked: Set<UUID> = [], limitWarningPercents: [Int] = [],
                breaks: BreakRule = BreakRule(enabled: false)) {
        self.id = id
        self.name = name
        self.weekdays = weekdays
        self.downtime = downtime
        self.limits = limits
        self.blocked = blocked
        self.limitWarningPercents = limitWarningPercents
        self.breaks = breaks
    }

    /// As saved: rulesets saved before a field existed lack it.
    struct Saved: Decodable {
        var id: UUID
        var name: String
        var weekdays: Set<Int>?
        var downtime: [DowntimeWindow]?
        var limits: [AppLimit]?
        var blocked: Set<UUID>?
        var limitWarningPercents: [Int]?
        var breaks: BreakRule?
    }

    /// "Mon–Fri", "Sat Sun", "Every day" or "Only when chosen".
    public func days(calendar: Calendar = .current) -> String {
        if weekdays.isEmpty { return "Only when chosen" }
        if weekdays.count == 7 { return "Every day" }
        if weekdays == [2, 3, 4, 5, 6] {
            return "\(calendar.shortWeekdaySymbols[1])–\(calendar.shortWeekdaySymbols[5])"
        }
        // Monday first, as a week reads.
        return weekdays.sorted { ($0 + 5) % 7 < ($1 + 5) % 7 }.map { calendar.shortWeekdaySymbols[$0 - 1] }
            .joined(separator: " ")
    }
}

/// A ruleset a parent chose for some days, as a policy saved before schedules held it.
public struct LegacyRuleSetChoice: Codable, Sendable, Hashable {
    public var ruleSetID: UUID
    /// The ruleset's name when it was chosen.
    public var name: String
    /// The midnight starting the day it was chosen.
    public var from: Date
    /// The midnight it ends, after the last day.
    public var until: Date

    public init(ruleSetID: UUID, name: String, from: Date, until: Date) {
        self.ruleSetID = ruleSetID
        self.name = name
        self.from = from
        self.until = until
    }

    /// "Today only" or "Through Saturday, December 19".
    public func span(calendar: Calendar = .current) -> String {
        let last = calendar.date(byAdding: .day, value: -1, to: until)!
        if last == from { return "Today only" }
        let format = DateFormatter()
        format.calendar = calendar
        format.timeZone = calendar.timeZone
        format.setLocalizedDateFormatFromTemplate("EEEEdMMMM")
        return "Through \(format.string(from: last))"
    }
}
