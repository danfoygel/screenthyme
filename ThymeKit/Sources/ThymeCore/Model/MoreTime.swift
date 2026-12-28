import Foundation

/// How much more time a kid asks for and a parent gives (PLAN.md §15.4): any of `steps` minutes, or nil for the rest of
/// today (until Downtime ends, for Downtime).
public enum MoreTime {
    /// What the stepper offers, in minutes.
    public static let steps = [5, 10, 15, 20, 30, 45, 60, 90, 120, 180, 240]

    /// The step after `minutes` (`up`) or before it; past either end it stays at that end.
    public static func step(_ minutes: Int, up: Bool) -> Int {
        up ? steps.first { $0 > minutes } ?? steps.last! : steps.last { $0 < minutes } ?? steps.first!
    }

    /// "20 more minutes", "1 more hour", "1 h 30 min more", "the rest of today".
    public static func describe(minutes: Int?) -> String {
        guard let minutes else { return "the rest of today" }
        let (hours, rest) = minutes.quotientAndRemainder(dividingBy: 60)
        switch (hours, rest) {
        case (0, 1): return "1 more minute"
        case (0, _): return "\(minutes) more minutes"
        case (1, 0): return "1 more hour"
        case (_, 0): return "\(hours) more hours"
        default: return "\(hours) h \(rest) min more"
        }
    }

    /// How long something lasts: "1 minute", "30 minutes", "1 hour", "2 hours", "1 h 30 min".
    public static func length(minutes: Int) -> String {
        let (hours, rest) = minutes.quotientAndRemainder(dividingBy: 60)
        switch (hours, rest) {
        case (0, 1): return "1 minute"
        case (0, _): return "\(minutes) minutes"
        case (1, 0): return "1 hour"
        case (_, 0): return "\(hours) hours"
        default: return "\(hours) h \(rest) min"
        }
    }

    /// The same, short: "15 min", "1 h", "1 h 30 min".
    public static func short(minutes: Int) -> String {
        let (hours, rest) = minutes.quotientAndRemainder(dividingBy: 60)
        if hours == 0 { return "\(rest) min" }
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }

    /// A request in one line, for the kid's page: "Leo wants 15 min of Twitch", "Leo wants Twitch until Downtime ends".
    /// - Parameter item: the name of what's asked for; nil for a whole limit or the whole phone.
    public static func title(of request: TimeRequest, kid: String, item: String?) -> String {
        if request.reason == .alwaysAllow { return "\(kid) wants \(item ?? "an app") Always Allowed" }
        if let minutes = request.minutes {
            return "\(kid) wants " + (item.map { "\(short(minutes: minutes)) of \($0)" } ?? describe(minutes: minutes))
        }
        let rest = restPhrase(for: request.reason)
        return "\(kid) wants \(item ?? "more time") " + (rest.hasPrefix("until") ? rest : "for \(rest)")
    }

    /// A parent's change of a running approval's length (PLAN.md §15.12): "Dad changed it to 45 minutes", "Dad changed
    /// it to last until Downtime ends". Nil when it wasn't changed.
    public static func changeTitle(of grant: TimeGrant) -> String? {
        guard let changed = grant.changed else { return nil }
        guard let minutes = grant.minutes else { return "\(changed.by) changed it to last \(restPhrase(for: grant.reason))" }
        return "\(changed.by) changed it to \(length(minutes: minutes))"
    }

    /// The choice that has no amount: Downtime, breaks and the policy in effect end on their own.
    public static func restLabel(for reason: BlockReason) -> String {
        if case .downtime = reason { return "Until Downtime ends" }
        if reason == .breakTime { return "Until the break ends" }
        if case .prohibited = reason { return "Until the scheduled policy ends" }
        return "The rest of today"
    }

    /// `restLabel` within a sentence: "the rest of today", "until Downtime ends".
    public static func restPhrase(for reason: BlockReason) -> String {
        let label = restLabel(for: reason)
        return label.prefix(1).lowercased() + label.dropFirst()
    }

    /// What was asked and what the parent answered: "Asked for 1 more hour · Mom gave 30 more minutes", then any change
    /// of its length or end ("· Dad changed it to 45 minutes").
    /// A request with no answer says whether it's still waiting, or expired at the end of its day (`TimeRequest.State`).
    public static func outcome(of request: TimeRequest, answer: TimeGrant?, now: Date,
                               calendar: Calendar = .current) -> String {
        let expired = request.state(answer: answer, now: now, calendar: calendar) == .expired
        if request.reason == .alwaysAllow {
            guard let answer else { return expired ? "Expired, not answered" : "Not answered yet" }
            return answer.approved ? "\(answer.by) said yes" : "\(answer.by) said no"
        }
        let asked = "Asked for \(describe(minutes: request.minutes))"
        guard let answer else { return asked + (expired ? " · expired, not answered" : " · not answered yet") }
        let after = (changeTitle(of: answer).map { " · \($0)" } ?? "")
            + (answer.endedBy.map { " · \($0) ended it early" } ?? "")
        if answer.isSelfApproved { return asked + " · self-approved, no parent answered" + after }
        guard answer.approved else { return asked + " · \(answer.by) said no" }
        return (answer.givenMinutes == request.minutes ? asked + " · \(answer.by) said yes"
            : asked + " · \(answer.by) gave \(describe(minutes: answer.givenMinutes))") + after
    }
}

extension TimeRequest {
    /// Where a request stands. One no one answered by the end of its day has expired: it's not declined, and an
    /// answer would change nothing, since the kid's phone fetches answers only to today's requests
    /// (`KidSync.openRequests`) and drops the rest at midnight. Nothing is saved when it expires, so no parent's
    /// phone has to be open at midnight.
    public enum State: Sendable, Hashable {
        case open, answered, expired
    }

    public func state(answer: TimeGrant?, now: Date, calendar: Calendar = .current) -> State {
        if answer != nil { return .answered }
        return DayKey(at, calendar: calendar) < DayKey(now, calendar: calendar) ? .expired : .open
    }

    /// The request `alert` was sent with: the kid's phone writes both at the same moment, for the same item.
    public static func sent(with alert: AlertRecord, from requests: some Sequence<TimeRequest>) -> TimeRequest? {
        guard alert.ruleID == nil else { return nil }
        return requests.first {
            $0.kidID == alert.kidID && $0.itemID == alert.itemID && abs($0.at.timeIntervalSince(alert.at)) < 1
        }
    }
}
