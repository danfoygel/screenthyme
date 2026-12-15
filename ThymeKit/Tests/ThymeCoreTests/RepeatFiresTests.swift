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
        // Noted as it's classified: repeats while that wake samples (up to 3 s) are skipped.
        #expect(state.classifyFire(minute: 1, at: morning.addingTimeInterval(121), calendar: calendar) == .repeatSkipped)
        #expect(state.repeatFires == 2)
    }

    @Test func repeatsWhileANewMinutesWakeSamplesAreSkipped() {
        var state = state(after: [1, 2])
        state.lastWakeAt = morning.addingTimeInterval(-600)
        #expect(state.classifyFire(minute: 3, at: morning.addingTimeInterval(600), calendar: calendar) == .new)
        // The new minute's wake hasn't recorded it yet: the total is still 2.
        #expect(state.classifyFire(minute: 2, at: morning.addingTimeInterval(601), calendar: calendar) == .repeatSkipped)
    }

    @Test func theSampledMinuteRepeatedIsSkipped() {
        var state = state(after: [1, 2])
        state.lastWakeAt = morning.addingTimeInterval(-600)
        #expect(state.classifyFire(minute: 3, at: morning.addingTimeInterval(600), calendar: calendar) == .new)
        // Minute 3's wake hasn't recorded it yet (the total is still 2) when iOS repeats it.
        #expect(state.classifyFire(minute: 3, at: morning.addingTimeInterval(601), calendar: calendar) == .repeatSkipped)
        #expect(state.totalMinute == 2)
        #expect(state.classifyFire(minute: 4, at: morning.addingTimeInterval(602), calendar: calendar) == .new)
    }

    @Test func tenRepeatWakesWithNoNewMinuteMakeOneNoteADay() {
        var state = state(after: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10])
        var notes = 0
        for wake in 1...25 {
            #expect(state.classifyFire(minute: 3, at: morning.addingTimeInterval(Double(600 + 60 * wake)),
                                       calendar: calendar) == .repeatWithWake)
            if state.onlyRepeats() { notes += 1 }
            if wake == 9 { #expect(notes == 0) }
        }
        #expect(notes == 1)
    }

    @Test func aNewMinuteStartsTheRepeatWakesOver() {
        var state = state(after: [1, 2])
        for wake in 1...9 {
            _ = state.classifyFire(minute: 1, at: morning.addingTimeInterval(Double(60 + 60 * wake)), calendar: calendar)
        }
        #expect(state.classifyFire(minute: 3, at: morning.addingTimeInterval(700), calendar: calendar) == .new)
        _ = state.classifyFire(minute: 1, at: morning.addingTimeInterval(800), calendar: calendar)
        let noted = state.onlyRepeats()
        #expect(!noted)
    }

    @Test func aCountRestartedBelowOursStillWakesOnceAMinute() {
        var state = state(after: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10])
        // iOS counts from 1 again, one fire a minute of use, with no registration to calibrate it.
        let verdicts = (1...5).map { minute in
            state.classifyFire(minute: minute, at: morning.addingTimeInterval(Double(600 + 60 * minute)), calendar: calendar)
        }
        #expect(verdicts == Array(repeating: .repeatWithWake, count: 5))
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
