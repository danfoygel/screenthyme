import Foundation
import Testing
@testable import ThymeCore

/// The Hidden category (PLAN.md §15.14): its apps and websites count nowhere, not in category totals, limits or the
/// day's total.
struct HiddenCategoryTests {
    let kid = testKid.id
    let games = TrackedItem(kidID: testKid.id, kind: .category, identifier: "Games", firstSeen: dayStart)
    let other = TrackedItem(kidID: testKid.id, kind: .category, identifier: "Other", firstSeen: dayStart)
    let roblox = TrackedItem(kidID: testKid.id, kind: .app, identifier: "com.roblox.robloxmobile", category: "Games",
                             firstSeen: dayStart)
    let chess = TrackedItem(kidID: testKid.id, kind: .app, identifier: "com.chess.iphone", category: "Games",
                            firstSeen: dayStart)
    let ads = TrackedItem(kidID: testKid.id, kind: .domain, identifier: "ads.example.com", category: "Other",
                          firstSeen: dayStart)
    let news = TrackedItem(kidID: testKid.id, kind: .domain, identifier: "news.example.com", category: "Other",
                           firstSeen: dayStart)

    var items: [UUID: TrackedItem] {
        Dictionary(uniqueKeysWithValues: [games, other, roblox, chess, ads, news].map { ($0.id, $0) })
    }

    var gamesID: UUID { Policy.categoryGroupID(kid: kid, category: "Games") }
    var otherID: UUID { Policy.categoryGroupID(kid: kid, category: "Other") }
    var hiddenID: UUID { Policy.categoryGroupID(kid: kid, category: CustomCategories.hiddenKey) }

    /// Categories set up, with `hidden` moved to Hidden, as a parent's phone saves it.
    func policy(hiding hidden: [TrackedItem], limits: [AppLimit] = []) -> Policy {
        var moves = FamilyCategoryMoves()
        for item in hidden { moves.move(item, to: CustomCategories.hiddenKey) }
        var policy = Policy(kidID: kid).withCustomCategories(items: items)
            .withFamilyCategories(FamilyCategories(policies: [])).withFamilyMoves(moves, items: items)
        policy.limits = limits
        return policy
    }

    func day(total: Int, _ use: [UUID: Double]) -> DayTimeline {
        DayTimeline(inUse: [], coverage: [], runs: [], blocks: [],
                    items: use.mapValues { ItemUsage(seconds: $0, firstAt: at(9, 0), lastAt: at(10, 0)) },
                    totalMinutes: total, preTrackingMinutes: 0, suspectFires: 0, lastTotalFireAt: nil,
                    clockMinutes: total)
    }

    @Test func categoryTotalsLeaveHiddenOut() {
        let policy = policy(hiding: [roblox, ads])
        let categorized = CustomCategories(policy: policy, items: items).categorizing(items)
        let usage = [roblox.id: 600.0, chess.id: 300, ads.id: 120, news.id: 60]
        let categories = CategoryUsage.build(usage, items: categorized)
        #expect(categories.map(\.name) == ["Games", "Other"])
        #expect(categories.map(\.seconds) == [300, 60])
    }

    /// Limits on a hidden item's Apple category, on Hidden itself, on the item itself and on all apps count none of it.
    @Test func limitsLeaveHiddenOut() {
        let onGames = AppLimit(name: "Games", items: [gamesID], minutes: 60)
        let onOther = AppLimit(name: "Other", items: [otherID], minutes: 60)
        let onHidden = AppLimit(name: "Hidden", items: [hiddenID], minutes: 60)
        let onRoblox = AppLimit(name: "Roblox", items: [roblox.id], minutes: 60)
        let allApps = AppLimit(name: "All", items: [], allApps: true, minutes: 120)
        let usage: [UUID: Double] = [roblox.id: 50 * 60, chess.id: 20 * 60, ads.id: 30 * 60, news.id: 10 * 60]
        func used(_ policy: Policy) -> [UUID: Int] {
            EnforcementPlanner.plan(policy: policy, items: items, usage: usage, state: EnforcementDayState(day: testDay),
                                    now: at(12, 0), calendar: utc).used
        }
        let limits = [onGames, onOther, onHidden, onRoblox, allApps]
        let counting = used(policy(hiding: [], limits: limits))
        #expect(counting[onGames.id] == 70 && counting[onOther.id] == 40 && counting[onRoblox.id] == 50)
        #expect(counting[onHidden.id] == 0 && counting[allApps.id] == 70)

        let hiding = used(policy(hiding: [roblox, ads], limits: limits))
        #expect(hiding[onGames.id] == 20 && hiding[onOther.id] == 10)
        #expect(hiding[onHidden.id] == 0 && hiding[onRoblox.id] == 0)
        #expect(hiding[allApps.id] == 20)
    }

    /// iOS's threshold event for a limit counts a hidden app's real use, so a limit that names one (itself or through
    /// Hidden) gets none: an event fired at the budget doesn't end it, our own count does.
    @Test func limitEventsDontEndLimitsOnHiddenApps() {
        let pair = AppLimit(name: "Pair", items: [roblox.id, chess.id], minutes: 60)
        let onHidden = AppLimit(name: "Hidden", items: [hiddenID], minutes: 60)
        let usage: [UUID: Double] = [roblox.id: 60 * 60, chess.id: 5 * 60]
        var state = EnforcementDayState(day: testDay)
        state.limitFires = [pair.id: 60, onHidden.id: 60]
        func exhausted(_ policy: Policy) -> Set<UUID> {
            EnforcementPlanner.plan(policy: policy, items: items, usage: usage, state: state, now: at(12, 0),
                                    calendar: utc).exhaustedLimits
        }
        #expect(exhausted(policy(hiding: [], limits: [pair])) == [pair.id])
        let hiding = policy(hiding: [roblox], limits: [pair, onHidden])
        #expect(exhausted(hiding).isEmpty)
        let resolved = hiding.resolved(items: items)
        #expect(resolved.limits.allSatisfy { EnforcementPlanner.eventMiscounts($0, policy: resolved, items: items) })
        #expect(hiding.hidesAnything && !policy(hiding: []).hidesAnything)
    }

    /// Hidden apps leave the day's total and the phone's in-use time, as Uncounted ones do. A hidden website isn't taken
    /// off: its time is inside other apps, and websites aren't in the total anyway.
    @Test func dayTotalLeavesHiddenAppsOut() {
        let use: [UUID: Double] = [roblox.id: 40 * 60, chess.id: 20 * 60, ads.id: 15 * 60]
        let none = DayTotal(day(total: 65, use), items: items, policy: policy(hiding: []))
        #expect(none.appMinutes == 60 && none.inUseMinutes == 65 && none.hiddenMinutes == 0 && none.minutes == 65)

        let hiding = DayTotal(day(total: 65, use), items: items, policy: policy(hiding: [roblox, ads]))
        #expect(hiding.hiddenMinutes == 40 && hiding.uncountedMinutes == 0)
        #expect(hiding.appMinutes == 20 && hiding.inUseMinutes == 25 && hiding.minutes == 25)
    }

    /// An app both Uncounted and hidden is left out once.
    @Test func uncountedAndHiddenIsLeftOutOnce() {
        var policy = policy(hiding: [roblox])
        policy.alwaysAllowed = [roblox.id]
        policy.uncounted = [roblox.id]
        let total = DayTotal(day(total: 65, [roblox.id: 40 * 60.0, chess.id: 20 * 60]), items: items, policy: policy)
        #expect(total.uncountedMinutes + total.hiddenMinutes == 40)
        #expect(total.inUseMinutes == 25 && total.appMinutes == 20)
    }

    /// The kid phone's phone-wide threshold alert counts the day as `DayTotal` does: without hidden apps.
    @Test func phoneWideThresholdLeavesHiddenAppsOut() {
        let rule = Rule(kidID: kid, condition: .dailyThreshold(itemID: nil, minutes: 120))
        let wake = WakeObservation(at: at(18, 0), totalMinute: 130, itemSeconds: [roblox.id: 30 * 60, chess.id: 100 * 60])
        var state = MonitorDayState(day: testDay)
        let counting = RuleEngine(kidID: kid, kidName: "Emma", items: items, policy: policy(hiding: []).resolved(items: items),
                                  calendar: utc)
        #expect(counting.process(wake, state: &state, rules: [rule]).count == 1)

        let engine = RuleEngine(kidID: kid, kidName: "Emma", items: items,
                                policy: policy(hiding: [roblox]).resolved(items: items), calendar: utc)
        state = MonitorDayState(day: testDay)
        #expect(engine.process(wake, state: &state, rules: [rule]).isEmpty)
    }
}
