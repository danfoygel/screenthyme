import Foundation
import Testing
@testable import ThymeCore

struct InspectionTests {
    let roblox = TrackedItem(kidID: testKid.id, kind: .app, identifier: "com.roblox.robloxmobile", name: "Roblox",
                             firstSeen: dayStart)

    @Test func annotateNamesKnownIDsAndLeavesTheRest() {
        let unknown = UUID()
        let text = #"{"blocked":["\#(roblox.id.uuidString.lowercased())","\#(unknown)"],"kid":"\#(testKid.id)"}"#
        let out = Inspection.annotate(text, names: [roblox.id: "Roblox", testKid.id: "Emma"])
        #expect(out.contains("\(roblox.id.uuidString.lowercased()) (Roblox)"))
        #expect(out.contains("\(testKid.id) (Emma)"))
        #expect(out.contains("\"\(unknown)\""))
        #expect((try? JSONSerialization.jsonObject(with: Data(out.utf8))) != nil)
    }

    @Test func mirrorKeepsTheReadablePartsOfASnapshot() throws {
        // A snapshot as FamilyData writes it, with policies in a shape this build can't read.
        let kids = try JSONEncoder.thyme.encode([testKid.id: testKid])
        let items = try JSONEncoder.thyme.encode([roblox.id: roblox])
        let json = #"{"version":21,"kids":\#(String(decoding: kids, as: UTF8.self)),"items":\#(String(decoding: items, as: UTF8.self)),"policies":[1,2],"rules":[]}"#
        let mirror = try JSONDecoder.thyme.decode(Inspection.Mirror.self, from: Data(json.utf8))
        #expect(mirror.version == 21)
        #expect(mirror.kids[testKid.id]?.displayName == "Emma")
        #expect(mirror.names[roblox.id] == "Roblox")
        #expect(mirror.policies.isEmpty)
        #expect(mirror.unreadable == ["policies"])
    }

    @Test func mirrorTakesTheNewerHeartbeatFromItsOwnFile() throws {
        func beat(_ hour: Int) -> Heartbeat {
            Heartbeat(kidID: testKid.id, at: at(hour, 0), source: .fire, authStatus: "", activeActivities: [],
                      expectedActivities: [], appVersion: "1", backlogCount: 0, lastFireAt: nil)
        }
        let json = #"{"version":38,"heartbeats":\#(String(decoding: try JSONEncoder.thyme.encode([testKid.id: beat(9)]), as: UTF8.self))}"#
        var mirror = try JSONDecoder.thyme.decode(Inspection.Mirror.self, from: Data(json.utf8))
        mirror.addHeartbeats(try JSONEncoder.thyme.encode([testKid.id: beat(10)]))
        #expect(mirror.heartbeats[testKid.id]?.at == at(10, 0))
        // One left from before the snapshot was last written changes nothing.
        mirror.addHeartbeats(try JSONEncoder.thyme.encode([testKid.id: beat(8)]))
        #expect(mirror.heartbeats[testKid.id]?.at == at(10, 0))
        mirror.addHeartbeats(Data("?".utf8))
        #expect(mirror.unreadable == [Inspection.Mirror.heartbeatsFile])
    }
}

/// `thyme-inspect limits` and `samples` on a small kid phone: a Social limit used up, with a grant letting Instagram
/// through, and an all-apps limit; one refetched sample.
struct LimitReportTests {
    let kid = testKid.id
    let instagram = TrackedItem(kidID: testKid.id, kind: .app, identifier: "com.burbn.instagram", name: "Instagram",
                                category: "Social", firstSeen: dayStart)
    let snapchat = TrackedItem(kidID: testKid.id, kind: .app, identifier: "com.toyopagroup.picaboo", name: "Snapchat",
                               category: "Social", firstSeen: dayStart)
    let messages = TrackedItem(kidID: testKid.id, kind: .app, identifier: "com.apple.MobileSMS", name: "Messages",
                               category: "Social", firstSeen: dayStart)
    let screenThyme = TrackedItem(kidID: testKid.id, kind: .app, identifier: "com.danfoygel.screenthyme",
                                  name: "ScreenThyme", category: "Productivity", firstSeen: dayStart)
    let social = TrackedItem(kidID: testKid.id, kind: .category, identifier: "Social", name: "Social", firstSeen: dayStart)
    let socialLimit = AppLimit(name: "Social", items: [], minutes: 30)
    let dailyLimit = AppLimit(name: "Daily", items: [], allApps: true, minutes: 120)

    var items: [TrackedItem] { [instagram, snapchat, messages, screenThyme, social] }

    func sample(_ item: TrackedItem, _ start: Date, _ seconds: Double, reported: Date) -> UsageSample {
        UsageSample(id: UUID(), kidID: kid, itemID: item.id, day: testDay, start: start, end: reported, seconds: seconds,
                    reportedAt: reported)
    }

    var samples: [UsageSample] {
        [sample(instagram, at(12, 0), 600, reported: at(12, 20)),
         // A refetch: the same start, holding the first's seconds again.
         sample(instagram, at(12, 0), 900, reported: at(12, 30)),
         sample(snapchat, at(12, 40), 600, reported: at(12, 50)),
         sample(instagram, at(13, 0), 600, reported: at(13, 10))]
    }

    var files: Inspection.LimitReport.Files {
        var social = socialLimit
        social.items = [self.social.id]
        let policy = Policy(kidID: kid, alwaysAllowed: [messages.id], limits: [social, dailyLimit])
        var state = EnforcementDayState(day: testDay)
        let asked = TimeRequest(kidID: kid, itemID: instagram.id, reason: .limit(social.id), minutes: 10, at: at(13, 0))
        let grant = TimeGrant(request: asked, approved: true, minutes: 10, at: at(13, 1), by: "Dad")
        state.grants = [AppliedGrant(grant: grant, appliedAt: at(13, 2), baselineSeconds: 1200)]
        state.limitFires[social.id] = 30
        let declined = TimeGrant(request: TimeRequest(kidID: kid, itemID: snapchat.id, reason: .limit(social.id),
                                                      minutes: 15, at: at(13, 20)),
                                 approved: false, minutes: nil, at: at(13, 21), by: "Mom")
        let hour = String(Int(at(12, 0).timeIntervalSince1970))
        let snapshot = Inspection.UsageHours(day: testDay, at: at(13, 58), hours: [hour: [
            "app:com.burbn.instagram": 1500, "app:com.toyopagroup.picaboo": 600, "app:com.apple.MobileSMS": 900,
            "app:com.danfoygel.screenthyme": 300,
        ]])
        var applied = EnforcementPlan()
        applied.exhaustedLimits = [social.id]
        applied.used = [social.id: 34, dailyLimit.id: 34]
        applied.budgets = [social.id: 30, dailyLimit.id: 120]
        return Inspection.LimitReport.Files(
            policy: policy, items: items, state: state, applied: Inspection.AppliedPlan(plan: applied, at: at(13, 55)),
            snapshot: snapshot, samples: [testDay: samples], grants: [grant, declined],
            reached: [LimitReached(kidID: kid, limitID: social.id, name: "Social", minutes: 30, at: at(13, 0))])
    }

    func block(_ lines: [String], _ name: String) -> String {
        guard let start = lines.firstIndex(where: { $0.hasPrefix("\(name) ·") }) else { return "" }
        let end = lines[(start + 1)...].firstIndex(of: "") ?? lines.endIndex
        return lines[start..<end].joined(separator: "\n")
    }

    @Test func limitsAreWorkedOutByThePlanner() throws {
        let lines = try Inspection.LimitReport.lines(files, now: at(14, 0), calendar: utc)
        #expect(lines[0].contains("3 samples (1 refetched left out)"))
        let social = block(lines, "Social")
        // Instagram 1500 s and Snapchat 600 s; Messages is Always Allowed. The samples' refetch counts once.
        #expect(social.contains("Used: 35 min (2100 s) by Apple's totals"))
        #expect(social.contains("35 min (2100 s) from samples"))
        #expect(social.contains("Instagram 1500 s · Snapchat 600 s"))
        #expect(social.contains("Budget: 30 min"))
        #expect(social.contains("approved by Dad: 10 min for Instagram"))
        #expect(social.contains("applied") && social.contains("at 1200 s used, time left"))
        #expect(social.contains("declined by Mom: Snapchat"))
        #expect(social.contains("iOS's event: fired at 30 min"))
        #expect(social.contains("Exhausted: yes (recomputed: 35 of 30 min) · plan applied: yes (34 of 30 min)"))
        #expect(social.contains("Messages (Always Allowed)"))
        #expect(social.contains("Instagram (granted, time left)"))
        #expect(social.contains("at 30 min"))

        let daily = block(lines, "Daily")
        #expect(daily.contains("counts all apps"))
        // ScreenThyme never counts toward all apps; Messages is Always Allowed.
        #expect(daily.contains("Used: 35 min (2100 s)"))
        #expect(daily.contains("Exhausted: no (recomputed: 35 of 120 min)"))
        #expect(daily.contains("ScreenThyme (never blocked)"))
        #expect(daily.contains("Reached: not today"))
    }

    @Test func oneLimitByName() throws {
        let lines = try Inspection.LimitReport.lines(files, limit: "daily", now: at(14, 0), calendar: utc)
        #expect(block(lines, "Social").isEmpty)
        #expect(!block(lines, "Daily").isEmpty)
        #expect(throws: (any Error).self) { try Inspection.LimitReport.lines(files, limit: "nope", calendar: utc) }
    }

    @Test func anEarlierDayCountsItsSamples() throws {
        let lines = try Inspection.LimitReport.lines(files, day: testDay.adding(days: -1, calendar: utc), calendar: utc)
        #expect(lines[0].contains("0 samples") && lines[0].contains("no enforcement state for this day"))
        #expect(block(lines, "Social").contains("from samples (no Apple's totals for this day)"))
    }

    @Test func withoutTodaysTotalsThePhoneCountsNothing() throws {
        // Just after midnight, or before the Sampler's first fetch: Apple's totals are still the day before's.
        var files = files
        files.snapshot?.day = testDay.adding(days: -1, calendar: utc)
        let lines = try Inspection.LimitReport.lines(files, now: at(14, 0), calendar: utc)
        let social = block(lines, "Social")
        #expect(social.contains("Used: 0 min (0 s): the phone counts nothing"))
        #expect(social.contains("35 min (2100 s) from samples"))
        #expect(social.contains("Instagram 1500 s · Snapchat 600 s"))
        #expect(social.contains("Exhausted: no (recomputed: 0 of 30 min)"))
    }

    @Test func loadsAPulledGroup() throws {
        let group = FileManager.default.temporaryDirectory.appending(path: "limit-report-\(UUID())")
        defer { try? FileManager.default.removeItem(at: group) }
        let files = files
        try FileManager.default.createDirectory(at: group, withIntermediateDirectories: true)
        func write<T: Encodable>(_ value: T, _ path: String) throws {
            try JSONEncoder.thyme.encode(value).write(to: group.appending(path: path))
        }
        try write(files.policy, "policy.json")
        try write(files.items, "items.json")
        try write(files.state, "enforcement-state.json")
        try write(files.applied, "enforcement.json")
        try write(files.snapshot, "sampler-snapshot.json")
        try JSONLinesFile<UsageSample>(url: group.appending(path: "Outbox/Samples/samples-\(testDay).jsonl"))
            .append(contentsOf: samples)
        try JSONLinesFile<TimeGrant>(url: group.appending(path: "grants.jsonl")).append(contentsOf: files.grants)
        try JSONLinesFile<LimitReached>(url: group.appending(path: "Outbox/limits-reached.jsonl"))
            .append(contentsOf: files.reached)

        let loaded = try Inspection.LimitReport.Files.load(group: group)
        #expect(loaded.samples[testDay]?.count == 4)
        #expect(loaded.latestDay(calendar: utc) == testDay)
        #expect(try Inspection.LimitReport.lines(loaded, now: at(14, 0), calendar: utc)
            == Inspection.LimitReport.lines(files, now: at(14, 0), calendar: utc))
        #expect(throws: (any Error).self) {
            try Inspection.LimitReport.Files.load(group: group.appending(path: "Outbox"))
        }
    }

    @Test func samplesMarkTheOnesSharingAStart() {
        let names = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let lines = Inspection.sampleLines(samples, items: names, matching: "insta", calendar: utc)
        #expect(lines.count == 4)
        #expect(lines[0].hasPrefix("Instagram (com.burbn.instagram) · samples: 3 · 1500 s (25 min), 2100 s with the dropped ones"))
        #expect(lines[1].contains("same start ×2, dropped (refetch)") && lines[1].contains("total 0 s"))
        #expect(lines[2].contains("same start ×2, kept") && lines[2].contains("total 900 s"))
        #expect(lines[3].contains("total 1500 s") && !lines[3].contains("same start"))
        #expect(Inspection.sampleLines(samples, items: names, matching: snapchat.id.uuidString.prefix(6).lowercased(),
                                       calendar: utc).count == 2)
    }
}
