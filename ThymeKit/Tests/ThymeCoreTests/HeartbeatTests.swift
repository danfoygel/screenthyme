import Foundation
import Testing
@testable import ThymeCore

/// The heartbeat that goes with every upload: what the extension copies from the app's, when one goes, and what
/// parents' phones read from it, from kids' phones on older builds too.
struct HeartbeatTests {
    func heartbeat(at date: Date, appAt: Date? = nil, receipt: PolicyReceipt? = nil) -> Heartbeat {
        Heartbeat(kidID: testKid.id, at: date, source: .fire, authStatus: HealthEvaluator.dataAccessStatus,
                  activeActivities: ["a"], expectedActivities: ["a"], appVersion: "1", backlogCount: 0, lastFireAt: nil,
                  appAt: appAt, receipt: receipt)
    }

    func energy(at date: Date) -> EnergyReport {
        EnergyReport(kidID: testKid.id, day: testDay, updatedAt: date, deviceModel: "", monitor: EnergyUsage(),
                     app: EnergyUsage())
    }

    func receipt(at date: Date) -> PolicyReceipt {
        PolicyReceipt(kidID: testKid.id, at: date, policyUpdatedAt: date, policyReceivedAt: date, grants: [])
    }

    // MARK: - The extension's

    @Test func extensionCopiesWhatOnlyTheAppCanRead() {
        var app = heartbeat(at: at(8, 0))
        app.appAt = at(8, 0)
        app.batteryLevel = 0.9
        app.backgroundRefresh = .allowed
        app.cellularData = .denied
        app.bluetooth = .allowed
        app.localNetwork = .notAsked
        app.iCloud = .allowed
        app.location = .allowed
        app.notifications = .denied
        app.lastParentUnlock = ParentUnlock(by: "Mom", at: at(7, 0), minutes: 15)
        app.wife360Fetch = .after(nil, at: at(7, 30), outcome: "3 places", worked: true, places: 3)

        var own = heartbeat(at: at(10, 0))
        own.authStatus = ""
        own.batteryLevel = 0.4
        own.activeActivities = ["a", "b"]
        own.backlogCount = 7
        own.lowPowerMode = false
        own.copyAppFields(from: app)

        #expect(own.authStatus == app.authStatus)
        for permission in DevicePermission.allCases {
            #expect(permission.state(in: own) == permission.state(in: app), "\(permission)")
        }
        #expect(own.lastParentUnlock == app.lastParentUnlock)
        #expect(own.wife360Fetch == app.wife360Fetch)
        // Its own readings stay, and it says how old the copied ones are.
        #expect(own.at == at(10, 0))
        #expect(own.appAt == at(8, 0))
        #expect(own.batteryLevel == 0.4)
        #expect(own.activeActivities == ["a", "b"])
        #expect(own.backlogCount == 7)
        #expect(own.lowPowerMode == false)
    }

    /// Low Power Mode reports Background App Refresh as off. Once it ends, a copy of that isn't a switch turned off.
    @Test func backgroundRefreshReadInLowPowerModeIsNotCopied() {
        var app = heartbeat(at: at(8, 0), appAt: at(8, 0))
        app.lowPowerMode = true
        app.backgroundRefresh = .denied
        var own = heartbeat(at: at(10, 0))
        own.lowPowerMode = false
        own.copyAppFields(from: app)
        #expect(own.backgroundRefresh == nil)
        #expect(HealthEvaluator.issues(latest: own, lastFireAt: nil, now: at(10, 1), calendar: utc).isEmpty)

        // Off with Low Power Mode off is the switch.
        app.lowPowerMode = false
        own.copyAppFields(from: app)
        #expect(HealthEvaluator.issues(latest: own, lastFireAt: nil, now: at(10, 1), calendar: utc)
                == [.permissionDenied(.backgroundRefresh)])
    }

    // MARK: - When one goes

    @Test func anUploadWithNothingToSendSendsOneOnlyEveryFifteenMinutes() {
        #expect(HeartbeatFile().isDue(now: at(9, 0)))
        let file = HeartbeatFile(sentAt: at(9, 0))
        #expect(!file.isDue(now: at(9, 0)))
        #expect(!file.isDue(now: at(9, 14)))
        #expect(file.isDue(now: at(9, 15)))
        #expect(file.isDue(now: at(8, 0)))  // the clock was set back
    }

    @Test func onlyUseAnEarlierUploadLeftBehindWaits() {
        func sample(_ reported: Date?, end: Date) -> UsageSample {
            UsageSample(id: UUID(), kidID: testKid.id, itemID: UUID(), day: testDay, start: at(8, 0), end: end, seconds: 30,
                        reportedAt: reported)
        }
        let samples = [sample(at(9, 1), end: at(9, 1)),           // this minute's
                       sample(at(9, 2), end: at(8, 59)),          // found just now, of an earlier hour
                       sample(at(8, 50), end: at(8, 50)),         // didn't go with the last heartbeat
                       sample(nil, end: at(8, 40))]
        #expect(HeartbeatFile(sentAt: at(9, 0)).leftBehind(samples) == 2)
        #expect(HeartbeatFile().leftBehind(samples) == 4)
    }

    // MARK: - What parents read

    /// A phone uploading since early morning without a heartbeat was "Offline since" last night's.
    @Test func anOlderBuildsEnergyReportCountsAsHeardFrom() {
        let old = heartbeat(at: at(0, 0))
        func issues(_ energy: EnergyReport?) -> [HealthIssue] {
            HealthEvaluator.issues(latest: old, lastFireAt: nil, energy: energy, now: at(7, 6), calendar: utc)
        }
        #expect(issues(nil) == [.stale(since: at(0, 0))])
        #expect(issues(energy(at: at(6, 54))).isEmpty)
        #expect(issues(energy(at: at(3, 0))) == [.stale(since: at(3, 0))])
        #expect(HealthEvaluator.lastHeard(latest: old, lastFireAt: at(5, 0), energy: energy(at: at(3, 0))) == at(5, 0))
    }

    @Test func aHeartbeatWithEveryUploadIsWhenThePhoneWasHeardFrom() {
        let new = heartbeat(at: at(9, 0), appAt: at(6, 0))
        #expect(HealthEvaluator.lastHeard(latest: new, lastFireAt: at(9, 30), energy: energy(at: at(9, 45))) == at(9, 0))
        #expect(HealthEvaluator.lastHeard(latest: nil, lastFireAt: at(9, 30)) == at(9, 30))
        #expect(HealthEvaluator.lastHeard(latest: nil, lastFireAt: nil) == nil)
    }

    @Test func theNewerReceiptCounts() {
        let carried = heartbeat(at: at(9, 0), appAt: at(9, 0), receipt: receipt(at: at(8, 0)))
        // A phone on an older build sends only the record.
        #expect(PolicyReceipt.latest(heartbeat: heartbeat(at: at(9, 0)), record: receipt(at: at(7, 0)))?.at == at(7, 0))
        #expect(PolicyReceipt.latest(heartbeat: carried, record: nil)?.at == at(8, 0))
        #expect(PolicyReceipt.latest(heartbeat: carried, record: receipt(at: at(7, 0)))?.at == at(8, 0))
        #expect(PolicyReceipt.latest(heartbeat: carried, record: receipt(at: at(8, 30)))?.at == at(8, 30))
        #expect(PolicyReceipt.latest(heartbeat: nil, record: nil) == nil)
    }

    @Test func roundTripsAndDecodesFromOlderBuilds() throws {
        let new = heartbeat(at: at(9, 0), appAt: at(8, 0), receipt: receipt(at: at(8, 0)))
        let data = try JSONEncoder.thyme.encode(new)
        #expect(try JSONDecoder.thyme.decode(Heartbeat.self, from: data) == new)
        var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["appAt"] = nil
        json["receipt"] = nil
        let old = try JSONDecoder.thyme.decode(Heartbeat.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(!old.isWithEveryUpload)
        #expect(old.receipt == nil)
    }
}
