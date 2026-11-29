import Foundation
import Testing
@testable import ThymeCore

struct BuildCheckTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let kidA = UUID(), kidB = UUID()

    private func hours(_ h: Double) -> Date { now.addingTimeInterval(h * 3600) }

    /// A build containing `main` as of `mainAt` hours from now, built at `builtAt`.
    private func phone(_ name: String, role: LinkRole, kid: UUID? = nil, main: String?, mainAt: Double?,
                       builtAt: Double, commit: String? = nil, seen: Double = 0) -> PhoneBuild {
        PhoneBuild(id: UUID(), role: role, name: name, kidID: kid,
                   build: AppBuild(builtAt: hours(builtAt), commit: commit ?? main, mainCommit: main,
                                   mainDate: mainAt.map(hours)),
                   seenAt: hours(seen))
    }

    @Test func newestOnAKidFlagsTheParents() {
        let kid = phone("Kid", role: .kid, kid: kidA, main: "bbb", mainAt: -2, builtAt: -1)
        let mom = phone("Mom", role: .parent, main: "aaa", mainAt: -30, builtAt: -20)
        let dad = phone("Dad", role: .parent, main: "aaa", mainAt: -30, builtAt: -25)
        let check = BuildCheck.check([mom, kid, dad], now: now)
        #expect(check.latest == kid)
        #expect(Set(check.behind) == [mom, dad])
        #expect(!check.isBehind(kid: kidA))
    }

    @Test func newestOnAParentFlagsTheKids() {
        let mom = phone("Mom", role: .parent, main: "bbb", mainAt: -2, builtAt: -1)
        let a = phone("A", role: .kid, kid: kidA, main: "aaa", mainAt: -30, builtAt: -20)
        let b = phone("B", role: .kid, kid: kidB, main: "aaa", mainAt: -30, builtAt: -25)
        let check = BuildCheck.check([a, mom, b], now: now)
        #expect(check.latest == mom)
        #expect(Set(check.behind) == [a, b])
        #expect(check.isBehind(kid: kidA) && check.isBehind(kid: kidB))
    }

    @Test func allTheSameFlagsNothing() {
        let phones = [phone("Mom", role: .parent, main: "aaa", mainAt: -30, builtAt: -1),
                      phone("A", role: .kid, kid: kidA, main: "aaa", mainAt: -30, builtAt: -20),
                      phone("Dad", role: .parent, main: "aaa", mainAt: -30, builtAt: -5)]
        #expect(BuildCheck.check(phones, now: now).isEmpty)
    }

    @Test func aNewerBuildOfABranchBehindMainIsOlder() {
        // Built an hour ago, but from a branch that lacks main's last day.
        let branch = phone("A", role: .kid, kid: kidA, main: "aaa", mainAt: -30, builtAt: -1, commit: "fff")
        let mom = phone("Mom", role: .parent, main: "bbb", mainAt: -6, builtAt: -5)
        #expect(BuildCheck.behind([branch, mom], now: now) == [branch])
    }

    @Test func aBranchAheadOfTheSameMainIsNotBehind() {
        let branch = phone("A", role: .kid, kid: kidA, main: "aaa", mainAt: -30, builtAt: -1, commit: "fff")
        let mom = phone("Mom", role: .parent, main: "aaa", mainAt: -30, builtAt: -20)
        #expect(BuildCheck.behind([branch, mom], now: now).isEmpty)
    }

    @Test func aPhoneNotSeenInTwoWeeksIsIgnored() {
        let old = phone("Old", role: .kid, kid: kidA, main: "aaa", mainAt: -800, builtAt: -700, seen: -15 * 24)
        let mom = phone("Mom", role: .parent, main: "bbb", mainAt: -2, builtAt: -1)
        let check = BuildCheck.check([old, mom], kidsHeard: [kidA: hours(-15 * 24)], now: now)
        #expect(check.isEmpty)
    }

    @Test func aSinglePhoneFlagsNothing() {
        let mom = phone("Mom", role: .parent, main: "bbb", mainAt: -2, builtAt: -1)
        let check = BuildCheck.check([mom], now: now)
        #expect(check.latest == mom)
        #expect(check.isEmpty)
    }

    @Test func aKidPhoneThatSavedNoBuildIsUnknown() {
        let mom = phone("Mom", role: .parent, main: "bbb", mainAt: -2, builtAt: -1)
        let a = phone("A", role: .kid, kid: kidA, main: "bbb", mainAt: -2, builtAt: -3)
        let check = BuildCheck.check([mom, a], kidsHeard: [kidA: hours(-1), kidB: hours(-1)], now: now)
        #expect(check.behind.isEmpty)
        #expect(check.unknownKids == [kidB])
        #expect(check.isBehind(kid: kidB) && !check.isBehind(kid: kidA))
    }

    @Test func noBuildsMeansNothingToSay() {
        #expect(BuildCheck.check([], kidsHeard: [kidA: hours(-1)], now: now).isEmpty)
    }

    @Test func withoutMainDatesBuildTimesDecide() {
        let older = phone("A", role: .kid, kid: kidA, main: nil, mainAt: nil, builtAt: -20, commit: "aaa")
        let newer = phone("Mom", role: .parent, main: nil, mainAt: nil, builtAt: -1, commit: "bbb")
        let same = phone("Dad", role: .parent, main: nil, mainAt: nil, builtAt: -30, commit: "bbb")
        #expect(BuildCheck.behind([older, newer, same], now: now) == [older])
    }

    @Test func phoneBuildRoundTrips() throws {
        let value = phone("A", role: .kid, kid: kidA, main: "bbb", mainAt: -2, builtAt: -1, commit: "ccc-dirty")
        let data = try JSONEncoder.thyme.encode(value)
        #expect(try JSONDecoder.thyme.decode(PhoneBuild.self, from: data) == value)
    }

    @Test func linkBundleKeepsOnlyThatKidsPhoneBuild() {
        var bundle = LinkBundle()
        let a = phone("A", role: .kid, kid: kidA, main: "bbb", mainAt: -2, builtAt: -1)
        let b = phone("B", role: .kid, kid: kidB, main: "bbb", mainAt: -2, builtAt: -1)
        let mom = phone("Mom", role: .parent, main: "bbb", mainAt: -2, builtAt: -1)
        bundle.phoneBuilds = [a, b, mom]
        #expect(bundle.only(kid: kidA).phoneBuilds == [a])
    }
}
