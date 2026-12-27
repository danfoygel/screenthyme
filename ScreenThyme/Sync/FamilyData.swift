import CloudKit
import Foundation
import Observation
import ThymeCore

/// Records decoded from one fetch (or produced locally by the replay tool).
struct IngestBatch: Sendable {
    var kids: [Kid] = []
    var items: [TrackedItem] = []
    var epochs: [LadderEpoch] = []
    var fires: [UsageFire] = []
    var samples: [UsageSample] = []
    var heartbeats: [Heartbeat] = []
    var alerts: [AlertRecord] = []
    var rules: [Rule] = []
    var pings: [Ping] = []
    var energy: [EnergyReport] = []
    var pickups: [PickupReport] = []
    var policies: [Policy] = []
    var policyChanges: [PolicyChange] = []
    var requests: [TimeRequest] = []
    var grants: [TimeGrant] = []
    var extraMinutes: [ExtraMinuteUse] = []
    var limitsReached: [LimitReached] = []
    var limitGoalDays: [LimitGoalDay] = []
    var linkKeys: [LinkKey] = []
    var placeEvents: [PlaceEvent] = []
    var familyPlaces: [FamilyPlaces] = []
    var appIcons: [AppIcon] = []
    var receipts: [PolicyReceipt] = []
    var appNames: [AppNames] = []
    var appLookChanges: [AppLookChange] = []
    var parentPhones: [ParentPhone] = []
    var phoneBuilds: [PhoneBuild] = []
    var appSummaries: [AppSummary] = []
    var familyPolicies: [FamilyPolicy] = []
    var deletedRecordNames: [String] = []
    /// The fetched records as CloudKit sent them, for the mirror's `RawRecordLog`.
    var raw: [RawRecord] = []
    /// The oldest and newest change dates of the fetched records: how far a re-fetch has come (`RebuildProgress`).
    var changedFrom: Date?
    var changedThrough: Date?

    /// A fetched record: decoded, and kept as it came.
    mutating func add(_ record: CKRecord) {
        if let changed = record.modificationDate {
            changedFrom = min(changedFrom ?? changed, changed)
            changedThrough = max(changedThrough ?? changed, changed)
        }
        guard let payload = record["payload"] as? Data else { return }
        raw.append(RawRecord(name: record.recordID.recordName, type: record.recordType, payload: payload))
        add(type: record.recordType, payload: payload)
    }

    mutating func addDeletion(_ recordName: String) {
        deletedRecordNames.append(recordName)
        raw.append(.deletion(recordName))
    }

    /// Decodes a record's payload (from CloudKit, or kept in the `RawRecordLog`); other types are skipped.
    mutating func add(type: String, payload: Data) {
        switch type {
        case Kid.recordType: Kid.decode(payload: payload).map { kids.append($0) }
        case TrackedItem.recordType: TrackedItem.decode(payload: payload).map { items.append($0) }
        case LadderEpoch.recordType: LadderEpoch.decode(payload: payload).map { epochs.append($0) }
        case UsageFire.recordType: UsageFire.decode(payload: payload).map { fires.append($0) }
        case UsageSample.recordType: UsageSample.decode(payload: payload).map { samples.append($0) }
        case Heartbeat.recordType: Heartbeat.decode(payload: payload).map { heartbeats.append($0) }
        case AlertRecord.recordType: AlertRecord.decode(payload: payload).map { alerts.append($0) }
        case Rule.recordType: Rule.decode(payload: payload).map { rules.append($0) }
        case Ping.recordType: Ping.decode(payload: payload).map { pings.append($0) }
        case EnergyReport.recordType: EnergyReport.decode(payload: payload).map { energy.append($0) }
        case PickupReport.recordType: PickupReport.decode(payload: payload).map { pickups.append($0) }
        case Policy.recordType: Policy.decode(payload: payload).map { policies.append($0) }
        case PolicyChange.recordType: PolicyChange.decode(payload: payload).map { policyChanges.append($0) }
        case TimeRequest.recordType: TimeRequest.decode(payload: payload).map { requests.append($0) }
        case TimeGrant.recordType: TimeGrant.decode(payload: payload).map { grants.append($0) }
        case ExtraMinuteUse.recordType: ExtraMinuteUse.decode(payload: payload).map { extraMinutes.append($0) }
        case LimitReached.recordType: LimitReached.decode(payload: payload).map { limitsReached.append($0) }
        case LimitGoalDay.recordType: LimitGoalDay.decode(payload: payload).map { limitGoalDays.append($0) }
        case LinkKey.recordType: LinkKey.decode(payload: payload).map { linkKeys.append($0) }
        case PlaceEvent.recordType: PlaceEvent.decode(payload: payload).map { placeEvents.append($0) }
        case FamilyPlaces.recordType: FamilyPlaces.decode(payload: payload).map { familyPlaces.append($0) }
        case AppIcon.recordType: AppIcon.decode(payload: payload).map { appIcons.append($0) }
        case PolicyReceipt.recordType: PolicyReceipt.decode(payload: payload).map { receipts.append($0) }
        case AppNames.recordType: AppNames.decode(payload: payload).map { appNames.append($0) }
        case AppLookChange.recordType: AppLookChange.decode(payload: payload).map { appLookChanges.append($0) }
        case ParentPhone.recordType: ParentPhone.decode(payload: payload).map { parentPhones.append($0) }
        case PhoneBuild.recordType: PhoneBuild.decode(payload: payload).map { phoneBuilds.append($0) }
        case AppSummary.recordType: AppSummary.decode(payload: payload).map { appSummaries.append($0) }
        case FamilyPolicy.recordType: FamilyPolicy.decode(payload: payload).map { familyPolicies.append($0) }
        default: break
        }
    }

    /// Decodes what a `RawRecordLog` holds.
    static func decoding(_ records: [RawRecord]) -> IngestBatch {
        var batch = IngestBatch()
        for record in records {
            if let type = record.type, let payload = record.payload { batch.add(type: type, payload: payload) }
        }
        return batch
    }

    /// Adds another batch's records after this one's.
    mutating func append(_ other: IngestBatch) {
        kids += other.kids
        items += other.items
        epochs += other.epochs
        fires += other.fires
        samples += other.samples
        heartbeats += other.heartbeats
        alerts += other.alerts
        rules += other.rules
        pings += other.pings
        energy += other.energy
        pickups += other.pickups
        policies += other.policies
        policyChanges += other.policyChanges
        requests += other.requests
        grants += other.grants
        extraMinutes += other.extraMinutes
        limitsReached += other.limitsReached
        limitGoalDays += other.limitGoalDays
        linkKeys += other.linkKeys
        placeEvents += other.placeEvents
        familyPlaces += other.familyPlaces
        appIcons += other.appIcons
        receipts += other.receipts
        appNames += other.appNames
        appLookChanges += other.appLookChanges
        parentPhones += other.parentPhones
        phoneBuilds += other.phoneBuilds
        appSummaries += other.appSummaries
        familyPolicies += other.familyPolicies
        deletedRecordNames += other.deletedRecordNames
        raw += other.raw
        changedFrom = [changedFrom, other.changedFrom].compactMap { $0 }.min()
        changedThrough = [changedThrough, other.changedThrough].compactMap { $0 }.max()
    }

    var isEmpty: Bool {
        kids.isEmpty && items.isEmpty && epochs.isEmpty && fires.isEmpty && samples.isEmpty && heartbeats.isEmpty
            && alerts.isEmpty
            && rules.isEmpty && pings.isEmpty && energy.isEmpty && pickups.isEmpty && policies.isEmpty && policyChanges.isEmpty && requests.isEmpty && grants.isEmpty
            && extraMinutes.isEmpty && limitsReached.isEmpty && limitGoalDays.isEmpty && linkKeys.isEmpty && placeEvents.isEmpty && familyPlaces.isEmpty
            && appIcons.isEmpty && receipts.isEmpty
            && appNames.isEmpty && appLookChanges.isEmpty && parentPhones.isEmpty
            && phoneBuilds.isEmpty && appSummaries.isEmpty && familyPolicies.isEmpty
            && deletedRecordNames.isEmpty && raw.isEmpty
    }

    /// Without the records `FamilyData` keeps in files of their own (fires, samples, pickups and place events in day
    /// files, heartbeats) and the raw copies: what's left changes the mirror's snapshot.
    var forSnapshot: IngestBatch {
        var rest = self
        rest.heartbeats = []
        rest.fires = []
        rest.samples = []
        rest.pickups = []
        rest.placeEvents = []
        rest.raw = []
        return rest
    }
}

/// The local mirror of the family zone (PLAN.md §4.4). Fires are stored one file per kid per day and loaded lazily;
/// everything else is one small snapshot. Every fetched record is also kept as it came (`RawRecordLog`), so a build
/// that changes the stored types decodes them again instead of fetching the zone.
@MainActor @Observable
final class FamilyData {
    private struct Snapshot: Codable {
        /// Bump when stored types change: a snapshot of another version (or an unreadable one) is rebuilt from the
        /// raw records (`rebuildLocally`), or when those aren't whole, from the records outside day files fetched
        /// again by name (`rebuildByName`), else fetched again from scratch, shown meanwhile.
        static let currentVersion = 38
        var version = currentVersion
        /// The form of the records kept in day files (fires, samples, pickups, place events). Bump it when theirs
        /// changes: a rebuild whose raw records aren't whole then fetches the zone from scratch, instead of keeping
        /// the day files and fetching only the rest by name (`MirrorRebuild`). Nil in a snapshot from before it: 1.
        static let currentDayFilesVersion = 1
        /// The oldest snapshot version a rebuild can fetch by name from (`MirrorRebuild.allowsByName`). A bump that
        /// makes this build decode records older builds dropped (a new record type, say) raises it to its own
        /// `currentVersion`: those records can be in neither the old snapshot nor raw records that aren't whole, so the
        /// zone is fetched from scratch instead.
        static let rebuildByNameSince = 37
        var dayFilesVersion: Int? = currentDayFilesVersion
        var kids: [UUID: Kid] = [:]
        var items: [UUID: TrackedItem] = [:]
        var epochs: [UUID: LadderEpoch] = [:]
        var rules: [UUID: Rule] = [:]
        var alerts: [UUID: AlertRecord] = [:]
        var heartbeats: [UUID: Heartbeat] = [:]
        var lastFireAt: [UUID: Date] = [:]
        var pings: [UUID: Ping] = [:]
        var energy: [UUID: EnergyReport] = [:]
        var policies: [UUID: Policy] = [:]
        var policyChanges: [UUID: PolicyChange] = [:]
        var requests: [UUID: TimeRequest] = [:]
        var grants: [UUID: TimeGrant] = [:]
        var extraMinutes: [UUID: ExtraMinuteUse] = [:]
        var limitsReached: [UUID: LimitReached] = [:]
        /// Each day judged of the limits' goals, by id. Optional, so an older snapshot still opens.
        var limitGoalDays: [UUID: LimitGoalDay]?
        var familyPlaces: FamilyPlaces?
        /// Icons parents chose for apps and websites, by record id.
        var appIcons: [UUID: AppIcon] = [:]
        /// What each kid's phone has taken in, by kid, from the record of its own (`PolicyReceipt`): `receipt(kid:)`.
        var receipts: [UUID: PolicyReceipt] = [:]
        var appNames: AppNames?
        /// Parents' changes to apps' names and icons (`AppLookChange`), by id; optional, so an older snapshot still opens.
        var appLookChanges: [UUID: AppLookChange]?
        /// Each parent's phone, by its id (`ParentPhone`); optional so that a snapshot from before them still loads.
        var parentPhones: [UUID: ParentPhone]?
        /// Each family phone's build, by phone id (`BuildCheck`). Optional, so an older snapshot still opens.
        var phoneBuilds: [UUID: PhoneBuild]?
        /// What each app and website is, written by Apple Intelligence (`AppSummary`), by record id. Optional, so an
        /// older snapshot still opens.
        var appSummaries: [UUID: AppSummary]?
        /// The family's policies, deleted ones too, by id. Optional, so an older snapshot still opens.
        var familyPolicies: [UUID: FamilyPolicy]?
        /// Where builds before link-key.json kept the nearby link's secret; read once, to move it.
        var linkKey: LinkKey?
        /// A full re-fetch under way (`isRebuilding`), kept so that a relaunch resumes it.
        var rebuild: Rebuild?

        struct Rebuild: Codable {
            /// Whether the change token was dropped yet; after that the re-fetch resumes from the token saved after
            /// each page.
            var started = false
            /// Kids, rules and pings the re-fetch has seen. A fetch from scratch reports no deletions, so those still
            /// unseen at its end were deleted.
            var seen: Set<UUID> = []
            /// A build with another snapshot version took over the re-fetch: what earlier builds decoded is decoded
            /// again from the raw records once it ends. Optional, so an older snapshot still opens.
            var redecode: Bool?
            /// When the raw records aren't whole, the records outside day files may be fetched again by name, keeping
            /// the change token (`rebuildByName`, `MirrorRebuild.allowsByName`). Optional, so an older snapshot still
            /// opens (nil: fetch from scratch).
            var byName: Bool?
            /// How far it has come, for the Syncing notice. Optional, so an older snapshot still opens.
            var progress: RebuildProgress?
        }
    }

    private var snapshot = Snapshot()
    /// Bumped on every ingest so views that read fires through `fires(kid:day:)` re-render.
    private(set) var revision = 0
    @ObservationIgnored private let directory = URL.applicationSupportDirectory.appending(path: "FamilyData")
    @ObservationIgnored private lazy var fireStore = KidDayStore<UsageFire>(directory: directory.appending(path: "fires"))
    @ObservationIgnored private lazy var sampleStore = KidDayStore<UsageSample>(directory: directory.appending(path: "samples"))
    /// One pickup report per kid per day, the newest.
    @ObservationIgnored private lazy var pickupStore = KidDayStore<PickupReport>(directory: directory.appending(path: "pickups"))
    /// Where kids' phones were (PLAN.md §19), filed by the day each happened.
    @ObservationIgnored private lazy var placeEventStore = KidDayStore<PlaceEvent>(directory: directory.appending(path: "places"))
    /// When each kid's heartbeat (by record name) last went in `rawLog` (`rawToKeep`).
    @ObservationIgnored private var heartbeatsKeptAt: [String: Date] = [:]
    @ObservationIgnored private lazy var rawLog = RawRecordLog(directory: directory.appending(path: "raw"))

    var kids: [UUID: Kid] { snapshot.kids }
    /// Every kid's items, with the names parents gave them (`AppNames`) as nicknames: for showing, never for saving.
    private(set) var items: [UUID: TrackedItem] = [:]
    var epochs: [UUID: LadderEpoch] { snapshot.epochs }
    var rules: [UUID: Rule] { snapshot.rules }
    var alerts: [UUID: AlertRecord] { snapshot.alerts }
    var heartbeats: [UUID: Heartbeat] { snapshot.heartbeats }
    var lastFireAt: [UUID: Date] { snapshot.lastFireAt }
    var pings: [UUID: Ping] { snapshot.pings }
    var requests: [UUID: TimeRequest] { snapshot.requests }
    var grants: [UUID: TimeGrant] { snapshot.grants }
    /// What a kid's phone has taken in, by its heartbeat or, from an older build, the record of its own; nil from builds
    /// before receipts.
    func receipt(kid: UUID) -> PolicyReceipt? {
        PolicyReceipt.latest(heartbeat: snapshot.heartbeats[kid], record: snapshot.receipts[kid])
    }
    /// Off on a kid's phone: where kids' phones were is for parents only (PLAN.md §19).
    @ObservationIgnored var keepsPlaceEvents = true
    /// The family's places (PLAN.md §19): Wife360's once fetched, else those parents named in ScreenThyme before.
    var places: [Place] { wife360Places ?? snapshot.familyPlaces?.places ?? [] }
    /// The places parents named in ScreenThyme before places came from Wife360: the family zone's `FamilyPlaces`.
    var familyPlaces: FamilyPlaces? { snapshot.familyPlaces }
    /// Wife360's places as this phone last fetched them (`Wife360PlaceFetch`); nil before the first time. Not part of the
    /// mirror: it's kept in the app group's own file.
    var wife360Places: [Place]? = AppGroup.load(FamilyPlaces.self, from: AppGroup.wife360PlacesURL)?.places
    /// Each place named in ScreenThyme before to the Wife360 place where it was (`PlaceAliases`): its old events show
    /// at that place, and kids' schedules are moved to it. Empty until Wife360's places were fetched.
    var placeAliases: [UUID: UUID] {
        guard let wife360Places, let old = snapshot.familyPlaces?.places else { return [:] }
        return PlaceAliases.build(old: old, new: wife360Places)
    }
    /// Icons parents chose for apps and websites, for every kid (`AppCatalog` shows them).
    var appIcons: [UUID: AppIcon] { snapshot.appIcons }
    /// Names parents gave apps, websites and categories, for every kid.
    var appNames: AppNames { snapshot.appNames ?? AppNames() }
    /// Parents' changes to apps' names and icons, newest first: under the Alerts screen's Edits, for every kid.
    var appLookChanges: [AppLookChange] {
        (snapshot.appLookChanges ?? [:]).values.sorted { ($0.at, $0.id.uuidString) > ($1.at, $1.id.uuidString) }
    }
    /// Each parent's phone as it last said, this one's included once it has saved.
    var parentPhones: [UUID: ParentPhone] { snapshot.parentPhones ?? [:] }
    /// Each family phone's build, by phone id, this phone's own included.
    var phoneBuilds: [UUID: PhoneBuild] { snapshot.phoneBuilds ?? [:] }
    /// What each app and website is, for every kid, by record id (`AppSummary.id(for:items:)`).
    var appSummaries: [UUID: AppSummary] { snapshot.appSummaries ?? [:] }
    /// The family's policies (PLAN.md, "Family policies"), deleted ones too.
    var familyPolicies: FamilyPolicies { FamilyPolicies(snapshot.familyPolicies ?? [:]) }
    /// "One more minute" taken on kids' block pages.
    var extraMinutes: [UUID: ExtraMinuteUse] { snapshot.extraMinutes }
    /// Limits used up on kids' phones.
    var limitsReached: [UUID: LimitReached] { snapshot.limitsReached }
    /// The days judged of a kid's limits' goals, as the kid's phone judged them (PLAN.md "Adaptive goals").
    func limitGoalDays(for kid: UUID) -> [LimitGoalDay] {
        (snapshot.limitGoalDays ?? [:]).values.filter { $0.kidID == kid }
    }
    /// The nearby link's secret (PLAN.md §17), in its own file: a build from a branch without the link rewrites the
    /// snapshot without the fields it doesn't know, which dropped it once. Fetched by name when missing
    /// (`LinkKeyService`).
    private(set) var linkKey: LinkKey?
    @ObservationIgnored private let linkKeyURL = URL.applicationSupportDirectory.appending(path: "link-key.json")

    /// The kid's policy in force now (temporary changes that ended changed back, as on the kid's phone), or an empty
    /// one to start editing. Apps the kid's phone gave new tokens are named by those (`Policy.followingNewTokens`), so
    /// a save stores them.
    func policy(for kid: UUID, now: Date = Date()) -> Policy {
        snapshot.policies[kid]?.current(at: now).followingNewTokens(items: snapshot.items) ?? Policy(kidID: kid)
    }

    /// The family's custom category moves, from every kid's policy in force now (PLAN.md §15.14).
    var categoryMoves: FamilyCategoryMoves {
        FamilyCategoryMoves(policies: snapshot.policies.keys.map { policy(for: $0) }, items: snapshot.items)
    }

    /// The family's category names and its own categories, from every kid's policy in force now (PLAN.md §15.14).
    var categoryFamily: FamilyCategories {
        FamilyCategories(policies: snapshot.policies.keys.map { policy(for: $0) })
    }

    /// As saved: with temporary changes that ended, until the next save drops them.
    func storedPolicy(for kid: UUID) -> Policy? {
        snapshot.policies[kid]
    }

    /// The kid's policy as it was at `date`, from the change history; nil before the first.
    func storedPolicy(for kid: UUID, at date: Date) -> Policy? {
        PolicyChange.policy(at: date, changes: snapshot.policyChanges.values.filter { $0.kidID == kid },
                            current: storedPolicy(for: kid))
    }

    /// Saved policies, temporary changes changing back (those still to come too) and answered requests for more time,
    /// oldest first.
    func policyHistory(for kid: UUID) -> [PolicyHistoryEntry] {
        let saves = snapshot.policyChanges.values.filter { $0.kidID == kid }
        let changes = saves.map(PolicyHistoryEntry.change)
        let reverts = PolicyRevert.all(changes: Array(saves), current: storedPolicy(for: kid)).map(PolicyHistoryEntry.revert)
        let grants = snapshot.grants.values.filter { $0.kidID == kid }.map(PolicyHistoryEntry.grant)
        return (changes + reverts + grants).sorted { ($0.at, $0.id.uuidString) < ($1.at, $1.id.uuidString) }
    }

    /// Every kid's saved policies and temporary changes changing back (those still to come too), newest first: the
    /// Alerts screen's Edits. Answers to requests are under its Requests.
    func familyHistory() -> [PolicyHistoryEntry] {
        snapshot.kids.keys.flatMap { policyHistory(for: $0) }
            .filter { if case .grant = $0 { false } else { true } }
            .sorted { ($0.at, $0.id.uuidString) > ($1.at, $1.id.uuidString) }
    }

    /// Where a kid's request stands at `now`: open, answered, or expired with no answer at the end of its day.
    func state(of request: TimeRequest, now: Date = Date()) -> TimeRequest.State {
        request.state(answer: snapshot.grants[request.id], now: now)
    }

    /// Kids' requests a parent (or the kid, self-approving) has answered, and those that expired unanswered, newest
    /// first.
    func closedRequests(now: Date = Date()) -> [TimeRequest] {
        snapshot.requests.values.filter { state(of: $0, now: now) != .open }.sorted { $0.at > $1.at }
    }

    /// Today's requests no parent has answered yet, newest first. An earlier day's have expired: the kid's phone no
    /// longer fetches their answers.
    func openRequests(now: Date = Date()) -> [TimeRequest] {
        snapshot.requests.values.filter { state(of: $0, now: now) == .open }.sorted { $0.at > $1.at }
    }

    /// The kid phone's last sent energy report.
    func latestEnergyReport(for kid: UUID) -> EnergyReport? {
        snapshot.energy.values.filter { $0.kidID == kid }.max { $0.updatedAt < $1.updatedAt }
    }

    /// Newest day first.
    func energyReports(for kid: UUID) -> [EnergyReport] {
        snapshot.energy.values.filter { $0.kidID == kid }.sorted { $0.day > $1.day }
    }

    var sortedKids: [Kid] {
        snapshot.kids.values.sorted { ($0.isTest ? 1 : 0, $0.displayName) < ($1.isTest ? 1 : 0, $1.displayName) }
    }

    /// A full re-fetch of the family zone is under way: kids, policies and rules may be missing or out of date until
    /// it ends, so nothing a parent saves may be built from them.
    var isRebuilding: Bool { snapshot.rebuild != nil || sampleRebuild != nil }

    /// Simulator screenshots only (`-addTestRebuild`): a made-up re-fetch, for this launch, never saved.
    private var sampleRebuild: RebuildProgress?

    /// A re-fetch about 40% through, at two seconds a page, for the Syncing notice's screenshot.
    func showSampleRebuild(now: Date) {
        #if targetEnvironment(simulator)
        var progress = RebuildProgress()
        let start = now.addingTimeInterval(-300 * 86_400)
        for page in 0..<120 {
            progress.add(records: 190, from: start.addingTimeInterval(Double(page) * 86_400),
                         through: start.addingTimeInterval(Double(page + 1) * 86_400), seconds: 2.1)
        }
        sampleRebuild = progress
        #endif
    }

    /// The re-fetch hasn't started: drop the change token, then call `rebuildStarted()`.
    var rebuildNeedsReset: Bool { snapshot.rebuild?.started == false }

    init() {
        linkKey = (try? Data(contentsOf: linkKeyURL)).flatMap { try? JSONDecoder.thyme.decode(LinkKey.self, from: $0) }
        defer {
            takeLastFires()
            takeHeartbeats()
        }
        guard let data = try? Data(contentsOf: directory.appending(path: "snapshot.json")) else { return }
        let saved = try? JSONDecoder.thyme.decode(Snapshot.self, from: data)
        if let saved { snapshot = saved }
        if let saved, saved.version != Snapshot.currentVersion, saved.rebuild?.started == true, rawLog.isFilling {
            // A build with another version installed during a re-fetch from scratch: starting over would throw away
            // hours of pages (a re-fetch moves only while the app is open). Fetch on, keeping each page in the raw
            // records as before, and decode them all again at the end, with this build's types.
            SyncLog.shared.note("mirror v\(saved.version) → v\(Snapshot.currentVersion) during a re-fetch from scratch: "
                + "fetching on, to decode the kept records again when it ends")
            snapshot.version = Snapshot.currentVersion
            snapshot.rebuild?.redecode = true
        } else if saved?.version != Snapshot.currentVersion {
            // Another build's snapshot (or an unreadable one) can lack records or fields that build didn't know:
            // rebuild it from the raw records (`rebuildLocally`), else fetch everything again, showing what it has
            // meanwhile. Emptying it hid kids and their limits for hours while the re-fetch ran, and a policy saved
            // from that empty mirror would have replaced the kid's.
            // It may fetch by name when the old snapshot was read, is recent enough, and its day files keep their form;
            // a rebuild still pending from another build, only if that one could too.
            let byName = MirrorRebuild.allowsByName(savedVersion: saved?.version,
                                                    savedDayFilesVersion: saved?.dayFilesVersion,
                                                    pending: saved?.rebuild.map { $0.byName == true },
                                                    byNameSince: Snapshot.rebuildByNameSince,
                                                    dayFilesVersion: Snapshot.currentDayFilesVersion)
            snapshot.version = Snapshot.currentVersion
            snapshot.dayFilesVersion = Snapshot.currentDayFilesVersion
            snapshot.rebuild = Snapshot.Rebuild(byName: byName)
        }
        if linkKey == nil, let key = snapshot.linkKey { saveLinkKey(key) }
        AppCatalog.shared.useCustomIcons(snapshot.appIcons.values)
        nameItems()
    }

    /// Refreshes `items` after the items or the names changed.
    private func nameItems() {
        items = snapshot.appNames?.applied(to: snapshot.items) ?? snapshot.items
    }

    /// The change token was dropped: the zone is fetched from scratch, and the raw records with it.
    func rebuildStarted() {
        SyncLog.shared.note("mirror v\(Snapshot.currentVersion): fetching the zone from scratch")
        rawLog.startFullFetch()
        snapshot.rebuild?.started = true
        saveSnapshot()
    }

    /// Rebuilds the mirror from the raw records instead of fetching the zone, when they hold all of it (`token`: the
    /// change token saved now). When they hold it as of a token of their own, `adopt` is handed that one first, to
    /// fetch on from: the zone sends again what changed after it. False when they don't hold all of it: fetch from
    /// scratch. Each verdict, and why, goes to the sync log.
    func rebuildLocally(token: Data?, adopt: (Data) -> Void) async -> Bool {
        guard rebuildNeedsReset else { return false }
        let version = "mirror v\(Snapshot.currentVersion)"
        switch rawLog.coverage(savedToken: token) {
        case .covers:
            break
        case let .coversAt(kept):
            // Before anything is rebuilt: should iOS end the app in between, the next launch finds the two tokens
            // the same and rebuilds again.
            adopt(kept)
            SyncLog.shared.note("\(version): the kept records end at another change token than the saved one "
                + "(\(token == nil ? "none saved" : "they differ")): fetching on from theirs")
        case .partial:
            return false
        }
        let clock = ContinuousClock()
        let started = clock.now
        let log = rawLog
        let (batch, count) = await Task.detached(priority: .userInitiated) {
            let records = log.records()
            return (IngestBatch.decoding(records), records.count)
        }.value
        ingestRebuildPage(batch)
        await rebuildDone()
        SyncLog.shared.note("\(version): rebuilt from \(count) kept records in \(SyncTiming.seconds(clock.now - started))")
        return true
    }

    /// The records `rebuildLocally` couldn't rebuild from don't hold the whole zone: when a change token is saved
    /// (`hasToken`) and the day files can be kept, fetches every record outside them again by name with `fetch`
    /// instead of the whole zone, and the change token stays (`MirrorRebuild`). The names are the old snapshot's and the
    /// raw records'. `fetch` gives the records it got and the names it couldn't get (other than gone ones). False when
    /// it can't, or a record or request failed other than for being offline: drop the token and fetch from scratch,
    /// rather than stop every later refresh at the same failure. Throws when offline: the rebuild stays pending, and
    /// the next refresh asks for all of them again. Each verdict, and why, goes to the sync log.
    func rebuildByName(hasToken: Bool,
                       fetch: (_ names: [String]) async throws -> (batch: IngestBatch, failed: [String]))
        async throws -> Bool {
        guard rebuildNeedsReset else { return false }
        let version = "mirror v\(Snapshot.currentVersion)"
        let plan = MirrorRebuild.choose(coverage: rawLog.coverage(savedToken: nil), hasToken: hasToken,
                                        byName: snapshot.rebuild?.byName == true)
        switch plan {
        case .local:
            return false
        case let .fromScratch(reason):
            SyncLog.shared.note("\(version): fetching the zone from scratch, as \(reason)")
            return false
        case .byName:
            break
        }
        let clock = ContinuousClock()
        let started = clock.now
        let log = rawLog
        let dayTypes = Self.dayRecordTypes
        let kept = await Task.detached(priority: .userInitiated) { log.names(excluding: dayTypes) }.value
        let requests = MirrorRebuild.requests(snapshotNames: snapshotRecordNames, keptNames: kept)
        // How many of each type, so a type the names missed shows in the sync log.
        let byType = Dictionary(grouping: requests.joined(), by: { $0.prefix { $0 != "." } })
            .map { "\($0.value.count) \($0.key)" }.sorted().joined(separator: ", ")
        SyncLog.shared.note("\(version): the kept records aren't whole; fetching \(requests.joined().count) records "
            + "outside day files again by name (\(byType)), keeping the change token")
        var fetched = 0
        var deleted = 0
        for names in requests {
            let result: (batch: IngestBatch, failed: [String])
            do {
                result = try await fetch(names)
            } catch let error as CKError where error.isOffline {
                throw error
            } catch {
                SyncLog.shared.note("\(version): a request by name failed (\(error.localizedDescription)); fetching the "
                    + "zone from scratch")
                return false
            }
            fetched += result.batch.raw.count
            deleted += result.batch.deletedRecordNames.count
            ingestRebuildPage(result.batch)
            if let first = result.failed.first {
                SyncLog.shared.note("\(version): \(result.failed.count) records couldn't be fetched by name (\(first) "
                    + "first); fetching the zone from scratch")
                return false
            }
        }
        endRebuild(fromScratch: false)
        SyncLog.shared.note("\(version): rebuilt from \(fetched) records fetched by name (\(deleted) gone) in "
            + "\(requests.count) requests, \(SyncTiming.seconds(clock.now - started))")
        return true
    }

    /// The types kept in day files (`keepDayRecords`), which a rebuild by name leaves as they are.
    static let dayRecordTypes: Set<String> = [UsageFire.recordType, UsageSample.recordType, PickupReport.recordType,
                                              PlaceEvent.recordType]

    /// The names of the records the snapshot holds (`<type>.<uuid>`), for a rebuild by name.
    private var snapshotRecordNames: [String] {
        func names<T: CloudRecordable>(_ values: some Sequence<T>) -> [String] { values.map(\.recordName) }
        return names(snapshot.kids.values) + names(snapshot.items.values) + names(snapshot.epochs.values)
            + names(snapshot.rules.values) + names(snapshot.alerts.values) + names(snapshot.heartbeats.values)
            + names(snapshot.pings.values) + names(snapshot.energy.values) + names(snapshot.policies.values)
            + names(snapshot.policyChanges.values) + names(snapshot.requests.values) + names(snapshot.grants.values)
            + names(snapshot.extraMinutes.values) + names(snapshot.limitsReached.values)
            + names((snapshot.limitGoalDays ?? [:]).values)
            + names(snapshot.familyPlaces.map { [$0] } ?? []) + names(snapshot.appIcons.values)
            + names(snapshot.receipts.values) + names(snapshot.appNames.map { [$0] } ?? [])
            + names((snapshot.appLookChanges ?? [:]).values) + names((snapshot.parentPhones ?? [:]).values)
            + names((snapshot.phoneBuilds ?? [:]).values) + names((snapshot.appSummaries ?? [:]).values)
            + names((snapshot.familyPolicies ?? [:]).values) + names(linkKey.map { [$0] } ?? [])
    }

    /// A fetch ended at `token` (archived, as saved) and everything it brought was ingested.
    func fetched(token: Data?) {
        rawLog.fetched(token: token)
    }

    /// One page of the re-fetch, kept as it arrives so an interrupted re-fetch loses none of it.
    /// `seconds`: from asking CloudKit for the page to now, for the time the re-fetch has left; nil for records that
    /// didn't come from CloudKit pages (a rebuild from the raw records).
    func ingestRebuildPage(_ batch: IngestBatch, seconds: Double? = nil) {
        snapshot.rebuild?.seen.formUnion(batch.kids.map(\.id) + batch.rules.map(\.id) + batch.pings.map(\.id))
        if let seconds, snapshot.rebuild != nil {
            var progress = snapshot.rebuild?.progress ?? RebuildProgress()
            progress.add(records: batch.raw.count, from: batch.changedFrom, through: batch.changedThrough,
                         seconds: seconds)
            snapshot.rebuild?.progress = progress
        }
        ingest(batch)
    }

    /// How far the re-fetch under way has come (`isRebuilding`), once a page has arrived.
    var rebuildProgress: RebuildProgress? { snapshot.rebuild?.progress ?? sampleRebuild }

    /// The re-fetch reached the end of the zone: decodes the raw records again if a build with another snapshot
    /// version took it over, and drops the kids, rules and pings it didn't see.
    func rebuildDone() async {
        if snapshot.rebuild?.redecode == true {
            let clock = ContinuousClock()
            let started = clock.now
            let log = rawLog
            let (batch, count) = await Task.detached(priority: .userInitiated) {
                let records = log.records()
                return (IngestBatch.decoding(records), records.count)
            }.value
            ingestRebuildPage(batch)
            SyncLog.shared.note("mirror v\(Snapshot.currentVersion): the re-fetch ended; decoded its \(count) kept "
                + "records again in \(SyncTiming.seconds(clock.now - started))")
        }
        endRebuild(fromScratch: true)
    }

    /// Ends the rebuild. A fetch from scratch reports no deletions, so it drops the kids, rules and pings it didn't
    /// see, and the raw records then hold the whole zone. A rebuild by name learns of deletions as unknown names
    /// (already ingested), so it drops nothing more, and the raw records hold no more than before.
    private func endRebuild(fromScratch: Bool) {
        guard let seen = snapshot.rebuild?.seen else { return }
        if fromScratch {
            snapshot.kids = snapshot.kids.filter { seen.contains($0.key) }
            snapshot.rules = snapshot.rules.filter { seen.contains($0.key) }
            snapshot.pings = snapshot.pings.filter { seen.contains($0.key) }
        }
        snapshot.rebuild = nil
        if fromScratch { rawLog.markComplete() }
        saveSnapshot()
        revision += 1
    }

    /// Returns alerts that weren't known before, for local notifications.
    @discardableResult
    func ingest(_ batch: IngestBatch) -> [AlertRecord] {
        guard !batch.isEmpty else { return [] }
        // Most pages of a catch-up hold only records kept in day files (`keepDayRecords`), and while a kid's phone is in
        // use each minute brings those and a heartbeat: the snapshot is rewritten only for the rest.
        let snapshotRecords = batch.forSnapshot
        for failure in rawLog.append(rawToKeep(batch.raw)) {
            SyncLog.shared.note("kept records: \(failure)")
        }
        for kid in batch.kids { snapshot.kids[kid.id] = kid }
        for item in batch.items { snapshot.items[item.id] = item }
        for epoch in batch.epochs { snapshot.epochs[epoch.id] = epoch }
        for rule in batch.rules { snapshot.rules[rule.id] = rule }
        for ping in batch.pings { snapshot.pings[ping.id] = ping }
        for report in batch.energy where report.updatedAt >= (snapshot.energy[report.id]?.updatedAt ?? .distantPast) {
            snapshot.energy[report.id] = report
        }
        for policy in batch.policies
        where !(snapshot.policies[policy.kidID]?.updatedAt ?? .distantPast).isLaterSave(than: policy.updatedAt) {
            snapshot.policies[policy.kidID] = policy
        }
        for change in batch.policyChanges { snapshot.policyChanges[change.id] = change }
        for request in batch.requests { snapshot.requests[request.id] = request }
        // An end is final, and a change of length stands: a copy from before either (the kid's phone resending its
        // self-approval) undoes neither.
        for grant in batch.grants {
            snapshot.grants[grant.requestID] = TimeGrant.latest(snapshot.grants[grant.requestID], grant)
        }
        for use in batch.extraMinutes { snapshot.extraMinutes[use.id] = use }
        for reached in batch.limitsReached { snapshot.limitsReached[reached.id] = reached }
        if !batch.limitGoalDays.isEmpty {
            snapshot.limitGoalDays = (snapshot.limitGoalDays ?? [:])
                .merging(batch.limitGoalDays.map { ($0.id, $0) }) { _, new in new }
        }
        if let key = batch.linkKeys.last, key != linkKey { saveLinkKey(key) }
        for places in batch.familyPlaces where places.updatedAt >= (snapshot.familyPlaces?.updatedAt ?? .distantPast) {
            snapshot.familyPlaces = places
        }
        for icon in batch.appIcons where icon.updatedAt >= (snapshot.appIcons[icon.id]?.updatedAt ?? .distantPast) {
            snapshot.appIcons[icon.id] = icon
        }
        if !batch.appIcons.isEmpty { AppCatalog.shared.useCustomIcons(snapshot.appIcons.values) }
        for receipt in batch.receipts where receipt.at >= (snapshot.receipts[receipt.kidID]?.at ?? .distantPast) {
            snapshot.receipts[receipt.kidID] = receipt
        }
        for names in batch.appNames where names.updatedAt >= (snapshot.appNames?.updatedAt ?? .distantPast) {
            snapshot.appNames = names
        }
        for change in batch.appLookChanges {
            snapshot.appLookChanges = (snapshot.appLookChanges ?? [:]).merging([change.id: change]) { _, new in new }
        }
        for phone in batch.parentPhones where phone.at >= (parentPhones[phone.id]?.at ?? .distantPast) {
            snapshot.parentPhones = parentPhones.merging([phone.id: phone]) { _, new in new }
        }
        for build in batch.phoneBuilds where build.seenAt >= (snapshot.phoneBuilds?[build.id]?.seenAt ?? .distantPast) {
            snapshot.phoneBuilds = (snapshot.phoneBuilds ?? [:]).merging([build.id: build]) { _, new in new }
        }
        for summary in batch.appSummaries where summary.madeAt >= (appSummaries[summary.id]?.madeAt ?? .distantPast) {
            snapshot.appSummaries = appSummaries.merging([summary.id: summary]) { _, new in new }
        }
        if !batch.familyPolicies.isEmpty {
            var policies = familyPolicies
            policies.merge(batch.familyPolicies)
            snapshot.familyPolicies = policies.all
        }
        var heartbeatsChanged = false
        for heartbeat in batch.heartbeats where heartbeat.at > (snapshot.heartbeats[heartbeat.kidID]?.at ?? .distantPast) {
            snapshot.heartbeats[heartbeat.kidID] = heartbeat
            heartbeatsChanged = true
        }
        let newAlerts = batch.alerts.filter { snapshot.alerts[$0.id] == nil }
        for alert in batch.alerts { snapshot.alerts[alert.id] = alert }

        for name in batch.deletedRecordNames {
            let parts = name.split(separator: ".", maxSplits: 1)
            guard parts.count == 2, let id = UUID(uuidString: String(parts[1])) else { continue }
            switch String(parts[0]) {
            case Rule.recordType: snapshot.rules[id] = nil
            case Ping.recordType: snapshot.pings[id] = nil
            case Kid.recordType: snapshot.kids[id] = nil
            default: break
            }
        }

        let lastFireChanged = keepDayRecords(batch)
        if !batch.items.isEmpty || !batch.appNames.isEmpty { nameItems() }
        if !snapshotRecords.isEmpty {
            saveSnapshot()
        } else {
            if lastFireChanged { saveLastFires() }
            if heartbeatsChanged { saveHeartbeats() }
        }
        revision += 1
        return newAlerts
    }

    /// The fetched records the raw log keeps: all but place events on a kid's phone, and each kid's heartbeat at most
    /// once an hour. One comes with every minute of use and replaces the last, and the log would hold them all until it
    /// is next rewritten. A rebuild then finds one up to an hour old, and the mirror keeps the newer one it has.
    private func rawToKeep(_ raw: [RawRecord], now: Date = Date()) -> [RawRecord] {
        raw.filter { record in
            if record.type == PlaceEvent.recordType { return keepsPlaceEvents }
            guard record.type == Heartbeat.recordType else { return true }
            if let kept = heartbeatsKeptAt[record.name], (0..<3600).contains(now.timeIntervalSince(kept)) { return false }
            heartbeatsKeptAt[record.name] = now
            return true
        }
    }

    /// The records kept in day files (`IngestBatch.forSnapshot` leaves them out). A page of only these doesn't
    /// rewrite the snapshot, so this must change nothing in it but `lastFireAt`, which `saveLastFires` keeps: anything
    /// else would be lost if the app ended before the next snapshot save, and its records won't be fetched again.
    /// Returns whether `lastFireAt` moved.
    private func keepDayRecords(_ batch: IngestBatch) -> Bool {
        var lastFireChanged = false
        for (key, fires) in Dictionary(grouping: batch.fires, by: { KidDay(kid: $0.kidID, day: $0.day) }) {
            fireStore.merge(fires, into: key)
            if let latest = fires.map(\.firedAt).max(), latest > (snapshot.lastFireAt[key.kid] ?? .distantPast) {
                snapshot.lastFireAt[key.kid] = latest
                lastFireChanged = true
            }
        }
        for (key, samples) in Dictionary(grouping: batch.samples, by: { KidDay(kid: $0.kidID, day: $0.day) }) {
            sampleStore.merge(samples, into: key)
        }
        for report in batch.pickups {
            let key = KidDay(kid: report.kidID, day: report.day)
            // The newest is appended last, and the last copy in a day file wins.
            guard report.updatedAt >= (pickupStore.values(key).first?.updatedAt ?? .distantPast) else { continue }
            pickupStore.merge([report], into: key)
        }
        for (key, events) in Dictionary(grouping: batch.placeEvents.filter { keepsPlaceEvents && $0.kidID != nil },
                                        by: { KidDay(kid: $0.kidID!, day: $0.day) }) {
            placeEventStore.merge(events, into: key)
        }
        return lastFireChanged
    }

    func fires(kid: UUID, day: DayKey) -> [UsageFire] {
        _ = revision
        return fireStore.values(KidDay(kid: kid, day: day))
    }

    /// A kid's samples of a day, without refetches (`UsageSample.latestPerStart`): every screen's count of its use.
    func samples(kid: UUID, day: DayKey) -> [UsageSample] {
        _ = revision
        return UsageSample.latestPerStart(sampleStore.values(KidDay(kid: kid, day: day)))
    }

    /// A kid's sample files for `days`, to read off the main thread with `DayRecordFile.read` (which, unlike the load
    /// `samples(kid:day:)` makes, never rewrites them): the family Categories screen's year is 365 days a kid. Their
    /// samples hold refetches, as `samples(kid:day:)` doesn't: read them through `UsageSample.latestPerStart`.
    func sampleFiles(kid: UUID, days: [DayKey]) -> [DayRecordFile<UsageSample>] {
        days.map { sampleStore.file(KidDay(kid: kid, day: $0)) }
    }

    /// The first day this phone holds samples for, for a heat map of all time.
    func firstSampleDay(kid: UUID) -> DayKey? {
        _ = revision
        return sampleStore.days(kid: kid).min()
    }

    /// The first day the kid's phone uploaded pickups, for an all-time heat map.
    func firstPickupDay(kid: UUID) -> DayKey? {
        _ = revision
        return pickupStore.days(kid: kid).min()
    }

    /// Apple's pickups and notifications on the kid's phone that day, as last uploaded.
    func pickups(kid: UUID, day: DayKey) -> PickupReport? {
        _ = revision
        return pickupStore.values(KidDay(kid: kid, day: day)).first
    }

    /// What the kid's phone said about where it was, on the days `first` through `last`, oldest first.
    func placeEvents(kid: UUID, from first: DayKey, through last: DayKey) -> [PlaceEvent] {
        _ = revision
        var events: [PlaceEvent] = []
        var day = first
        while day <= last {
            events += placeEventStore.values(KidDay(kid: kid, day: day))
            day = day.adding(days: 1)
        }
        let aliases = placeAliases
        if !aliases.isEmpty { events = events.map { $0.aliased(aliases) } }
        return events.sorted { ($0.at, $0.observedAt) < ($1.at, $1.observedAt) }
    }

    /// The first day a kid's phone reported a place event on, nil without any.
    func earliestPlaceEventDay(kid: UUID) -> DayKey? {
        placeEventStore.days(kid: kid).min()
    }

    func items(for kid: UUID) -> [UUID: TrackedItem] {
        items.filter { $0.value.kidID == kid }
    }

    func rules(for kid: UUID) -> [Rule] {
        snapshot.rules.values.filter { $0.kidID == kid }.sorted { $0.condition.summary < $1.condition.summary }
    }

    /// Removes a kid and everything recorded for it from this device (test kids from the replay tool).
    func forget(kid: UUID) {
        snapshot.kids[kid] = nil
        snapshot.items = snapshot.items.filter { $0.value.kidID != kid }
        nameItems()
        snapshot.rules = snapshot.rules.filter { $0.value.kidID != kid }
        snapshot.alerts = snapshot.alerts.filter { $0.value.kidID != kid }
        snapshot.heartbeats[kid] = nil
        snapshot.phoneBuilds = snapshot.phoneBuilds?.filter { $0.value.kidID != kid }
        snapshot.energy = snapshot.energy.filter { $0.value.kidID != kid }
        snapshot.policies[kid] = nil
        snapshot.policyChanges = snapshot.policyChanges.filter { $0.value.kidID != kid }
        snapshot.requests = snapshot.requests.filter { $0.value.kidID != kid }
        snapshot.grants = snapshot.grants.filter { $0.value.kidID != kid }
        snapshot.extraMinutes = snapshot.extraMinutes.filter { $0.value.kidID != kid }
        snapshot.limitsReached = snapshot.limitsReached.filter { $0.value.kidID != kid }
        snapshot.limitGoalDays = snapshot.limitGoalDays?.filter { $0.value.kidID != kid }
        snapshot.receipts[kid] = nil
        snapshot.lastFireAt[kid] = nil
        fireStore.forget(kid: kid)
        sampleStore.forget(kid: kid)
        pickupStore.forget(kid: kid)
        placeEventStore.forget(kid: kid)
        saveSnapshot()
        revision += 1
    }

    // MARK: - Files

    private func saveLinkKey(_ key: LinkKey) {
        linkKey = key
        try? JSONEncoder.thyme.encode(key)
            .write(to: linkKeyURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    private func saveSnapshot() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            try JSONEncoder.thyme.encode(snapshot).write(to: directory.appending(path: "snapshot.json"), options: .atomic)
            // The snapshot holds them now.
            try? FileManager.default.removeItem(at: lastFiresURL)
            try? FileManager.default.removeItem(at: heartbeatsURL)
        } catch {
            // The last fires and heartbeats stay where they are until a snapshot is written.
            saveLastFires()
            saveHeartbeats()
        }
    }

    /// Each kid's last fire, which changes with every page of fires, in a small file of its own rather than the
    /// snapshot (`init` takes the later of the two).
    private func saveLastFires() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? JSONEncoder.thyme.encode(snapshot.lastFireAt).write(to: lastFiresURL, options: .atomic)
    }

    private var lastFiresURL: URL { directory.appending(path: "last-fires.json") }

    /// At launch, with or without a snapshot: a fresh mirror's first pages (fires only) write no snapshot.
    private func takeLastFires() {
        guard let data = try? Data(contentsOf: lastFiresURL),
              let lastFires = try? JSONDecoder.thyme.decode([UUID: Date].self, from: data) else { return }
        snapshot.lastFireAt.merge(lastFires) { max($0, $1) }
    }

    /// Each kid's heartbeat, which comes with every upload, in a small file of its own too, like the last fires.
    private func saveHeartbeats() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? JSONEncoder.thyme.encode(snapshot.heartbeats).write(to: heartbeatsURL, options: .atomic)
    }

    private var heartbeatsURL: URL { directory.appending(path: Inspection.Mirror.heartbeatsFile) }

    private func takeHeartbeats() {
        guard let data = try? Data(contentsOf: heartbeatsURL),
              let heartbeats = try? JSONDecoder.thyme.decode([UUID: Heartbeat].self, from: data) else { return }
        snapshot.heartbeats.merge(heartbeats) { $0.at > $1.at ? $0 : $1 }
    }
}

/// One line of a kid's change history: a parent's save of the policy, a temporary one changing back, or a parent's
/// answer to a request for more time.
enum PolicyHistoryEntry: Identifiable {
    case change(PolicyChange)
    case revert(PolicyRevert)
    case grant(TimeGrant)

    var id: UUID {
        switch self {
        case let .change(change): change.id
        case let .revert(revert): revert.id
        case let .grant(grant): grant.requestID
        }
    }

    var at: Date {
        switch self {
        case let .change(change): change.at
        case let .revert(revert): revert.at
        case let .grant(grant): grant.at
        }
    }

    var by: String {
        switch self {
        case let .change(change): change.by
        case let .revert(revert): revert.change.by
        case let .grant(grant): grant.by
        }
    }
}

private struct KidDay: Hashable {
    var kid: UUID
    var day: DayKey
}

/// Records kept one file per kid per day (`DayRecordFile`), loaded lazily and cached. Adding to a day appends to its
/// file without reading it.
private final class KidDayStore<Value: Codable & Sendable & Identifiable> where Value.ID == UUID {
    private let directory: URL
    private var cache: [KidDay: [UUID: Value]] = [:]

    init(directory: URL) {
        self.directory = directory
    }

    func values(_ key: KidDay) -> [Value] {
        Array(load(key).values)
    }

    func merge(_ values: [Value], into key: KidDay) {
        // A day no screen has read stays unread: the next read loads it from the file.
        if var stored = cache[key] {
            for value in values { stored[value.id] = value }
            cache[key] = stored
        }
        try? file(key).append(values)
    }

    /// The days stored for a kid, from the files on disk and any not yet written.
    func days(kid: UUID) -> Set<DayKey> {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.appending(path: kid.uuidString).path)) ?? []
        let stored = files.compactMap(DayRecordFile<Value>.day(fromFileName:))
        return Set(stored).union(cache.keys.filter { $0.kid == kid && !(cache[$0]?.isEmpty ?? true) }.map(\.day))
    }

    func forget(kid: UUID) {
        cache = cache.filter { $0.key.kid != kid }
        try? FileManager.default.removeItem(at: directory.appending(path: kid.uuidString))
    }

    private func load(_ key: KidDay) -> [UUID: Value] {
        if let cached = cache[key] { return cached }
        let loaded = file(key).load()
        cache[key] = loaded
        return loaded
    }

    func file(_ key: KidDay) -> DayRecordFile<Value> {
        DayRecordFile(base: directory.appending(path: "\(key.kid.uuidString)/\(key.day)"))
    }
}
