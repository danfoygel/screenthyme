import Foundation
import Testing
@testable import ThymeCore

struct RepeatFiresTests {
    let calendar = Calendar(identifier: .gregorian)
    let morning = Date(timeIntervalSince1970: 1_800_000_000)

    func state(after minutes: [Int]) -> MonitorDayState {
        var state = MonitorDayState(day: DayKey(morning, calendar: calendar))
        for (index, minute) in minutes.enumerated() {
            state.record(WakeObservation(at: morning.addingTimeInterval(Double(index) * 60), totalMinute: minute),
                         calendar: calendar)
        }
        return state
    }

    @Test func aMinuteAboveTheTotalIsNew() {
        var state = state(after: [1, 2])
        #expect(state.classifyFire(minute: 3, at: morning.addingTimeInterval(130), calendar: calendar) == .new)
        #expect(state.repeatFires == nil)
    }

    @Test func aMinuteAlreadySeenSoonAfterAWakeIsSkipped() {
        var state = state(after: [1, 2])  // last wake at +60 s
        #expect(state.classifyFire(minute: 1, at: morning.addingTimeInterval(62), calendar: calendar) == .repeatSkipped)
        #expect(state.classifyFire(minute: 2, at: morning.addingTimeInterval(64), calendar: calendar) == .repeatSkipped)
        #expect(state.repeatFires == 2)
    }

    @Test func aRepeatAMinuteAfterTheLastWakeStillWakes() {
        var state = state(after: [1, 2])
        #expect(state.classifyFire(minute: 2, at: morning.addingTimeInterval(120), calendar: calendar) == .repeatWithWake)
        // The wake's work records it, so the next repeat is skipped.
        state.record(WakeObservation(at: morning.addingTimeInterval(120), totalMinute: nil), calendar: calendar)
        #expect(state.classifyFire(minute: 1, at: morning.addingTimeInterval(125), calendar: calendar) == .repeatSkipped)
        #expect(state.repeatFires == 2)
    }

    @Test func aStateWithNoWakeYetWakes() {
        var state = MonitorDayState(day: DayKey(morning, calendar: calendar))
        state.totalMinute = 30
        #expect(state.classifyFire(minute: 12, at: morning, calendar: calendar) == .repeatWithWake)
    }

    @Test func aLastWakeInTheFutureDoesNotSilenceRepeats() {
        var state = state(after: [5])
        state.lastWakeAt = morning.addingTimeInterval(3600)  // a clock that jumped back
        #expect(state.classifyFire(minute: 5, at: morning.addingTimeInterval(10), calendar: calendar) == .repeatWithWake)
    }

    @Test func aNewDayStartsOverAndItsFirstFireIsNew() {
        var state = state(after: [200])
        state.repeatFires = 40
        let tomorrow = morning.addingTimeInterval(86_400)
        #expect(state.classifyFire(minute: 1, at: tomorrow, calendar: calendar) == .new)
        #expect(state.day == DayKey(tomorrow, calendar: calendar))
        #expect(state.totalMinute == 0)
        #expect(state.repeatFires == nil)
    }

    @Test func aStateSavedByAnOlderBuildStillLoads() throws {
        var state = state(after: [7])
        state.lastWakeAt = nil
        state.repeatFires = nil
        var json = try JSONSerialization.jsonObject(with: JSONEncoder.thyme.encode(state)) as! [String: Any]
        json["lastWakeAt"] = nil
        json["repeatFires"] = nil
        let decoded = try JSONDecoder.thyme.decode(MonitorDayState.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded.totalMinute == 7)
        #expect(decoded.lastWakeAt == nil)
    }
}
