import AppKit
import CloudKit
import ThymeCore

/// What the phones' `Shared/Sync/CloudRecords.swift` needs from `AppGroup`, which the Mac doesn't build.
enum AppGroup {
    static let cloudContainer = "iCloud.com.danfoygel.screenthyme"
}

struct FamilyLocation: Codable, Sendable, Hashable {
    var zoneName: String
    var ownerName: String
    var isOwner: Bool
}

/// Uploads the Mac's use as a test kid's (PLAN.md §20): its Kid record, items, samples and fires, as a kid's phone
/// does, to the family zone in this Mac's iCloud account (a parent's).
enum MacCloud {
    struct Upload: Sendable {
        var samples = 0
        var fires = 0
        var items = 0
    }

    /// The family zone: the owner's own, or the one shared with this account.
    static func findFamily() async throws -> FamilyLocation {
        let container = CKContainer(identifier: AppGroup.cloudContainer)
        if try await container.privateCloudDatabase.allRecordZones().contains(where: { $0.zoneID.zoneName == CloudStore.zoneName }) {
            return FamilyLocation(zoneName: CloudStore.zoneName, ownerName: CKCurrentUserDefaultName, isOwner: true)
        }
        guard let zone = try await container.sharedCloudDatabase.allRecordZones()
            .first(where: { $0.zoneID.zoneName == CloudStore.zoneName }) else {
            throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "No Family zone in this iCloud account"])
        }
        return FamilyLocation(zoneName: zone.zoneID.zoneName, ownerName: zone.zoneID.ownerName, isOwner: false)
    }

    /// Whether this build may use CloudKit: a build signed to run locally, without a provisioning profile, has no
    /// iCloud entitlement, and `CKContainer` would crash it. It then only tracks.
    static let isEntitled: Bool = {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        return SecTaskCopyValueForEntitlement(task, "com.apple.developer.icloud-services" as CFString, nil) != nil
    }()

    /// 2: samples cut at every fire (`MacUsage.samples`), not only at hours.
    static let samplesVersion = 2

    /// Everything not yet uploaded from today's and yesterday's spans, `open` included.
    @MainActor
    static func upload(open: [ForegroundSpan], now: Date = .now) async throws -> Upload {
        guard isEntitled else {
            throw CocoaError(.featureUnsupported, userInfo: [NSLocalizedDescriptionKey: "no iCloud entitlement (local build): tracking only"])
        }
        var state = MacStore.loadState()
        if state.family == nil {
            state.family = try await findFamily()
            MacStore.log("family zone: \(state.family!.isOwner ? "own" : "shared by \(state.family!.ownerName)")")
        }
        // Samples cut another way would sit beside the old ones, and parents' phones never drop a sample, but they do
        // drop a deleted kid: retire the test kid and start a new one.
        if let old = state.kid, state.samplesVersion != samplesVersion, let family = state.family {
            try await CloudStore(family: family).delete(recordNames: ["\(Kid.recordType).\(old.id.uuidString)"])
            MacStore.log("retired test kid \(old.id.uuidString.prefix(8)): samples are cut differently now")
            state = MacStore.State(family: family)
        }
        state.samplesVersion = samplesVersion
        if state.kid == nil {
            state.kid = Kid(displayName: "Mac", colorIndex: 3, deviceName: Host.current().localizedName ?? "Mac", isTest: true)
        }
        MacStore.save(state)
        guard let family = state.family, let kid = state.kid else { return Upload() }

        let today = DayKey(now)
        let days = [today.adding(days: -1), today]
        let spans = days.flatMap(MacStore.spans(on:)) + open
        let all = MacUsage.samples(spans, kid: kid.id).filter { days.contains($0.day) }
        let samples = all.filter { sample in state.samples[sample.id].map { abs($0 - sample.seconds) >= 1 } ?? true }
        var fires: [UsageFire] = []
        for day in days {
            fires += MacUsage.fires(spans, kid: kid.id, day: day).filter { $0.minute > state.fireMinutes[day.description] ?? 0 }
        }
        let items = newItems(spans, kid: kid.id, known: state.items)

        let store = CloudStore(family: family)
        var records: [CKRecord] = []
        if !state.kidUploaded { records.append(try kid.record(in: store.zoneID)) }
        records += try items.map { try $0.record(in: store.zoneID) }
        records += try samples.map { try $0.record(in: store.zoneID) }
        records += try fires.map { try $0.record(in: store.zoneID) }
        try await store.save(records: records)

        state.kidUploaded = true
        state.items.formUnion(items.map(\.id))
        for sample in samples { state.samples[sample.id] = sample.seconds }
        for fire in fires { state.fireMinutes[fire.day.description] = max(state.fireMinutes[fire.day.description] ?? 0, fire.minute) }
        // Only the last two days' samples can still change.
        let live = Set(all.map(\.id))
        state.samples = state.samples.filter { live.contains($0.key) }
        state.fireMinutes = state.fireMinutes.filter { key, _ in days.contains { $0.description == key } }
        MacStore.save(state)
        return Upload(samples: samples.count, fires: fires.count, items: items.count)
    }

    /// Items for apps and websites not uploaded yet, with each app's category (from its Info.plist), and the categories.
    @MainActor
    private static func newItems(_ spans: [ForegroundSpan], kid: UUID, known: Set<UUID>) -> [TrackedItem] {
        var items: [UUID: TrackedItem] = [:]
        for span in spans {
            let id = TrackedItem.id(kid: kid, kind: span.kind, identifier: span.identifier)
            guard !known.contains(id), items[id] == nil else { continue }
            var category: String?
            if span.kind == .app, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: span.identifier) {
                category = MacUsage.category(forApplicationCategory: Bundle(url: url)?.infoDictionary?["LSApplicationCategoryType"] as? String)
            }
            items[id] = TrackedItem(kidID: kid, kind: span.kind, identifier: span.identifier, name: span.name,
                                    category: category, firstSeen: span.start)
            if let category {
                let categoryID = TrackedItem.id(kid: kid, kind: .category, identifier: category)
                if !known.contains(categoryID), items[categoryID] == nil {
                    items[categoryID] = TrackedItem(kidID: kid, kind: .category, identifier: category, name: category,
                                                    firstSeen: span.start)
                }
            }
        }
        return Array(items.values)
    }
}
