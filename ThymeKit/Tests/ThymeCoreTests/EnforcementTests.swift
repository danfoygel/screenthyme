import Foundation
import Testing
@testable import ThymeCore

struct EnforcementTests {
    let kid = testKid.id
    let instagram = TrackedItem(kidID: testKid.id, kind: .app, identifier: "com.burbn.instagram", category: "Social",
                                firstSeen: dayStart)
    let snapchat = TrackedItem(kidID: testKid.id, kind: .app, identifier: "com.toyopagroup.picaboo", category: "Social",
                               firstSeen: dayStart)
    let messages = TrackedItem(kidID: testKid.id, kind: .app, identifier: "com.apple.MobileSMS", category: "Social",
                               firstSeen: dayStart)
    let social = TrackedItem(kidID: testKid.id, kind: .category, identifier: "Social", firstSeen: dayStart)
    var items: [UUID: TrackedItem] { Dictionary(uniqueKeysWithValues: [instagram, snapchat, messages, social].map { ($0.id, $0) }) }

    func plan(_ policy: Policy, usage: [UUID: Double] = [:], state: EnforcementDayState? = nil, at date: Date,
              ending: Set<UUID> = []) -> EnforcementPlan {
        EnforcementPlanner.plan(policy: policy, items: items, usage: usage, state: state ?? EnforcementDayState(day: testDay),
                                now: date, endingWindows: ending, calendar: utc)
    }

    @Test func downtimeWrapsMidnightOnTheStartingWeekday() {
        // Nov 14, 2026 is a Saturday (7). A Friday-night window covers Saturday 1:00, a Saturday-night one doesn't.
        let friday = DowntimeWindow(name: "Bedtime", startMinute: 21 * 60 + 30, endMinute: 7 * 60, weekdays: [6])
        #expect(plan(Policy(kidID: kid, downtime: [friday]), at: at(1, 0)).downtime?.windowID == friday.id)
        let saturday = DowntimeWindow(name: "Bedtime", startMinute: 21 * 60 + 30, endMinute: 7 * 60, weekdays: [7])
        #expect(plan(Policy(kidID: kid, downtime: [saturday]), at: at(1, 0)).downtime == nil)
        #expect(plan(Policy(kidID: kid, downtime: [saturday]), at: at(22, 0)).downtime?.interval.end == at(31, 0))
    }

    @Test func endingWindowIsOffEvenIfCalledEarly() {
        let window = DowntimeWindow(name: "School", startMinute: 8 * 60, endMinute: 15 * 60)
        let policy = Policy(kidID: kid, downtime: [window])
        #expect(plan(policy, at: at(14, 59, 59)).downtime != nil)
        #expect(plan(policy, at: at(14, 59, 59), ending: [window.id]).downtime == nil)
    }

    @Test func alwaysAllowedIsExemptFromDowntimeAndLimits() {
        let limit = AppLimit(name: "Social", items: [social.id], minutes: 30)
        let policy = Policy(kidID: kid, downtime: [DowntimeWindow(name: "Night", startMinute: 0, endMinute: 6 * 60)],
                            alwaysAllowed: [messages.id], limits: [limit])
        let usage = [instagram.id: 20 * 60.0, messages.id: 50 * 60.0]
        let night = plan(policy, usage: usage, at: at(1, 0))
        #expect(night.downtimeExceptions == [messages.id])
        // Messages' 50 minutes don't count against Social; Instagram's 20 don't exhaust 30.
        #expect(night.used[limit.id] == 20)
        #expect(night.exhaustedLimits.isEmpty)
    }

    @Test func categoryLimitCountsItsAppsOnce() {
        let limit = AppLimit(name: "Social", items: [social.id, instagram.id], minutes: 30)
        let usage = [instagram.id: 20 * 60.0, snapchat.id: 11 * 60.0]
        let result = plan(Policy(kidID: kid, limits: [limit]), usage: usage, at: at(12, 0))
        #expect(result.used[limit.id] == 31)
        #expect(result.exhaustedLimits == [limit.id])
        #expect(result.limitedItems == [social.id, instagram.id])
    }

    /// Limits and Always Allowed name scanned items, which count through their matches (`TokenMatching`).
    @Test func scannedCategoriesCountThroughTheirMatch() {
        var scannedSocial = TrackedItem(kidID: kid, kind: .category, identifier: TrackedItem.scannedPrefix + "s",
                                        firstSeen: dayStart)
        var scannedInstagram = TrackedItem(kidID: kid, kind: .app, identifier: TrackedItem.scannedPrefix + "i",
                                           firstSeen: dayStart)
        var scannedMessages = TrackedItem(kidID: kid, kind: .app, identifier: TrackedItem.scannedPrefix + "m",
                                          firstSeen: dayStart)
        let unmatched = TrackedItem(kidID: kid, kind: .category, identifier: TrackedItem.scannedPrefix + "u",
                                    firstSeen: dayStart)
        scannedSocial.match = social.id
        scannedInstagram.match = instagram.id
        scannedMessages.match = messages.id
        let all = items.merging([scannedSocial, scannedInstagram, scannedMessages, unmatched].map { ($0.id, $0) }) { a, _ in a }
        // As `UsageSnapshot` gives it: matched scanned items repeat their match's use.
        let usage = [instagram.id: 20 * 60.0, snapchat.id: 11 * 60.0, messages.id: 50 * 60.0,
                     scannedInstagram.id: 20 * 60.0, scannedMessages.id: 50 * 60.0]

        #expect(EnforcementPlanner.categoryNames([scannedSocial.id, unmatched.id], items: all)
            == ["Social", unmatched.identifier])
        // Instagram once, though both the category and its scanned app are targets; Messages is allowed.
        #expect(EnforcementPlanner.seconds(of: [scannedSocial.id, scannedInstagram.id], items: all, usage: usage,
                                           excluding: [scannedMessages.id]) == 31 * 60)
        #expect(EnforcementPlanner.seconds(of: [unmatched.id], items: all, usage: usage) == 0)
        // An allowed scanned category leaves its apps out of all use.
        #expect(EnforcementPlanner.totalSeconds(items: all, usage: usage, excluding: [scannedSocial.id]) == 0)
    }

    /// A 0-minute limit (on its own, or for one weekday) blocks from the start of the day, with no use at all.
    @Test func zeroMinuteLimitIsUsedUpWithNoUse() {
        let limit = AppLimit(name: "Instagram", items: [instagram.id], minutes: 0)
        let result = plan(Policy(kidID: kid, limits: [limit]), at: at(0, 1))
        #expect(result.budgets[limit.id] == 0)
        #expect(result.exhaustedLimits == [limit.id])
        #expect(result.limitedItems == [instagram.id])
        // Nov 14, 2026 is a Saturday (7): 0 minutes on Saturdays only.
        let weekend = AppLimit(name: "Instagram", items: [instagram.id], minutes: 30, weekdayMinutes: [7: 0])
        #expect(plan(Policy(kidID: kid, limits: [weekend]), at: at(9, 0)).exhaustedLimits == [weekend.id])
        let weekdays = AppLimit(name: "Instagram", items: [instagram.id], minutes: 30, weekdayMinutes: [2: 0])
        #expect(plan(Policy(kidID: kid, limits: [weekdays]), at: at(9, 0)).exhaustedLimits.isEmpty)
    }

    @Test func limitFireExhaustsBeforeAppleDataCatchesUp() {
        let limit = AppLimit(name: "Instagram", items: [instagram.id], minutes: 30)
        var state = EnforcementDayState(day: testDay)
        state.limitFires[limit.id] = 30
        let result = plan(Policy(kidID: kid, limits: [limit]), usage: [instagram.id: 29 * 60.0], state: state, at: at(12, 0))
        #expect(result.exhaustedLimits == [limit.id])
    }

    /// iOS's event for a category limit counts the category's Always Allowed apps, so it can't end that limit.
    @Test func limitFireIsIgnoredWhenItsCategoryHoldsAnAlwaysAllowedApp() {
        let limit = AppLimit(name: "Social", items: [social.id], minutes: 30)
        var state = EnforcementDayState(day: testDay)
        state.limitFires[limit.id] = 30
        let policy = Policy(kidID: kid, alwaysAllowed: [messages.id], limits: [limit])
        #expect(EnforcementPlanner.eventCountsAlwaysAllowed(limit, items: items, alwaysAllowed: [messages.id]))
        let early = plan(policy, usage: [instagram.id: 20 * 60.0, messages.id: 10 * 60.0], state: state, at: at(12, 0))
        #expect(early.exhaustedLimits.isEmpty)
        let used = plan(policy, usage: [instagram.id: 30 * 60.0, messages.id: 10 * 60.0], state: state, at: at(12, 0))
        #expect(used.exhaustedLimits == [limit.id])
    }

    @Test func limitFireCountsWhenNoAlwaysAllowedAppIsInItsCategories() {
        let socialLimit = AppLimit(name: "Social", items: [social.id], minutes: 30)
        let apps = AppLimit(name: "Apps", items: [instagram.id, messages.id], minutes: 30)
        // Always Allowed apps named directly are left out of the event's apps.
        #expect(!EnforcementPlanner.eventCountsAlwaysAllowed(apps, items: items, alwaysAllowed: [messages.id]))
        #expect(!EnforcementPlanner.eventCountsAlwaysAllowed(socialLimit, items: items, alwaysAllowed: []))
        var scannedMessages = TrackedItem(kidID: kid, kind: .app, identifier: TrackedItem.scannedPrefix + "m",
                                          firstSeen: dayStart)
        scannedMessages.match = messages.id
        let all = items.merging([(scannedMessages.id, scannedMessages)]) { a, _ in a }
        // A scanned app finds its category through its match.
        #expect(EnforcementPlanner.eventCountsAlwaysAllowed(socialLimit, items: all, alwaysAllowed: [scannedMessages.id]))
    }

    /// An app in the limit made Always Allowed after the limit fired: the old fire no longer uses the limit up.
    @Test func limitFireIsIgnoredWhenAnAppInTheLimitBecomesAlwaysAllowed() {
        let limit = AppLimit(name: "Apps", items: [instagram.id, messages.id], minutes: 30)
        var state = EnforcementDayState(day: testDay)
        state.limitFires[limit.id] = 30
        let policy = Policy(kidID: kid, alwaysAllowed: [messages.id], limits: [limit])
        #expect(EnforcementPlanner.eventMiscounts(limit, policy: policy, items: items))
        let early = plan(policy, usage: [instagram.id: 20 * 60.0, messages.id: 10 * 60.0], state: state, at: at(12, 0))
        #expect(early.exhaustedLimits.isEmpty)
        let used = plan(policy, usage: [instagram.id: 30 * 60.0, messages.id: 10 * 60.0], state: state, at: at(12, 0))
        #expect(used.exhaustedLimits == [limit.id])
        // Without it Always Allowed, the event counts as before.
        let plain = Policy(kidID: kid, limits: [limit])
        #expect(!EnforcementPlanner.eventMiscounts(limit, policy: plain, items: items))
        #expect(plan(plain, usage: [instagram.id: 20 * 60.0], state: state, at: at(12, 0)).exhaustedLimits == [limit.id])
    }

    func applied(_ reason: BlockReason, _ item: UUID?, minutes: Int?, approved: Bool = true, at date: Date,
                 baseline: Double = 0) -> AppliedGrant {
        let request = TimeRequest(kidID: kid, itemID: item, reason: reason, minutes: minutes, at: date)
        return AppliedGrant(grant: TimeGrant(request: request, approved: approved, minutes: minutes, at: date, by: "Parent"),
                            appliedAt: date, baselineSeconds: baseline)
    }

    @Test func selfApprovedMinutesCountOnlyWhatTheKidGave() {
        let limit = UUID()
        func grant(_ minutes: Int?, selfApproved: Bool = true) -> TimeGrant {
            let request = TimeRequest(kidID: kid, itemID: nil, reason: .limit(limit), minutes: minutes, at: at(12, 0))
            return TimeGrant(request: request, approved: true, minutes: minutes, at: at(12, 0), by: "Kid",
                             selfApproval: selfApproved ? "no parent" : nil)
        }
        func selfMinutes(_ grants: [TimeGrant]) -> Int? { EnforcementPlanner.selfApprovedMinutes(for: limit, grants: grants) }
        // Unchanged; a parent's grant isn't counted.
        #expect(selfMinutes([grant(15), grant(30, selfApproved: false)]) == 15)
        // Lengthened by a parent: only the kid's 15 stay the kid's.
        #expect(selfMinutes([grant(15).changing(to: 120, at: at(12, 5), by: "Mom")]) == 15)
        // Shortened by a parent.
        #expect(selfMinutes([grant(60).changing(to: 20, at: at(12, 5), by: "Mom")]) == 20)
        // Changed to the rest of the day: the kid gave 15.
        #expect(selfMinutes([grant(15).changing(to: nil, at: at(12, 5), by: "Mom")]) == 15)
        // The kid gave the rest of the day, and a parent cut it to 30.
        #expect(selfMinutes([grant(nil).changing(to: 30, at: at(12, 5), by: "Mom")]) == 30)
        // The kid gave the rest of the day and it stands.
        #expect(selfMinutes([grant(nil)]) == nil)
        // Ended early: only the clock it ran counts (12:00 to 12:10).
        #expect(selfMinutes([grant(30).ending(at: at(12, 10), by: "Mom")]) == 10)
    }

    @Test func limitGrantsWithoutAnAppRaiseTheBudget() {
        let limit = AppLimit(name: "All apps", items: [], allApps: true, minutes: 30, weekdayMinutes: [7: 60])
        var state = EnforcementDayState(day: testDay)
        state.grants = [applied(.limit(limit.id), nil, minutes: 15, at: at(12, 1))]
        let result = plan(Policy(kidID: kid, limits: [limit]), usage: [instagram.id: 61 * 60.0], state: state, at: at(12, 2))
        #expect(result.budgets[limit.id] == 75)  // Saturday's 60 + 15
        #expect(result.exhaustedLimits.isEmpty)
        // A declined request changes nothing.
        state.grants = [applied(.limit(limit.id), nil, minutes: nil, approved: false, at: at(12, 1))]
        #expect(plan(Policy(kidID: kid, limits: [limit]), usage: [instagram.id: 61 * 60.0], state: state, at: at(12, 2))
            .allAppsLimited)
    }

    /// Time given once the limit ran out counts from the use then: 50 of 30 minutes used, 15 more is up to 65.
    @Test func limitGrantAfterTheLimitRanOutCountsFromTheUseThen() {
        let limit = AppLimit(name: "All apps", items: [], allApps: true, minutes: 30)
        let policy = Policy(kidID: kid, limits: [limit])
        var state = EnforcementDayState(day: testDay)
        state.grants = [applied(.limit(limit.id), nil, minutes: 15, at: at(12, 0), baseline: 50 * 60)]
        let given = plan(policy, usage: [instagram.id: 50 * 60.0], state: state, at: at(12, 1))
        #expect(given.budgets[limit.id] == 65)
        #expect(given.exhaustedLimits.isEmpty && !given.allAppsLimited)
        #expect(!plan(policy, usage: [instagram.id: 64 * 60.0], state: state, at: at(12, 20)).allAppsLimited)
        #expect(plan(policy, usage: [instagram.id: 65 * 60.0], state: state, at: at(12, 20)).allAppsLimited)
        // A second grant once that ran out counts from its own use.
        state.grants.append(applied(.limit(limit.id), nil, minutes: 10, at: at(13, 0), baseline: 80 * 60))
        #expect(plan(policy, usage: [instagram.id: 80 * 60.0], state: state, at: at(13, 1)).budgets[limit.id] == 90)
        // A limit with its own apps counts the same way.
        let own = AppLimit(name: "Instagram", items: [instagram.id], minutes: 30)
        state.grants = [applied(.limit(own.id), nil, minutes: 15, at: at(12, 0), baseline: 50 * 60)]
        #expect(plan(Policy(kidID: kid, limits: [own]), usage: [instagram.id: 50 * 60.0], state: state, at: at(12, 1))
            .budgets[own.id] == 65)
    }

    @Test func limitGrantsBeforeTheLimitRanOutAddToIt() {
        let limit = AppLimit(name: "All apps", items: [], allApps: true, minutes: 30)
        let minutes: [AppliedGrant] = [applied(.limit(limit.id), nil, minutes: 15, at: at(12, 0), baseline: 10 * 60),
                                       applied(.limit(limit.id), nil, minutes: 10, at: at(12, 5), baseline: 20 * 60)]
        #expect(EnforcementPlanner.budget(for: limit.id, minutes: 30, grants: minutes) == 55)
        // In the order applied, whatever order they're stored in.
        let late = [applied(.limit(limit.id), nil, minutes: 10, at: at(13, 0), baseline: 60 * 60),
                    applied(.limit(limit.id), nil, minutes: 15, at: at(12, 0), baseline: 10 * 60)]
        #expect(EnforcementPlanner.budget(for: limit.id, minutes: 30, grants: late) == 70)
        // Grants for an app, declined ones and the rest of the day.
        let other = [applied(.limit(limit.id), instagram.id, minutes: 15, at: at(12, 0), baseline: 40 * 60),
                     applied(.limit(limit.id), nil, minutes: nil, approved: false, at: at(12, 0), baseline: 40 * 60)]
        #expect(EnforcementPlanner.budget(for: limit.id, minutes: 30, grants: other) == 30)
        #expect(EnforcementPlanner.budget(for: limit.id, minutes: 5,
                                          grants: other + [applied(.limit(limit.id), nil, minutes: nil, at: at(12, 0))]) == nil)
        // Ended early: the minutes it ran, from its baseline.
        var ended = applied(.limit(limit.id), nil, minutes: 30, at: at(12, 0), baseline: 50 * 60)
        ended.grant = ended.grant.ending(at: at(12, 10), by: "Parent B")
        #expect(EnforcementPlanner.budget(for: limit.id, minutes: 30, grants: [ended]) == 60)
    }

    @Test func limitGrantBaselineIsTheLimitsUse() {
        let allApps = AppLimit(name: "All apps", items: [], allApps: true, minutes: 30)
        let socialLimit = AppLimit(name: "Social", items: [instagram.id], minutes: 30)
        let policy = Policy(kidID: kid, alwaysAllowed: [messages.id], limits: [allApps, socialLimit])
        let usage = [instagram.id: 40 * 60.0, snapchat.id: 10 * 60.0, messages.id: 30 * 60.0]
        func grant(_ reason: BlockReason, _ item: UUID?) -> TimeGrant {
            applied(reason, item, minutes: 15, at: at(12, 0)).grant
        }
        #expect(EnforcementPlanner.baseline(for: grant(.limit(allApps.id), nil), policy: policy, items: items, usage: usage)
            == 50 * 60)
        #expect(EnforcementPlanner.baseline(for: grant(.limit(socialLimit.id), nil), policy: policy, items: items,
                                            usage: usage) == 40 * 60)
        #expect(EnforcementPlanner.baseline(for: grant(.limit(allApps.id), snapchat.id), policy: policy, items: items,
                                            usage: usage) == 10 * 60)
        #expect(EnforcementPlanner.baseline(for: grant(.limit(UUID()), nil), policy: policy, items: items, usage: usage) == 0)
    }

    /// Grants applied before limits had a baseline have 0: they add to the limit, as they did.
    @Test func limitGrantsAppliedWithoutABaselineAddToTheLimit() {
        let limit = AppLimit(name: "All apps", items: [], allApps: true, minutes: 30)
        var state = EnforcementDayState(day: testDay)
        state.grants = [applied(.limit(limit.id), nil, minutes: 15, at: at(12, 0))]
        let result = plan(Policy(kidID: kid, limits: [limit]), usage: [instagram.id: 50 * 60.0], state: state, at: at(12, 1))
        #expect(result.budgets[limit.id] == 45 && result.allAppsLimited)
    }

    /// Time asked from one app lets only that app through, for its minutes of use; the limit stays used up.
    @Test func limitGrantForAnAppLetsOnlyThatAppThrough() {
        let limit = AppLimit(name: "All apps", items: [], allApps: true, minutes: 60)
        let policy = Policy(kidID: kid, limits: [limit])
        var state = EnforcementDayState(day: testDay)
        state.grants = [applied(.limit(limit.id), instagram.id, minutes: 60, at: at(12, 0), baseline: 40 * 60)]
        var usage = [instagram.id: 40 * 60.0, snapchat.id: 25 * 60.0]
        let given = plan(policy, usage: usage, state: state, at: at(12, 1))
        #expect(given.budgets[limit.id] == 60)
        #expect(given.allAppsLimited)
        #expect(given.limitPasses == [limit.id: [instagram.id]])
        #expect(given.limitExceptions == [instagram.id])
        // Instagram's use still counts; its hour runs out after an hour of its own use.
        usage[instagram.id] = 99 * 60.0
        #expect(plan(policy, usage: usage, state: state, at: at(13, 0)).used[limit.id] == 124)
        #expect(plan(policy, usage: usage, state: state, at: at(13, 0)).limitExceptions == [instagram.id])
        usage[instagram.id] = 100 * 60.0
        let over = plan(policy, usage: usage, state: state, at: at(13, 1))
        #expect(over.limitPasses.isEmpty && over.limitExceptions.isEmpty)
    }

    @Test func limitGrantForAnAppStaysBlockedByOtherUsedUpLimits() {
        let allApps = AppLimit(name: "All apps", items: [], allApps: true, minutes: 60)
        let socialLimit = AppLimit(name: "Social", items: [social.id], minutes: 30)
        let instagramLimit = AppLimit(name: "Instagram", items: [instagram.id], minutes: 30)
        let usage = [instagram.id: 40 * 60.0, snapchat.id: 25 * 60.0]
        var state = EnforcementDayState(day: testDay)
        state.grants = [applied(.limit(instagramLimit.id), instagram.id, minutes: 15, at: at(12, 0), baseline: 40 * 60)]
        // Only its own limit: Instagram comes off that limit's shields.
        let alone = plan(Policy(kidID: kid, limits: [instagramLimit]), usage: usage, state: state, at: at(12, 1))
        #expect(alone.exhaustedLimits == [instagramLimit.id])
        #expect(alone.limitedItems.isEmpty)
        #expect(alone.limitExceptions == [instagram.id])
        // Social (its category) and All apps are used up too, and didn't give it time: it stays blocked.
        let all = Policy(kidID: kid, limits: [allApps, socialLimit, instagramLimit])
        let blocked = plan(all, usage: usage, state: state, at: at(12, 1))
        #expect(blocked.limitPasses == [instagramLimit.id: [instagram.id]])
        #expect(blocked.limitedItems == [social.id])
        #expect(blocked.limitExceptions.isEmpty)
        // Once each of them gives it time, it gets through.
        state.grants += [applied(.limit(allApps.id), instagram.id, minutes: 15, at: at(12, 0), baseline: 40 * 60),
                         applied(.limit(socialLimit.id), instagram.id, minutes: 15, at: at(12, 0), baseline: 40 * 60)]
        #expect(plan(all, usage: usage, state: state, at: at(12, 1)).limitExceptions == [instagram.id])
    }

    @Test func extraMinutesAddUpApprovedGrantsForTheLimit() {
        let limit = UUID()
        func grant(_ reason: BlockReason, approved: Bool = true, _ minutes: Int?) -> TimeGrant {
            TimeGrant(request: TimeRequest(kidID: kid, itemID: nil, reason: reason, minutes: minutes, at: at(12, 0)),
                      approved: approved, minutes: minutes, at: at(12, 1), by: "Parent")
        }
        #expect(EnforcementPlanner.extraMinutes(for: limit, grants: []) == 0)
        let grants = [grant(.limit(limit), 15), grant(.limit(limit), 60), grant(.limit(UUID()), 30),
                      grant(.limit(limit), approved: false, nil), grant(.downtime(UUID()), nil)]
        #expect(EnforcementPlanner.extraMinutes(for: limit, grants: grants) == 75)
        // The rest of the day.
        #expect(EnforcementPlanner.extraMinutes(for: limit, grants: grants + [grant(.limit(limit), nil)]) == nil)
    }

    @Test func endedGrantsLetNothingThroughFromTheirEnd() {
        let window = DowntimeWindow(name: "Night", startMinute: 20 * 60, endMinute: 23 * 60)
        let policy = Policy(kidID: kid, downtime: [window], blocked: [snapchat.id])
        let request = TimeRequest(kidID: kid, itemID: nil, reason: .downtime(window.id), minutes: nil, at: at(21, 0))
        let grant = TimeGrant(request: request, approved: true, minutes: nil, at: at(21, 1), by: "Parent")
        var state = EnforcementDayState(day: testDay)
        state.grants = [AppliedGrant(grant: grant.ending(at: at(21, 30), by: "Parent B"), appliedAt: at(21, 1),
                                     windowStart: at(20, 0)),
                        applied(.blocked, snapchat.id, minutes: 60, at: at(21, 1))]
        state.grants[1].grant = state.grants[1].grant.ending(at: at(21, 30), by: "Parent B")
        // Until the window ends, or for an hour, but ended at 21:30.
        let before = plan(policy, state: state, at: at(21, 29))
        #expect(before.downtime == nil && before.blockedItems.isEmpty)
        let after = plan(policy, state: state, at: at(21, 30))
        #expect(after.downtime?.windowID == window.id && after.blockedItems == [snapchat.id])
    }

    @Test func endedLimitGrantsAddOnlyTheMinutesTheyRan() {
        let limit = UUID()
        func grant(_ minutes: Int?, endedAfter ran: Double) -> TimeGrant {
            TimeGrant(request: TimeRequest(kidID: kid, itemID: nil, reason: .limit(limit), minutes: minutes, at: at(12, 0)),
                      approved: true, minutes: minutes, at: at(12, 0), by: "Parent")
                .ending(at: at(12, 0).addingTimeInterval(ran * 60), by: "Parent B")
        }
        #expect(EnforcementPlanner.extraMinutes(for: limit, grants: [grant(30, endedAfter: 10)]) == 10)
        #expect(EnforcementPlanner.extraMinutes(for: limit, grants: [grant(30, endedAfter: 9.5)]) == 10)
        #expect(EnforcementPlanner.extraMinutes(for: limit, grants: [grant(30, endedAfter: 45)]) == 30)
        // The rest of the day, ended: what it ran, no longer unlimited.
        #expect(EnforcementPlanner.extraMinutes(for: limit, grants: [grant(nil, endedAfter: 20)]) == 20)
    }

    @Test func onlyApprovalsThatMayStillRunCanBeEnded() {
        let request = TimeRequest(kidID: kid, itemID: nil, reason: .limit(UUID()), minutes: 30, at: at(12, 0))
        let grant = TimeGrant(request: request, approved: true, minutes: 30, at: at(12, 0), by: "Parent")
        #expect(grant.mightBeRunning(at: at(12, 29), calendar: utc))
        #expect(!grant.mightBeRunning(at: at(12, 30), calendar: utc))
        #expect(!grant.ending(at: at(12, 10), by: "Parent").mightBeRunning(at: at(12, 11), calendar: utc))
        let rest = TimeGrant(request: request, approved: true, minutes: nil, at: at(12, 0), by: "Parent")
        #expect(rest.mightBeRunning(at: at(23, 0), calendar: utc))
        #expect(!rest.mightBeRunning(at: at(12, 0).addingTimeInterval(86_400), calendar: utc))
        #expect(!TimeGrant(request: request, approved: false, minutes: nil, at: at(12, 0), by: "Parent")
            .mightBeRunning(at: at(12, 1), calendar: utc))
        let ended = grant.ending(at: at(12, 10), by: "Parent B")
        #expect(ended.isEnded(at: at(12, 10)) && !ended.isEnded(at: at(12, 9)) && ended.endedBy == "Parent B")
    }

    @Test func downtimeGrantLastsForItsMinutesOfUse() {
        let window = DowntimeWindow(name: "Night", startMinute: 20 * 60, endMinute: 23 * 60)
        let request = TimeRequest(kidID: kid, itemID: instagram.id, reason: .downtime(window.id), minutes: 15, at: at(21, 0))
        var state = EnforcementDayState(day: testDay)
        state.grants = [AppliedGrant(grant: TimeGrant(request: request, approved: true, minutes: 15, at: at(21, 1), by: "Parent"),
                                     appliedAt: at(21, 1), baselineSeconds: 40 * 60, windowStart: at(20, 0))]
        let policy = Policy(kidID: kid, downtime: [window])
        #expect(plan(policy, usage: [instagram.id: 50 * 60.0], state: state, at: at(21, 20)).downtimeExceptions == [instagram.id])
        #expect(plan(policy, usage: [instagram.id: 55 * 60.0], state: state, at: at(21, 30)).downtimeExceptions.isEmpty)
    }

    @Test func scannedItemGrantLastsForItsMinutesOfClock() {
        // A scanned app has a token but no usage in Apple's data, so its grant runs by the clock.
        let scanned = TrackedItem(kidID: kid, kind: .app, identifier: TrackedItem.scannedPrefix + "ab12", firstSeen: dayStart)
        let window = DowntimeWindow(name: "Night", startMinute: 20 * 60, endMinute: 23 * 60)
        let request = TimeRequest(kidID: kid, itemID: scanned.id, reason: .downtime(window.id), minutes: 15, at: at(21, 0))
        var state = EnforcementDayState(day: testDay)
        state.grants = [AppliedGrant(grant: TimeGrant(request: request, approved: true, minutes: 15, at: at(21, 1), by: "Parent"),
                                     appliedAt: at(21, 1), windowStart: at(20, 0))]
        let policy = Policy(kidID: kid, downtime: [window])
        #expect(plan(policy, state: state, at: at(21, 15)).downtimeExceptions == [scanned.id])
        #expect(plan(policy, state: state, at: at(21, 16)).downtimeExceptions.isEmpty)
        #expect(scanned.isScanned && scanned.displayName == "App")
    }

    @Test func phoneWideGrantPausesDowntimeByTheClock() {
        let window = DowntimeWindow(name: "Night", startMinute: 20 * 60, endMinute: 23 * 60)
        let request = TimeRequest(kidID: kid, itemID: nil, reason: .downtime(window.id), minutes: 15, at: at(21, 0))
        var state = EnforcementDayState(day: testDay)
        state.grants = [AppliedGrant(grant: TimeGrant(request: request, approved: true, minutes: 15, at: at(21, 1), by: "Parent"),
                                     appliedAt: at(21, 1), windowStart: at(20, 0))]
        let policy = Policy(kidID: kid, downtime: [window])
        #expect(plan(policy, state: state, at: at(21, 15)).downtime == nil)
        #expect(plan(policy, state: state, at: at(21, 16)).downtime?.windowID == window.id)
        // It belongs to tonight's window only.
        #expect(plan(policy, state: state, at: at(20, 30)).downtime == nil)
    }

    @Test func oneMoreMinuteOnADowntimeCategoryShieldPausesDowntimeForAMinute() {
        let window = DowntimeWindow(name: "Night", startMinute: 20 * 60, endMinute: 23 * 60)
        let policy = Policy(kidID: kid, downtime: [window])
        var state = EnforcementDayState(day: testDay)
        state.extraMinutes = [ExtraMinute(itemID: nil, reason: .downtime(window.id), at: at(21, 0, 30))]
        let during = plan(policy, state: state, at: at(21, 1))
        #expect(during.downtime == nil)
        #expect(during.extraMinuteEnds == at(21, 1, 30))
        let after = plan(policy, state: state, at: at(21, 1, 30))
        #expect(after.downtime?.windowID == window.id)
        #expect(after.extraMinuteEnds == nil)
    }

    @Test func oneMoreMinuteLastsTheKidPhonesChosenMinutes() {
        let window = DowntimeWindow(name: "Night", startMinute: 20 * 60, endMinute: 23 * 60)
        let policy = Policy(kidID: kid, downtime: [window])
        var state = EnforcementDayState(day: testDay)
        state.extraMinutes = [ExtraMinute(itemID: nil, reason: .downtime(window.id), at: at(21, 0), minutes: 5)]
        #expect(plan(policy, state: state, at: at(21, 4, 59)).downtime == nil)
        #expect(plan(policy, state: state, at: at(21, 1)).extraMinuteEnds == at(21, 5))
        #expect(plan(policy, state: state, at: at(21, 5)).downtime?.windowID == window.id)
    }

    @Test func extraMinutesStayBetweenOneAndFive() {
        #expect(ExtraMinute.minutes(nil) == 1)
        #expect(ExtraMinute.minutes(0) == 1)
        #expect(ExtraMinute.minutes(3) == 3)
        #expect(ExtraMinute.minutes(9) == 5)
        let minute = ExtraMinute(itemID: nil, reason: .blocked, at: at(12, 0), minutes: 60)
        #expect(minute.until == at(12, 5))
    }

    @Test func oneMoreMinuteForAnAppLetsOnlyThatAppThrough() {
        let window = DowntimeWindow(name: "Night", startMinute: 20 * 60, endMinute: 23 * 60)
        let limit = AppLimit(name: "Social", items: [instagram.id, snapchat.id], minutes: 30)
        let policy = Policy(kidID: kid, downtime: [window], limits: [limit])
        var state = EnforcementDayState(day: testDay)
        state.extraMinutes = [ExtraMinute(itemID: instagram.id, reason: .limit(limit.id), at: at(12, 0))]
        let usage = [instagram.id: 31 * 60.0]
        let noon = plan(policy, usage: usage, state: state, at: at(12, 0, 59))
        #expect(noon.exhaustedLimits == [limit.id])
        #expect(noon.limitedItems == [snapchat.id])
        #expect(plan(policy, usage: usage, state: state, at: at(12, 1)).limitedItems == [instagram.id, snapchat.id])

        state.extraMinutes = [ExtraMinute(itemID: instagram.id, reason: .downtime(window.id), at: at(21, 0))]
        #expect(plan(policy, state: state, at: at(21, 0, 30)).downtimeExceptions == [instagram.id])
        #expect(plan(policy, state: state, at: at(21, 1)).downtimeExceptions.isEmpty)
    }

    @Test func oneMoreMinuteOnACategoryLimitLiftsTheCategory() {
        let limit = AppLimit(name: "Social", items: [social.id], minutes: 30)
        var state = EnforcementDayState(day: testDay)
        state.extraMinutes = [ExtraMinute(itemID: social.id, reason: .limit(limit.id), at: at(12, 0))]
        let result = plan(Policy(kidID: kid, limits: [limit]), usage: [instagram.id: 40 * 60.0], state: state, at: at(12, 0, 30))
        #expect(result.exhaustedLimits == [limit.id])
        #expect(result.limitedItems.isEmpty)
    }

    @Test func allAppsLimitCountsEverythingButAllowedAndExempt() {
        let safari = TrackedItem(kidID: kid, kind: .app, identifier: "com.apple.mobilesafari", firstSeen: dayStart)
        let khan = TrackedItem(kidID: kid, kind: .domain, identifier: "www.khanacademy.org", firstSeen: dayStart)
        let screenThyme = TrackedItem(kidID: kid, kind: .app, identifier: "com.danfoygel.screenthyme", firstSeen: dayStart)
        var scanned = TrackedItem(kidID: kid, kind: .app, identifier: TrackedItem.scannedPrefix + "abc", firstSeen: dayStart)
        scanned.match = snapchat.id
        var all = items
        for item in [safari, khan, screenThyme, scanned] { all[item.id] = item }
        let limit = AppLimit(name: "All apps", items: [], allApps: true, minutes: 60)
        let policy = Policy(kidID: kid, alwaysAllowed: [messages.id, khan.id], limits: [limit])
        // Instagram 20 + Snapchat 15 (its scanned copy not again) + Safari 30 less the allowed site's 10; not Messages
        // (always allowed) or ScreenThyme (exempt).
        let minutes: [UUID: Double] = [instagram.id: 20, snapchat.id: 15, scanned.id: 15, messages.id: 50, safari.id: 30,
                                       khan.id: 10, screenThyme.id: 30]
        let usage = minutes.mapValues { $0 * 60 }
        func result(_ usage: [UUID: Double], state: EnforcementDayState = EnforcementDayState(day: testDay),
                    at date: Date = at(12, 0)) -> EnforcementPlan {
            EnforcementPlanner.plan(policy: policy, items: all, usage: usage, state: state, now: date,
                                    exempt: [screenThyme.id], calendar: utc)
        }
        let noon = result(usage)
        #expect(noon.used[limit.id] == 55)
        #expect(!noon.allAppsLimited)

        var more = usage
        more[instagram.id] = 25 * 60.0
        let over = result(more)
        #expect(over.exhaustedLimits == [limit.id])
        #expect(over.allAppsLimited)
        #expect(over.limitedItems.isEmpty)

        // One more minute, pressed on the shield (a category), is for the whole phone.
        var state = EnforcementDayState(day: testDay)
        state.extraMinutes = [ExtraMinute(itemID: nil, reason: .limit(limit.id), at: at(12, 0))]
        #expect(!result(more, state: state, at: at(12, 0, 30)).allAppsLimited)
        #expect(result(more, state: state, at: at(12, 1)).allAppsLimited)
        #expect(!state.canTakeExtraMinute(itemID: nil, reason: .limit(limit.id)))
    }

    @Test func limitsAndPlansSavedBeforeAllAppsStillLoad() throws {
        let id = UUID()
        let json = #"{"id":"\#(id)","name":"Social","items":[],"minutes":30,"weekdayMinutes":{},"enabled":true}"#
        let limit = try JSONDecoder().decode(AppLimit.self, from: Data(json.utf8))
        #expect(limit.id == id)
        #expect(!limit.allApps)
        let plan = try JSONDecoder().decode(EnforcementPlan.self, from: Data(#"{"exhaustedLimits":["\#(id)"]}"#.utf8))
        #expect(plan.exhaustedLimits == [id])
        #expect(!plan.allAppsLimited)
    }

    @Test func oneMoreMinuteIsOnceADayPerApp() {
        let window = DowntimeWindow(name: "Night", startMinute: 20 * 60, endMinute: 23 * 60)
        let limit = AppLimit(name: "Social", items: [social.id], minutes: 30)
        var state = EnforcementDayState(day: testDay)
        #expect(state.canTakeExtraMinute(itemID: instagram.id, reason: .limit(limit.id)))
        #expect(!state.canTakeExtraMinute(itemID: instagram.id, reason: .blocked))
        state.extraMinutes = [ExtraMinute(itemID: instagram.id, reason: .limit(limit.id), at: at(12, 0))]
        #expect(!state.canTakeExtraMinute(itemID: instagram.id, reason: .limit(limit.id)))
        #expect(!state.canTakeExtraMinute(itemID: instagram.id, reason: .downtime(window.id)))
        #expect(state.canTakeExtraMinute(itemID: snapchat.id, reason: .limit(limit.id)))
        // With no app (a Downtime category shield): once per window.
        #expect(state.canTakeExtraMinute(itemID: nil, reason: .downtime(window.id)))
        state.extraMinutes.append(ExtraMinute(itemID: nil, reason: .downtime(window.id), at: at(21, 0)))
        #expect(!state.canTakeExtraMinute(itemID: nil, reason: .downtime(window.id)))
        #expect(state.canTakeExtraMinute(itemID: nil, reason: .downtime(UUID())))
    }

    @Test func oneMoreMinuteForDowntimeIsOncePerWindowAcrossMidnight() {
        let bedtime = DowntimeWindow(name: "Bedtime", startMinute: 21 * 60, endMinute: 8 * 60)
        let policy = Policy(kidID: kid, downtime: [bedtime])
        let tomorrow = testDay.adding(days: 1, calendar: utc)
        var evening = EnforcementDayState(day: testDay)
        evening.extraMinutes = [ExtraMinute(itemID: nil, reason: .downtime(bedtime.id), at: at(21, 35), minutes: 5),
                                ExtraMinute(itemID: instagram.id, reason: .downtime(bedtime.id), at: at(22, 0)),
                                ExtraMinute(itemID: snapchat.id, reason: .limit(UUID()), at: at(20, 0))]
        let morning = EnforcementDayState.current(evening, day: tomorrow, calendar: utc)
        #expect(morning.day == tomorrow)
        #expect(morning.extraMinutes.count == 2)
        // 7:21 the next morning, in the same night's Bedtime: already used.
        let night = policy.downtimeStart(.downtime(bedtime.id), at: at(31, 21), calendar: utc)
        #expect(night == at(21, 0))
        #expect(!morning.canTakeExtraMinute(itemID: nil, reason: .downtime(bedtime.id), windowStart: night, calendar: utc))
        #expect(!morning.canTakeExtraMinute(itemID: instagram.id, reason: .downtime(bedtime.id), windowStart: night,
                                            calendar: utc))
        // The next night's Bedtime gives one again, and yesterday's apps count only for last night's window.
        let nextNight = policy.downtimeStart(.downtime(bedtime.id), at: at(45, 30), calendar: utc)
        #expect(nextNight == at(45, 0))
        #expect(morning.canTakeExtraMinute(itemID: nil, reason: .downtime(bedtime.id), windowStart: nextNight, calendar: utc))
        #expect(morning.canTakeExtraMinute(itemID: instagram.id, reason: .limit(UUID()), calendar: utc))
        #expect(morning.canTakeExtraMinute(itemID: snapchat.id, reason: .limit(UUID()), calendar: utc))
        // Kept for one night only.
        let later = EnforcementDayState.current(morning, day: tomorrow.adding(days: 1, calendar: utc), calendar: utc)
        #expect(later.extraMinutes.isEmpty)
        #expect(EnforcementDayState.current(evening, day: tomorrow.adding(days: 1, calendar: utc), calendar: utc)
            .extraMinutes.isEmpty)
        #expect(EnforcementDayState.current(evening, day: testDay, calendar: utc) == evening)
        #expect(EnforcementDayState.current(nil, day: testDay, calendar: utc) == EnforcementDayState(day: testDay))
    }

    @Test func oneMoreMinuteInTheMorningEndOfLastNightLeavesTonightsWindow() {
        let bedtime = DowntimeWindow(name: "Bedtime", startMinute: 21 * 60, endMinute: 8 * 60)
        let policy = Policy(kidID: kid, downtime: [bedtime])
        var state = EnforcementDayState(day: testDay)
        state.extraMinutes = [ExtraMinute(itemID: nil, reason: .downtime(bedtime.id), at: at(6, 30))]
        let lastNight = policy.downtimeStart(.downtime(bedtime.id), at: at(6, 31), calendar: utc)
        #expect(lastNight == at(-3, 0))
        #expect(!state.canTakeExtraMinute(itemID: nil, reason: .downtime(bedtime.id), windowStart: lastNight, calendar: utc))
        let tonight = policy.downtimeStart(.downtime(bedtime.id), at: at(21, 30), calendar: utc)
        #expect(state.canTakeExtraMinute(itemID: nil, reason: .downtime(bedtime.id), windowStart: tonight, calendar: utc))
        // Taken tonight, it still counts the next morning.
        state.extraMinutes.append(ExtraMinute(itemID: nil, reason: .downtime(bedtime.id), at: at(21, 30)))
        let morning = EnforcementDayState.current(state, day: testDay.adding(days: 1, calendar: utc), calendar: utc)
        #expect(!morning.canTakeExtraMinute(itemID: nil, reason: .downtime(bedtime.id), windowStart: tonight, calendar: utc))
    }

    @Test func oneMoreMinuteForDowntimeRunsPastMidnight() {
        let bedtime = DowntimeWindow(name: "Bedtime", startMinute: 21 * 60, endMinute: 8 * 60)
        let policy = Policy(kidID: kid, downtime: [bedtime])
        var evening = EnforcementDayState(day: testDay)
        evening.extraMinutes = [ExtraMinute(itemID: nil, reason: .downtime(bedtime.id), at: at(23, 58), minutes: 5)]
        let morning = EnforcementDayState.current(evening, day: testDay.adding(days: 1, calendar: utc), calendar: utc)
        #expect(plan(policy, state: morning, at: at(24, 2)).downtime == nil)
        #expect(plan(policy, state: morning, at: at(24, 3)).downtime?.windowID == bedtime.id)
    }

    @Test func dayStateWithoutExtraMinutesStillLoads() throws {
        let json = #"{"day":"2026-11-14","limitFires":[],"grants":[]}"#
        let state = try JSONDecoder().decode(EnforcementDayState.self, from: Data(json.utf8))
        #expect(state.day == testDay && state.extraMinutes.isEmpty)
    }

    @Test func yesterdaysStateIsIgnored() {
        let limit = AppLimit(name: "Instagram", items: [instagram.id], minutes: 30)
        var state = EnforcementDayState(day: DayKey(year: 2026, month: 11, day: 13))
        state.limitFires[limit.id] = 30
        #expect(plan(Policy(kidID: kid, limits: [limit]), state: state, at: at(9, 0)).exhaustedLimits.isEmpty)
    }

    // MARK: - New tokens

    /// A later app scan gave Messages a new token: everything that named the old one follows it. Instagram's old token
    /// has no new one to follow, so it stays, allowing nothing.
    @Test func policiesFollowAnAppToItsNewToken() {
        func scanned(_ hash: String, match: TrackedItem, token: Bool) -> TrackedItem {
            var item = TrackedItem(kidID: kid, kind: .app, identifier: TrackedItem.scannedPrefix + hash,
                                   tokenData: token ? Data([1]) : nil, firstSeen: dayStart)
            item.match = match.id
            return item
        }
        let oldMessages = scanned("old-m", match: messages, token: false)
        let newMessages = scanned("new-m", match: messages, token: true)
        let oldInstagram = scanned("old-i", match: instagram, token: false)
        let all = items.merging([oldMessages, newMessages, oldInstagram].map { ($0.id, $0) }) { a, _ in a }
        let group = ItemGroup(name: "Chat", items: [oldMessages.id, snapchat.id])
        let window = DowntimeWindow(name: "School", startMinute: 8 * 60, endMinute: 15 * 60, items: [oldMessages.id])
        let limit = AppLimit(name: "Chat", items: [oldMessages.id], minutes: 30)
        let policy = Policy(kidID: kid, downtime: [window], alwaysAllowed: [oldMessages.id, oldInstagram.id],
                            limits: [limit], blocked: [oldMessages.id], groups: [group])

        let followed = policy.followingNewTokens(items: all)
        #expect(followed.alwaysAllowed == [newMessages.id, oldInstagram.id])
        #expect(followed.blocked == [newMessages.id])
        #expect(followed.limits[0].items == [newMessages.id])
        #expect(followed.downtime[0].items == [newMessages.id])
        #expect(followed.groups[0].items == [newMessages.id, snapchat.id])
        #expect(followed.followingNewTokens(items: all) == followed)
        #expect(Policy.staleItems(followed.alwaysAllowed, items: all) == [oldInstagram.id])
        #expect(policy.followingNewTokens(items: items) == policy)

        let result = EnforcementPlanner.plan(policy: policy, items: all, usage: [:], state: EnforcementDayState(day: testDay),
                                             now: at(9, 0), calendar: utc)
        #expect(result.alwaysAllowed == [newMessages.id, oldInstagram.id])
    }

    // MARK: - Groups and Downtime for some apps (PLAN.md §15.8)

    @Test func groupsStandForTheirItemsInLimitsAllowedAndBlocked() {
        let group = ItemGroup(name: "Chat", items: [instagram.id, snapchat.id])
        let limit = AppLimit(name: "Chat", items: [group.id], minutes: 30)
        let policy = Policy(kidID: kid, alwaysAllowed: [group.id], limits: [limit], blocked: [group.id], groups: [group])
        #expect(policy.resolved.limits[0].items == [instagram.id, snapchat.id])
        #expect(policy.resolved.resolved == policy.resolved)
        let result = plan(Policy(kidID: kid, limits: [limit], groups: [group]),
                          usage: [instagram.id: 20 * 60.0, snapchat.id: 11 * 60.0, messages.id: 60 * 60.0], at: at(12, 0))
        #expect(result.used[limit.id] == 31)
        #expect(result.limitedItems == [instagram.id, snapchat.id])
        let blocking = plan(policy, at: at(12, 0))
        #expect(blocking.alwaysAllowed == [instagram.id, snapchat.id])
        #expect(blocking.blockedItems == [instagram.id, snapchat.id])
    }

    @Test func removingAGroupRemovesItsUses() {
        let group = ItemGroup(name: "Chat", items: [instagram.id])
        var policy = Policy(kidID: kid, downtime: [DowntimeWindow(name: "Homework", startMinute: 0, endMinute: 60,
                                                                  items: [group.id, snapchat.id])],
                            alwaysAllowed: [group.id], limits: [AppLimit(name: "Chat", items: [group.id], minutes: 30)],
                            groups: [group])
        policy.removeGroup(group.id)
        #expect(policy.groups.isEmpty && policy.alwaysAllowed.isEmpty && policy.limits[0].items.isEmpty)
        #expect(policy.downtime[0].items == [snapchat.id])
    }

    @Test func scopedDowntimeBlocksOnlyItsItems() {
        let group = ItemGroup(name: "Chat", items: [instagram.id, social.id])
        let homework = DowntimeWindow(name: "Homework", startMinute: 16 * 60, endMinute: 18 * 60, items: [group.id])
        let policy = Policy(kidID: kid, downtime: [homework], alwaysAllowed: [messages.id], groups: [group])
        let result = plan(policy, at: at(17, 0))
        #expect(result.downtime == nil)
        #expect(result.scopedDowntime.map(\.windowID) == [homework.id])
        #expect(result.scopedDowntime[0].items == [instagram.id, social.id])
        // Always Allowed apps pass the window's categories.
        #expect(result.scopedDowntime[0].exceptions == [messages.id])
        #expect(result.downtime(homework.id)?.interval.end == at(18, 0))
        #expect(plan(policy, at: at(18, 30)).scopedDowntime.isEmpty)
    }

    @Test func scopedAndWholePhoneDowntimeRunTogether() {
        let games = DowntimeWindow(name: "No games", startMinute: 15 * 60, endMinute: 23 * 60, items: [instagram.id])
        let bedtime = DowntimeWindow(name: "Bedtime", startMinute: 21 * 60, endMinute: 7 * 60)
        let result = plan(Policy(kidID: kid, downtime: [games, bedtime]), at: at(22, 0))
        #expect(result.downtime?.windowID == bedtime.id)
        #expect(result.scopedDowntime.map(\.windowID) == [games.id])
        #expect(plan(Policy(kidID: kid, downtime: [games, bedtime]), at: at(16, 0)).downtime == nil)
    }

    /// A window for an emptied group blocks nothing, not the whole phone.
    @Test func scopedDowntimeOfAnEmptyGroupBlocksNothing() {
        let group = ItemGroup(name: "Games")
        let window = DowntimeWindow(name: "No games", startMinute: 0, endMinute: 23 * 60, items: [group.id])
        let result = plan(Policy(kidID: kid, downtime: [window], groups: [group]), at: at(12, 0))
        #expect(result.downtime == nil && result.scopedDowntime.isEmpty && !result.hasDowntime)
    }

    @Test func scopedDowntimeGrantsLetTheirItemThrough() {
        let window = DowntimeWindow(name: "Homework", startMinute: 16 * 60, endMinute: 18 * 60,
                                    items: [social.id, snapchat.id])
        let policy = Policy(kidID: kid, downtime: [window])
        let request = TimeRequest(kidID: kid, itemID: instagram.id, reason: .downtime(window.id), minutes: 15, at: at(16, 30))
        var state = EnforcementDayState(day: testDay)
        state.grants = [AppliedGrant(grant: TimeGrant(request: request, approved: true, minutes: 15, at: at(16, 31), by: "Parent"),
                                     appliedAt: at(16, 31), windowStart: at(16, 0))]
        let during = plan(policy, usage: [instagram.id: 5 * 60.0], state: state, at: at(16, 40))
        // Social stays shielded; Instagram passes it.
        #expect(during.scopedDowntime[0].items == [social.id, snapchat.id])
        #expect(during.scopedDowntime[0].exceptions == [instagram.id])
        // One more minute on Snapchat's own shield.
        state.extraMinutes = [ExtraMinute(itemID: snapchat.id, reason: .downtime(window.id), at: at(16, 40))]
        #expect(plan(policy, state: state, at: at(16, 40, 30)).scopedDowntime[0].items == [social.id])
        // With no item, the window pauses.
        state.extraMinutes = [ExtraMinute(itemID: nil, reason: .downtime(window.id), at: at(16, 40))]
        #expect(plan(policy, state: state, at: at(16, 40, 30)).scopedDowntime.isEmpty)
        // A grant from yesterday's (or another) occurrence doesn't count.
        state.extraMinutes = []
        state.grants[0].windowStart = at(-8, 0)
        #expect(plan(policy, state: state, at: at(16, 40)).scopedDowntime[0].exceptions.isEmpty)
    }

    @Test func policiesSavedBeforeGroupsStillLoad() throws {
        let window = #"{"id":"\#(UUID())","name":"Bedtime","startMinute":1290,"endMinute":420,"weekdays":[]}"#
        let decoded = try JSONDecoder().decode(DowntimeWindow.self, from: Data(window.utf8))
        #expect(decoded.isWholePhone)
        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Policy(kidID: kid))) as! [String: Any]
        old["groups"] = nil
        let policy = try JSONDecoder().decode(Policy.self, from: JSONSerialization.data(withJSONObject: old))
        #expect(policy.groups.isEmpty)
        let plan = try JSONDecoder().decode(EnforcementPlan.self, from: Data("{}".utf8))
        #expect(plan.scopedDowntime.isEmpty)
    }

    @Test func disabledPolicyBlocksNothing() {
        let policy = Policy(kidID: kid, enabled: false, downtime: [DowntimeWindow(name: "All day", startMinute: 0, endMinute: 1439)],
                            blocked: [instagram.id])
        #expect(plan(policy, at: at(12, 0)) == EnforcementPlan())
    }
}
