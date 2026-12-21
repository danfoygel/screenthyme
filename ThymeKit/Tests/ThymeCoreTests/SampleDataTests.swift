import Foundation
import Testing
@testable import ThymeCore

struct SampleDataTests {
    let kid = Kid(displayName: "Sam", isTest: true)
    let now = at(17, 0)

    func outcome(_ name: String, _ sample: SampleData.MoreTime) -> (TimeRequest, TimeGrant?) {
        let request = sample.requests.first { $0.id == SampleData.id("request", name, kid: kid.id) }!
        return (request, sample.grants.first { $0.requestID == request.id })
    }

    @Test func moreTimeCoversEachKindOfAnswer() {
        let sample = SampleData.moreTime(kid: kid, policy: Policy(kidID: kid.id), now: now, calendar: utc)
        #expect(sample.policy.limits.map(\.name) == ["Games"])
        let limit = BlockReason.limit(sample.policy.limits[0].id)
        #expect(sample.requests.allSatisfy { $0.reason == limit && $0.kidID == kid.id })
        #expect(sample.requests.allSatisfy { DayKey($0.at, calendar: utc) == DayKey(now, calendar: utc) })
        #expect(sample.grants.allSatisfy { grant in
            sample.requests.contains { $0.id == grant.requestID && $0.at <= grant.at }
        })

        let (waiting, noAnswer) = outcome("waiting", sample)
        #expect(noAnswer == nil && waiting.state(answer: nil, now: now, calendar: utc) == .open)

        let running = outcome("running", sample).1!
        #expect(running.approved && !running.isSelfApproved && running.mightBeRunning(at: now, calendar: utc))

        let selfApproved = outcome("self", sample).1!
        #expect(selfApproved.isSelfApproved && selfApproved.by == "Sam" && selfApproved.mightBeRunning(at: now, calendar: utc))

        let changed = outcome("changed", sample).1!
        #expect(changed.minutes == 45 && changed.givenMinutes == 30 && changed.mightBeRunning(at: now, calendar: utc))
        #expect(MoreTime.changeTitle(of: changed) == "Dad changed it to 45 minutes")

        let ended = outcome("ended", sample).1!
        #expect(ended.isEnded(at: now) && ended.endedBy == "Mom" && !ended.mightBeRunning(at: now, calendar: utc))

        #expect(outcome("declined", sample).1?.approved == false)

        // Approved earlier today, its minutes passed: no longer running, but still today's.
        let passed = outcome("passed", sample).1!
        #expect(passed.approved && passed.endedAt == nil && !passed.mightBeRunning(at: now, calendar: utc))
        #expect(passed.mayStillChange(at: now, calendar: utc))
    }

    @Test func moreTimeUsesTheKidsOwnLimit() {
        let own = AppLimit(name: "Daily", items: [], allApps: true, minutes: 120)
        let sample = SampleData.moreTime(kid: kid, policy: Policy(kidID: kid.id, limits: [own]), now: now, calendar: utc)
        #expect(sample.policy.limits == [own])
        #expect(sample.requests.allSatisfy { $0.reason == .limit(own.id) })
    }

    @Test func moreTimeIsTheSameOnEveryLaunch() {
        let first = SampleData.moreTime(kid: kid, policy: Policy(kidID: kid.id), now: now, calendar: utc)
        let again = SampleData.moreTime(kid: kid, policy: first.policy, now: now.addingTimeInterval(60), calendar: utc)
        #expect(first.policy.limits == again.policy.limits)
        #expect(first.requests.map(\.id) == again.requests.map(\.id))
        #expect(first.grants.map(\.id) == again.grants.map(\.id))
        #expect(Set(first.requests.map(\.id)).count == first.requests.count)
        let other = SampleData.moreTime(kid: Kid(displayName: "Other"), policy: Policy(kidID: UUID()), now: now, calendar: utc)
        #expect(Set(other.requests.map(\.id)).isDisjoint(with: first.requests.map(\.id)))
    }

    @Test func moreTimeJustAfterMidnightStaysToday() {
        let sample = SampleData.moreTime(kid: kid, policy: Policy(kidID: kid.id), now: at(0, 30), calendar: utc)
        #expect(sample.requests.allSatisfy { $0.at >= dayStart })
        #expect(sample.grants.allSatisfy { $0.at >= dayStart })
    }

    @Test func categoriesForTheKidsApps() {
        let apps = [("com.roblox.robloxmobile", "Games"), ("com.google.ios.youtube", "Entertainment"),
                    ("com.mojang.minecraftpe", "Games")].map {
            TrackedItem(kidID: kid.id, kind: .app, identifier: $0.0, category: $0.1, firstSeen: dayStart)
        }
        let items = Dictionary(uniqueKeysWithValues: apps.map { ($0.id, $0) })
        let sample = SampleData.categories(kid: kid, items: items, policy: Policy(kidID: kid.id), now: now)
        #expect(sample.items.map(\.identifier) == ["Entertainment", "Games"])
        #expect(sample.items.allSatisfy { $0.kind == .category && $0.kidID == kid.id })
        #expect(sample.policy.groups.compactMap(\.category).sorted() == ["Entertainment", "Games"])
        // Again, with them in: nothing more.
        let all = sample.items.reduce(into: items) { $0[$1.id] = $1 }
        let again = SampleData.categories(kid: kid, items: all, policy: sample.policy, now: now.addingTimeInterval(60))
        #expect(again.policy == sample.policy)
        #expect(again.items.map(\.id) == sample.items.map(\.id))
    }

    @Test func categoriesWithNoAppsUseTheSyntheticDays() {
        let sample = SampleData.categories(kid: kid, items: [:], policy: Policy(kidID: kid.id), now: now)
        #expect(Set(sample.items.map(\.identifier)) == Set(SyntheticScenario.apps.map(\.2)))
        #expect(sample.policy.groups.filter(\.isCategory).count == sample.items.count)
    }

    @Test func policyChangesShowEditsIncludingARulesetOnly() {
        let changes = SampleData.policyChanges(kid: kid, now: now)
        #expect(changes.count == 4)
        #expect(changes.allSatisfy { $0.kidID == kid.id && $0.at < now })
        #expect(changes.map(\.at) == changes.map(\.at).sorted() && Set(changes.map(\.at)).count == changes.count)
        #expect(changes.allSatisfy { !$0.edits.isEmpty })
        #expect(changes[0].before == nil)
        // The ruleset save changed nothing in the policy itself, only its Weekend ruleset.
        let ruleset = changes[2]
        #expect(ruleset.before?.limits == ruleset.after.limits && ruleset.before?.blocked == ruleset.after.blocked)
        #expect(ruleset.edits.count == 1)
        guard case let .inRuleSet(name, .limitChanged(from, to))? = ruleset.edits.first else {
            Issue.record("expected a Weekend limit change, got \(ruleset.edits)")
            return
        }
        #expect(name == "Weekend" && from.enabled && !to.enabled)
        let again = SampleData.policyChanges(kid: kid, now: now.addingTimeInterval(3600))
        #expect(again.map(\.id) == changes.map(\.id))
    }
}
