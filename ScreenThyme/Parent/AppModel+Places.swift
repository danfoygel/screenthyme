import CoreLocation
import Foundation
import MapKit
import ThymeCore

/// The family's places (Wife360's) and where kids' phones were (PLAN.md §19).
extension AppModel {
    /// Fetches the family's places from Wife360 after a family sync (PLAN.md §19, "Places from Wife360"): on a kid's
    /// phone at most every half hour, fencing any change; on a parent's at launch or every minute or so, then moving
    /// kids' schedules from the places named in ScreenThyme before to Wife360's.
    func refreshWife360Places(_ reason: SyncReason) async {
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-addTestPlaces") { return }
        #endif
        let interval: TimeInterval = switch (isParent, reason) {
        case (_, .launch): 0
        case (true, .poll), (true, .push), (true, .background): 5 * 60
        case (true, _): 60
        case (false, _): 30 * 60
        }
        let outcome = await Wife360PlaceFetch.refresh(interval: interval)
        if isKid {
            if case .places = outcome { PlaceWatcher.shared.reloadFamilyPlaces() }
        } else {
            if case let .places(places) = outcome, data.wife360Places != places { data.wife360Places = places }
            // After every sync, fetched or not: a kid's heartbeat saying its phone has Wife360's places may just have come.
            await moveSchedulesToWife360Places()
        }
    }

    /// Moves each kid's schedule geofences from places named in ScreenThyme before to the Wife360 places where they were
    /// (`PlaceAliases`); those with none were dropped and show as removed. Without Face ID, like set-up: it keeps
    /// where parents chose. Each policy saves once: then no old place is left in it. Only for a kid whose phone has
    /// Wife360's places (its heartbeat says some; none means it read an empty or other group): a phone that can't read them would find none of the new ones, and its
    /// modes with a place would stop. Until then the kid's phone reads the old ones as the new (`AppGroup.loadPolicy`).
    func moveSchedulesToWife360Places() async {
        let aliases = data.placeAliases
        guard !editsBlocked, !aliases.isEmpty else { return }
        for kid in data.sortedKids where data.storedPolicy(for: kid.id) != nil
            && (data.heartbeats[kid.id]?.wife360Places ?? 0) > 0 {
            let policy = data.policy(for: kid.id)
            let moved = policy.withPlaceAliases(aliases)
            if moved != policy { await send(moved) }
        }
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
