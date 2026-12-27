import Foundation
import Testing
@testable import ThymeCore

struct LastHeardTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }

    @Test func theNewerOfHeartbeatAndUsageEventWins() {
        let beat = Heartbeat(kidID: UUID(), at: ago(30), source: .launch, authStatus: HealthEvaluator.dataAccessStatus,
                             activeActivities: [], expectedActivities: [], appVersion: "1",
                             backlogCount: 0, lastFireAt: nil)
        #expect(HealthEvaluator.lastHeard(latest: beat, lastFireAt: ago(5)) == ago(5))
        #expect(HealthEvaluator.lastHeard(latest: beat, lastFireAt: ago(90)) == ago(30))
        #expect(HealthEvaluator.lastHeard(latest: beat, lastFireAt: nil) == ago(30))
        #expect(HealthEvaluator.lastHeard(latest: nil, lastFireAt: ago(5)) == ago(5))
        #expect(HealthEvaluator.lastHeard(latest: nil, lastFireAt: nil) == nil)
    }

    @Test func shortAgeUsesOneUnit() {
        func age(_ minutes: Double) -> String { HealthEvaluator.shortAge(since: ago(minutes), now: now) }
        #expect(age(-10) == "0:00")
        #expect(age(0.15) == "0:09")
        #expect(age(1) == "1:00")
        #expect(age(5.5) == "5:30")
        #expect(age(59.99) == "59:59")
        #expect(age(60) == "1 h")
        #expect(age(23 * 60 + 59) == "23 h")
        #expect(age(24 * 60) == "1 d")
        #expect(age(75 * 60) == "3 d")
    }
}
