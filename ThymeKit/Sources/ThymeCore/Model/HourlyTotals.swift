import Foundation

/// Apple's per-hour totals as the kid's `Sampler` keeps them between fetches: hour start (seconds since 1970, as a
/// string) → item key ("app:<bundle id>" / "web:<domain>") → seconds.
public enum HourlyTotals {
    public typealias Hours = [String: [String: Double]]

    /// What to keep after a fetch of the same day: for each hour and item, the higher of what was kept and what Apple
    /// gives now, and what was kept for hours and items Apple left out.
    ///
    /// Apple's hourly data can drop an hour it has already counted and bring it back later. Kept as fetched, the
    /// day's count (which limits are enforced by) falls by that hour until it's back, so a limit blocks late; and
    /// when it's back, the whole hour reads as new use, a sample counting it again. Kept at its highest, neither
    /// happens. The cost: an hour Apple lowers because it had over-counted stays at its higher value.
    public static func keepingHighest(_ fetched: Hours, over kept: Hours?) -> Hours {
        guard let kept else { return fetched }
        return kept.merging(fetched) { old, new in old.merging(new, uniquingKeysWith: max) }
    }
}
