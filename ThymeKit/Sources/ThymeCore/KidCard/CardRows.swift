/// How many rows a kid's card shows of the apps used lately and of the limits beside the all-apps one (PLAN.md "The Kids
/// screen"). A card is at least half the screen, so it shows the most of them that fit there.
public struct CardRows: Sendable, Hashable {
    public var apps: Int
    public var limits: Int
    /// The apps left out, as a "+N more" line below the others; 0 for no line.
    public var moreApps = 0
    public var moreLimits = 0

    /// What a card shows of each when there's no room for more, and grows past half the screen for if it must.
    static let least = 3
    static let mostApps = 6

    /// The ways to fill a card, the most rows first, for the first one that fits. The last is what a card shows however
    /// little room there is: up to three of each, without the lines that count the rest.
    public static func choices(apps: Int, limits: Int) -> [CardRows] {
        let most = min(apps, mostApps)
        var rows = CardRows(apps: min(apps, least), limits: min(limits, least))
        var choices = [rows]
        func add() {
            rows.moreApps = apps - rows.apps
            rows.moreLimits = limits - rows.limits
            if rows != choices.last { choices.append(rows) }
        }
        add()
        // One row more at a time, of whichever shows fewer.
        while rows.apps < most || rows.limits < limits {
            if rows.apps < most, rows.apps <= rows.limits || rows.limits == limits { rows.apps += 1 } else { rows.limits += 1 }
            add()
        }
        return choices.reversed()
    }
}
