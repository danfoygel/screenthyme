import Foundation
import Testing
@testable import ThymeCore

struct UploadHealthTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    func minute(_ n: Int) -> Date { start.addingTimeInterval(TimeInterval(n * 60)) }

    @Test func aFailureIsNotedWithItsStepAndError() {
        var health = UploadHealth()
        let note = health.failed(.extension, step: "samples", records: 12, kind: "CKErrorDomain 4",
                                 detail: "Network Failure", at: start)
        #expect(note == "upload failed at samples (12 records, extension): Network Failure")
        #expect(health.failures == 1)
        #expect(health.failingSince == start)
    }

    @Test func theSameFailureIsNotedAgainOnlyAfterTheInterval() {
        var health = UploadHealth()
        #expect(health.failed(.extension, step: "samples", records: 1, kind: "k", detail: "a", at: minute(0)) != nil)
        for n in 1..<15 {
            // A different detail (a new pointer in the description) is still the same failure.
            #expect(health.failed(.extension, step: "samples", records: n, kind: "k", detail: "b\(n)", at: minute(n)) == nil)
        }
        let again = health.failed(.extension, step: "samples", records: 16, kind: "k", detail: "c", at: minute(15))
        #expect(again == "upload failed at samples (16 records, extension): c; 16 failures in 15 min")
    }

    @Test func aChangedStepKindOrCallerIsNotedAtOnce() {
        var health = UploadHealth()
        _ = health.failed(.extension, step: "samples", records: 1, kind: "k", detail: "a", at: minute(0))
        #expect(health.failed(.extension, step: "new items", records: 1, kind: "k", detail: "a", at: minute(1)) != nil)
        #expect(health.failed(.extension, step: "new items", records: 1, kind: "j", detail: "a", at: minute(2)) != nil)
        #expect(health.failed(.app, step: "new items", records: 1, kind: "j", detail: "a", at: minute(3)) != nil)
        #expect(health.failures == 4)
    }

    @Test func failuresThatTakeTurnsAreEachNotedOnceAnInterval() {
        var health = UploadHealth()
        var notes: [String] = []
        for n in 0..<15 {
            // Each wake: the extension stops waiting at samples, then the same upload fails there.
            if let note = health.timedOut(.extension, step: "samples", records: 1, after: 3, at: minute(n)) {
                notes.append(note)
            }
            if let note = health.failed(.extension, step: "samples", records: 1, kind: "CKErrorDomain 4", detail: "a",
                                        counted: true, at: minute(n).addingTimeInterval(20)) {
                notes.append(note)
            }
        }
        #expect(notes.count == 2)
        // Each upload counts once.
        #expect(health.failures == 15)
        #expect(health.timedOut(.extension, step: "samples", records: 1, after: 3, at: minute(15)) != nil)
    }

    @Test func theAppAndTheExtensionFailingInTurnAreEachNotedOnce() {
        var health = UploadHealth()
        var notes = 0
        for n in 0..<14 {
            let caller: UploadHealth.Caller = n.isMultiple(of: 2) ? .app : .extension
            if health.failed(caller, step: "samples", records: 1, kind: "k", detail: "a", at: minute(n)) != nil {
                notes += 1
            }
        }
        #expect(notes == 2)
        #expect(health.failures == 14)
    }

    @Test func aTimeoutSaysWhereTheUploadWas() {
        var health = UploadHealth()
        let note = health.timedOut(.extension, step: "samples", records: 140, after: 3, at: start)
        #expect(note == "upload not done after 3 s, at samples (140 records, extension)")
        #expect(health.summary { _ in "T" } == "failing since T, 1 time; last at T, samples (140 records, extension): not done after 3 s")
    }

    @Test func workingAgainIsNotedOnceAfterANotedFailure() {
        var health = UploadHealth()
        #expect(health.succeeded(.extension, at: minute(0)) == nil)
        _ = health.failed(.extension, step: "samples", records: 1, kind: "k", detail: "a", at: minute(1))
        _ = health.failed(.extension, step: "samples", records: 1, kind: "k", detail: "a", at: minute(2))
        #expect(health.succeeded(.app, at: minute(81)) == "upload worked again (app) after 2 failures in 80 min")
        #expect(health.failures == 0)
        #expect(health.failingSince == nil)
        #expect(health.lastSuccessAt == minute(81))
        #expect(health.succeeded(.extension, at: minute(82)) == nil)
    }

    @Test func aFlappingUploadIsNotedOnceAnInterval() {
        var health = UploadHealth()
        var notes: [String] = []
        for n in 0..<14 {
            let note = n.isMultiple(of: 2)
                ? health.failed(.extension, step: "samples", records: 1, kind: "k", detail: "a", at: minute(n))
                : health.succeeded(.extension, at: minute(n))
            if let note { notes.append(note) }
        }
        #expect(notes == ["upload failed at samples (1 records, extension): a",
                          "upload worked again (extension) after 1 failure in 1 min"])
    }

    @Test func theDetailIsCut() {
        var health = UploadHealth()
        _ = health.failed(.app, step: "fires", records: 1, kind: "k", detail: String(repeating: "x", count: 1000), at: start)
        #expect(health.lastFailure?.detail.count == UploadHealth.detailLimit)
    }

    @Test func theSummarySaysWhenItLastWorked() {
        var health = UploadHealth()
        #expect(health.summary { _ in "T" } == "none yet")
        _ = health.succeeded(.app, at: start)
        #expect(health.summary { _ in "T" } == "working, last at T")
    }

    @Test func itRoundTrips() throws {
        var health = UploadHealth()
        _ = health.failed(.extension, step: "samples", records: 3, kind: "k", detail: "a", at: start)
        let data = try JSONEncoder.thyme.encode(health)
        #expect(try JSONDecoder.thyme.decode(UploadHealth.self, from: data) == health)
    }
}
