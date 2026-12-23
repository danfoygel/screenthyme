import Foundation

/// A kid's phone's last fetch of the family's places from Wife360 (PLAN.md §19, "Places from Wife360"), sent in its
/// heartbeat (`Heartbeat.wife360Fetch`) so parents learn when the phone isn't getting them (`HealthIssue.noWife360Places`)
/// and why.
public struct Wife360FetchReport: Codable, Sendable, Hashable {
    /// When the phone last asked Wife360's container.
    public var at: Date
    /// What came of it, as the Places screens say it: "21 places", "not in a Wife360 family", "failed: CKError 9".
    public var outcome: String
    public var worked: Bool
    /// Since when the phone has had none of Wife360's places: no fetch has worked yet, or the last that did found none.
    /// Nil while it has some.
    public var withoutPlacesSince: Date?

    public init(at: Date, outcome: String, worked: Bool, withoutPlacesSince: Date?) {
        self.at = at
        self.outcome = outcome
        self.worked = worked
        self.withoutPlacesSince = withoutPlacesSince
    }

    /// The report after an attempt at `at`. `places`: how many of Wife360's places the phone has after it (a failed
    /// fetch keeps the last ones), nil if none ever came.
    public static func after(_ previous: Wife360FetchReport?, at: Date, outcome: String, worked: Bool,
                             places: Int?) -> Wife360FetchReport {
        let without = (places ?? 0) > 0 ? nil : (previous?.withoutPlacesSince ?? at)
        return Wife360FetchReport(at: at, outcome: outcome, worked: worked, withoutPlacesSince: without)
    }
}
