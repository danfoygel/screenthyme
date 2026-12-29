import CoreLocation
import Foundation
import Observation
import ThymeCore
import UIKit

/// Where a kid's phone is (PLAN.md §19): geofences around the family's places (Wife360's, `Wife360PlaceFetch`; region
/// monitoring: `CLMonitor` missed or delayed every crossing in the comparison), plus iOS's visits, written to App Group
/// `Places/events.jsonl` and uploaded for parents as they come. iOS watches both itself, on Wi-Fi and cell towers, and
/// wakes or relaunches the app only at a crossing or a visit, so there's no polling and no location background mode.
/// iOS watches 20 regions per app, so with more places the phone fences the nearest and those its schedule uses, and a
/// circle around itself that plans again once left (`FencePlan`).
@MainActor @Observable final class PlaceWatcher: NSObject, CLLocationManagerDelegate {
    static let shared = PlaceWatcher()

    private static let enabledKey = "placesTest"
    /// `CLMonitor`'s name for the fences it held before it was dropped (`retireMonitor`).
    private static let retiredMonitorName = "places"
    private static let retiredMonitorKey = "placesMonitorRetired"

    /// The re-plan circle's region: not a place's id, so `ownRegions` and `record` leave it alone.
    static let replanRegion = "replan"

    /// The family's places (`AppGroup.familyPlaces`: Wife360's, fetched by the app).
    private(set) var places: [Place] = AppGroup.familyPlaces()?.places ?? []
    /// The places fenced now: all of them when they fit, else the plan's (`FencePlan`).
    private(set) var fenced: [Place] = []
    /// The re-plan circle's radius in meters, nil without one.
    private(set) var replanRadius: Double?
    private(set) var authorization: CLAuthorizationStatus = .notDetermined
    /// What CoreLocation says is holding it back, if anything.
    private(set) var problem: String?
    /// Bumped at each change to the events file, so views showing `events` redraw.
    private(set) var revision = 0
    /// Region monitoring's last answer for each place (`didDetermineState`), and when it came: it gives no date.
    private(set) var regions: [UUID: Fence] = [:]

    struct Fence: Hashable {
        var state: String
        var since: Date
    }

    var isEnabled: Bool { UserDefaults.standard.bool(forKey: Self.enabledKey) }

    /// For heartbeats (`DevicePermission.location`): fences and visits need Always and Precise Location.
    /// Nil while places aren't watched, so parents aren't told about a permission the phone doesn't use.
    var permission: PermissionState? {
        guard isEnabled else { return nil }
        return switch authorization {
        case .notDetermined: .notAsked
        case .authorizedAlways: manager.accuracyAuthorization == .fullAccuracy ? .allowed : .denied
        default: .denied
        }
    }

    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var started = false
    @ObservationIgnored private var locating: CheckedContinuation<Fix, Error>?

    struct Fix: Sendable {
        var latitude: Double
        var longitude: Double
        var accuracy: Double
    }

    override private init() {
        super.init()
        manager.delegate = self
        authorization = manager.authorizationStatus
    }

    /// At every launch, background ones included: iOS relaunches the app for a crossing or a visit, and delivers it
    /// to this delegate.
    func start() {
        guard isEnabled, !started else { return }
        started = true
        places = AppGroup.familyPlaces()?.places ?? []
        // The location test's own places are retired: only the family's are fenced.
        try? FileManager.default.removeItem(at: AppGroup.placesURL)
        log("started, \(UIApplication.shared.applicationState == .background ? "in the background" : "in the foreground"), "
            + "location \(authorization.label)\(manager.accuracyAuthorization == .fullAccuracy ? "" : ", not precise")")
        if authorization == .notDetermined || authorization == .authorizedWhenInUse {
            manager.requestAlwaysAuthorization()
        }
        manager.startMonitoringVisits()
        syncRegions()
        retireMonitor()
    }

    func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
        log("watching places \(enabled ? "on" : "off")")
        if enabled {
            start()
        } else {
            started = false
            manager.stopMonitoringVisits()
            problem = nil
            ownRegions.forEach(manager.stopMonitoring)
            replanRegions.forEach(manager.stopMonitoring)
            fenced = []
            replanRadius = nil
        }
    }

    /// Picks up the family's places after the app fetched them, and the places the kid's schedule uses after `KidSync`
    /// fetched the policy, and fences them.
    func reloadFamilyPlaces() {
        let latest = AppGroup.familyPlaces()?.places ?? []
        let placesChanged = latest != places
        if placesChanged {
            places = latest
            log("family places: \(latest.count)")
        }
        guard isEnabled, placesChanged || pinned != pinnedWhenPlanned else { return }
        syncRegions()
    }

    var events: [PlaceEvent] {
        _ = revision
        return AppGroup.placeEvents.readAll()
    }

    func clearEvents() {
        try? FileManager.default.removeItem(at: AppGroup.placeEvents.url)
        revision += 1
    }

    // MARK: - Fences

    /// Removes the fences `CLMonitor` held before it was dropped, once: iOS keeps them across launches.
    private func retireMonitor() {
        guard !UserDefaults.standard.bool(forKey: Self.retiredMonitorKey) else { return }
        Task {
            let monitor = await CLMonitor(Self.retiredMonitorName)
            let identifiers = await monitor.identifiers
            for id in identifiers { await monitor.remove(id) }
            UserDefaults.standard.set(true, forKey: Self.retiredMonitorKey)
            log("CLMonitor retired: \(identifiers.count) fence(s) removed")
        }
    }

    /// Every launch, region answer and problem, for when fences go quiet (PLAN.md §19).
    private func log(_ line: String) {
        let url = AppGroup.placeDiagnosticsURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Kept small: the older half goes once it passes 256 KB.
        if let size = try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int, size > 256_000,
           let text = try? String(contentsOf: url, encoding: .utf8) {
            try? String(text.dropFirst(text.count / 2)).write(to: url, atomically: true, encoding: .utf8)
        }
        let data = Data("\(Self.stamp(Date())) \(line)\n".utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
        revision += 1
    }

    var diagnostics: [String] {
        _ = revision
        let text = (try? String(contentsOf: AppGroup.placeDiagnosticsURL, encoding: .utf8)) ?? ""
        return text.split(separator: "\n").suffix(60).map(String.init)
    }

    private static func stamp(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day().hour().minute().second())
    }

    /// Regions this app made: named by a place's id. iOS lists others among them too (`CLMonitor`'s own, once),
    /// and touching those broke them.
    private var ownRegions: [CLRegion] {
        manager.monitoredRegions.filter { UUID(uuidString: $0.identifier) != nil }
    }

    private var replanRegions: [CLRegion] {
        manager.monitoredRegions.filter { $0.identifier == Self.replanRegion }
    }

    /// The places the kid's schedule uses: fenced wherever the phone is, so a mode's place is always watched.
    private var pinned: Set<UUID> { AppGroup.loadPolicy()?.schedule.placeIDs ?? [] }
    @ObservationIgnored private var pinnedWhenPlanned: Set<UUID> = []
    @ObservationIgnored private var locatingForPlan = false

    /// Plans which places to fence (`FencePlan`) around `center`, else where iOS placed the phone within the hour (an
    /// older one gets a fresh fix), then makes our regions match: re-adding any place moved or resized in Wife360, and
    /// asking where the phone is for each.
    private func syncRegions(center: CLLocationCoordinate2D? = nil) {
        let recent = manager.location.flatMap { Date().timeIntervalSince($0.timestamp) < 3600 ? $0.coordinate : nil }
        let center = center ?? recent
        pinnedWhenPlanned = pinned
        let plan = FencePlan.plan(places: places, pinned: pinnedWhenPlanned, latitude: center?.latitude,
                                  longitude: center?.longitude)
        if plan.places.map(\.id) != fenced.map(\.id) || plan.replanRadius != replanRadius {
            log("plan: \(plan.places.count) of \(places.count) place(s) fenced"
                + (plan.replanRadius.map { ", re-plan beyond \(Int($0)) m" } ?? ""))
        }
        fenced = plan.places
        replanRadius = plan.replanRadius
        let wanted = Dictionary(fenced.map { ($0.id.uuidString, $0) }, uniquingKeysWith: { a, _ in a })
        for region in ownRegions {
            if let place = wanted[region.identifier], let circle = region as? CLCircularRegion,
               Self.matches(place, center: circle.center, radius: circle.radius,
                            maximum: manager.maximumRegionMonitoringDistance) { continue }
            manager.stopMonitoring(for: region)
        }
        let existing = Set(ownRegions.map(\.identifier))
        for place in fenced where !existing.contains(place.id.uuidString) {
            let center = CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)
            let region = CLCircularRegion(center: center, radius: min(place.radius, manager.maximumRegionMonitoringDistance),
                                          identifier: place.id.uuidString)
            region.notifyOnEntry = true
            region.notifyOnExit = true
            manager.startMonitoring(for: region)
            log("region added: \(place.name)")
        }
        replanRegions.forEach(manager.stopMonitoring)
        if let radius = plan.replanRadius, let center {
            let region = CLCircularRegion(center: center, radius: min(radius, manager.maximumRegionMonitoringDistance),
                                          identifier: Self.replanRegion)
            region.notifyOnEntry = false
            region.notifyOnExit = true
            manager.startMonitoring(for: region)
            // Its centre can be up to an hour old: a phone already outside gets no crossing, so ask; outside plans again
            // (`leftReplanCircle`, from a fresh fix when iOS's location is older).
            manager.requestState(for: region)
        }
        for region in ownRegions {
            manager.requestState(for: region)
        }
        if plan.needsLocation { planWithFix() }
    }

    /// Plans again from a fresh fix: places were left out with no location to choose by.
    private func planWithFix() {
        guard !locatingForPlan else { return }
        locatingForPlan = true
        let background = UIApplication.shared.beginBackgroundTask(withName: "places plan")
        Task {
            defer {
                locatingForPlan = false
                UIApplication.shared.endBackgroundTask(background)
            }
            do {
                let fix = try await locate()
                syncRegions(center: CLLocationCoordinate2D(latitude: fix.latitude, longitude: fix.longitude))
            } catch {
                log("plan: no fix (\(error.localizedDescription))")
            }
        }
    }

    /// The phone left the re-plan circle: plans around where it is now. iOS knows that well enough at a crossing;
    /// an older location gets a fresh fix first.
    private func leftReplanCircle() {
        log("left the re-plan circle")
        if let location = manager.location, Date().timeIntervalSince(location.timestamp) < 120 {
            syncRegions(center: location.coordinate)
        } else {
            planWithFix()
        }
    }

    /// Whether a fence iOS holds is still the place's (a parent may have moved or resized it).
    private static func matches(_ place: Place, center: CLLocationCoordinate2D, radius: CLLocationDistance,
                                maximum: CLLocationDistance) -> Bool {
        Place.distance(place.latitude, place.longitude, center.latitude, center.longitude) < 1
            && abs(min(place.radius, maximum) - radius) < 1
    }

    /// Region monitoring's answer, at a crossing or when asked: a crossing when it differs from its last one.
    private func record(region identifier: String, state: CLRegionState) {
        if identifier == Self.replanRegion {
            if state == .outside, replanRadius != nil { leftReplanCircle() }
            return
        }
        guard let place = UUID(uuidString: identifier) else { return }
        let label = switch state {
        case .inside: "inside"
        case .outside: "outside"
        default: "unknown"
        }
        let name = places.first { $0.id == place }?.name ?? "fence \(identifier.prefix(8))"
        log("region: \(name) \(label)")
        regions[place] = Fence(state: label, since: Date())
        let kind: PlaceEvent.Kind
        switch state {
        case .inside: kind = .enter
        case .outside: kind = .exit
        default: return
        }
        // A fence just added (a new place, or a new plan's) says only that the phone isn't there: no crossing.
        let last = events.last(where: { $0.place == place && $0.source == .region })?.kind
        if last == kind || (kind == .exit && last == nil) { return }
        append(PlaceEvent(kind: kind, at: Date(), place: place, source: .region))
    }

    // MARK: - Visits and one-off fixes (CLLocationManagerDelegate, on the main thread: the manager was made there)

    nonisolated func locationManager(_ manager: CLLocationManager, didVisit visit: CLVisit) {
        let (arrival, departure) = (visit.arrivalDate, visit.departureDate)
        let (latitude, longitude, accuracy) = (visit.coordinate.latitude, visit.coordinate.longitude, visit.horizontalAccuracy)
        MainActor.assumeIsolated {
            // iOS says distantPast for an arrival it didn't see, and distantFuture while the phone is still there.
            let at = arrival == .distantPast ? (departure == .distantFuture ? Date() : departure) : arrival
            append(PlaceEvent(kind: .visit, at: at, departure: departure == .distantFuture ? nil : departure,
                              latitude: latitude, longitude: longitude, accuracy: accuracy))
            // A stop is a cheap moment to plan again around where the phone is, when not every place fits.
            if places.count > FencePlan.maxPlaces, departure == .distantFuture {
                syncRegions(center: CLLocationCoordinate2D(latitude: latitude, longitude: longitude))
            }
        }
    }

    /// At each crossing of a region, and when asked (`requestState`).
    nonisolated func locationManager(_ manager: CLLocationManager, didDetermineState state: CLRegionState,
                                     for region: CLRegion) {
        let identifier = region.identifier
        MainActor.assumeIsolated { record(region: identifier, state: state) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, monitoringDidFailFor region: CLRegion?,
                                     withError error: any Error) {
        let (identifier, text) = (region?.identifier ?? "?", error.localizedDescription)
        MainActor.assumeIsolated {
            log("region \(identifier) failed: \(text)")
            problem = "Region: \(text)"
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        MainActor.assumeIsolated {
            if status != authorization { log("location: \(status.label)") }
            authorization = status
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        let fix = Fix(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
                      accuracy: location.horizontalAccuracy)
        MainActor.assumeIsolated {
            locating?.resume(returning: fix)
            locating = nil
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        MainActor.assumeIsolated {
            locating?.resume(throwing: error)
            locating = nil
        }
    }

    private func locate() async throws -> Fix {
        locating?.resume(throwing: CancellationError())
        manager.desiredAccuracy = kCLLocationAccuracyBest
        return try await withCheckedThrowingContinuation { continuation in
            locating = continuation
            manager.requestLocation()
        }
    }

    // MARK: -

    private func append(_ event: PlaceEvent) {
        var event = event
        let config = SharedConfig.load()
        event.kidID = config.kid?.id
        try? AppGroup.placeEvents.append(event)
        revision += 1
        EnergyMeter.record(.app, isCallback: true)
        upload(config)
        refreshPlaces()
        // Reaching or leaving a mode's place can change the family policy in effect (PLAN.md "Schedule and modes"): its
        // prohibited categories, and a break the old one's utilization started. Nothing else may wake the extension
        // then: a shielded app adds no use, and there's none during a break.
        if config.role == .kid, Enforcer.switchesByPlace() || Enforcer.loadState().breaks.isOnBreak(at: Date()) {
            let background = UIApplication.shared.beginBackgroundTask(withName: "places enforce")
            Task {
                await Enforcer.offMain { Enforcer.reconcile() }
                UIApplication.shared.endBackgroundTask(background)
            }
        }
    }

    /// Wife360's places, at most every half hour, while iOS keeps the app awake for this event: a kid may not open the
    /// app for days.
    private func refreshPlaces() {
        let background = UIApplication.shared.beginBackgroundTask(withName: "places fetch")
        Task {
            defer { UIApplication.shared.endBackgroundTask(background) }
            if case .places = await Wife360PlaceFetch.refresh(interval: 30 * 60) { reloadFamilyPlaces() }
        }
    }

    /// Sends the events now, while iOS keeps the app awake for this one (the monitor extension sends any it misses).
    private func upload(_ config: SharedConfig) {
        let background = UIApplication.shared.beginBackgroundTask(withName: "places upload")
        Task {
            defer { UIApplication.shared.endBackgroundTask(background) }
            do {
                try await Uploader.flushPlaces(config: config, heartbeat: AppModel.shared.heartbeatMaker(.fire))
            } catch { log("upload failed: \(error.localizedDescription)") }
        }
    }
}

extension CLAuthorizationStatus {
    var label: String {
        switch self {
        case .notDetermined: "not asked"
        case .restricted: "restricted"
        case .denied: "off"
        case .authorizedWhenInUse: "while using"
        case .authorizedAlways: "always"
        @unknown default: "unknown"
        }
    }
}
