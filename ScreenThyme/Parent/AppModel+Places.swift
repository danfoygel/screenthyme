import CoreLocation
import Foundation
import MapKit
import ThymeCore

/// The family's places and where kids' phones were, on parents' phones (PLAN.md §19).
extension AppModel {
    /// Saves the family's places, after Face ID: schedules' geofences use them. Kids' phones fetch them by name
    /// (`KidSync`) and fence them. False when nothing was saved (still syncing, or no match).
    @discardableResult
    func save(places: [Place]) async -> Bool {
        // The whole list is saved: one built from a mirror still re-fetching could drop places.
        guard !refuseWhileRebuilding(),
              await unlockPolicyEdits(kidName: nil, reason: "Confirm it's you to change the family's places.")
        else { return false }
        let record = FamilyPlaces(places: places)
        data.ingest(IngestBatch(familyPlaces: [record]))
        guard let store else { return true }
        do { try await PendingSaves.save([record], to: store) } catch { show(error) }
        return true
    }

    /// The visits of one kid's phone (or every kid's) over a range, one event per visit.
    func visits(kid: UUID?, range: PlacesRange, now: Date = Date()) -> [PlaceEvent] {
        let today = DayKey(now)
        let kids = kid.map { [$0] } ?? data.sortedKids.map(\.id)
        // Visits are filed under the day they began: look back for one still open at the window's start.
        let lookback = range.window == nil ? 0 : LocationDay.lookbackDays
        return range.visits(kids.flatMap {
            data.placeEvents(kid: $0, from: rangeStart(range, kid: $0, now: now).adding(days: -lookback),
                             through: today)
        }, now: now)
    }

    /// The first day to fetch for a range: the day its rolling window starts in.
    private func rangeStart(_ range: PlacesRange, kid: UUID, now: Date) -> DayKey {
        range.since(now: now).map { DayKey($0) }
            ?? range.first(today: DayKey(now), earliest: data.earliestPlaceEventDay(kid: kid))
    }

    /// Each shown kid's latest visit before the range began (looking back at most a year),
    /// where the phone was last known to be when the range has no visits; the map zooms there.
    func lastVisitsBefore(kid: UUID?, range: PlacesRange, now: Date = Date()) -> [PlaceEvent] {
        let kids = kid.map { [$0] } ?? data.sortedKids.map(\.id)
        return kids.compactMap { id in
            let start = rangeStart(range, kid: id, now: now)
            let events = data.placeEvents(kid: id, from: start.adding(days: -365), through: start)
            return PlaceStays.visits(events).last {
                $0.latitude != nil && $0.longitude != nil && !range.includes($0, now: now)
            }
        }
    }

    /// The kid's day by location; nil when the phone said nothing about where it was that week (location is off).
    func locationDay(kid: UUID, day: DayKey, timeline: DayTimeline? = nil, now: Date = Date()) -> LocationDay? {
        let events = data.placeEvents(kid: kid, from: day.adding(days: -LocationDay.lookbackDays), through: day)
        guard !events.isEmpty else { return nil }
        let blocks = (timeline ?? self.timeline(kid: kid, day: day).timeline).blocks
        return LocationDay(events: events, places: data.places, blocks: blocks,
                           day: DateInterval(start: day.start(), end: day.end()), now: now)
    }

    /// Where the kid's phone was over the heat map's days, to colour it by place; nil when the phone said nothing
    /// about where it was (location is off).
    func heatmapStays(kid: UUID, days: Int = UsageHeatmap.days, now: Date = Date()) -> [PlaceStay]? {
        let today = DayKey(now)
        let events = data.placeEvents(kid: kid, from: today.adding(days: -(days + LocationDay.lookbackDays)),
                                      through: today)
        guard !events.isEmpty else { return nil }
        return PlaceStays.build(events, places: data.places, now: now)
    }

    /// Whether the kid's phone watches where it is: its heartbeat reports location access only then.
    func tracksLocation(_ kid: UUID) -> Bool {
        data.heartbeats[kid]?.location != nil
    }

    func name(of whereabouts: Whereabouts) -> String {
        switch whereabouts {
        case let .place(id): data.places.first { $0.id == id }?.name ?? "Removed place"
        case .elsewhere: "Other locations"
        case .unknown: "While moving"
        }
    }
}

extension Whereabouts {
    var systemImage: String {
        switch self {
        case .place: "mappin.circle.fill"
        case .elsewhere: "mappin.and.ellipse"
        case .unknown: "figure.walk.motion"
        }
    }
}

/// Street addresses for spots on the map, from Apple's reverse geocoding: looked up once per spot per launch.
@MainActor enum Addresses {
    private static var cache: [String: String] = [:]
    /// Points of interest by spot and radius; a search that found nothing is kept too (as nil), unless it failed.
    private static var nearbyCache: [String: String?] = [:]

    static func lookUp(latitude: Double, longitude: Double) async -> String? {
        let key = String(format: "%.4f,%.4f", latitude, longitude)
        if let cached = cache[key] { return cached }
        guard let request = MKReverseGeocodingRequest(location: CLLocation(latitude: latitude, longitude: longitude)),
              let item = try? await request.mapItems.first else { return nil }
        let address = item.address?.shortAddress ?? item.addressRepresentations?.cityWithContext ?? item.name
        if let address { cache[key] = address }
        return address
    }

    /// The nearest named point on the map (a school, a park, a shop) within `radius` meters, for a new place's name.
    static func nearestPointOfInterest(latitude: Double, longitude: Double, within radius: Double) async -> String? {
        let key = String(format: "%.4f,%.4f,%.0f", latitude, longitude, radius)
        if let cached = nearbyCache[key] { return cached }
        let center = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        let request = MKLocalPointsOfInterestRequest(center: center, radius: radius)
        guard let response = try? await MKLocalSearch(request: request).start() else { return nil }
        let candidates = response.mapItems.compactMap { item -> PlaceNameSuggestion.Candidate? in
            guard let name = item.name else { return nil }
            let at = item.location.coordinate
            return PlaceNameSuggestion.Candidate(name: name, latitude: at.latitude, longitude: at.longitude)
        }
        let nearest = PlaceNameSuggestion.nearest(candidates, latitude: latitude, longitude: longitude, within: radius)
        nearbyCache[key] = .some(nearest)
        return nearest
    }
}
