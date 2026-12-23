import Foundation

/// The family's places come from Wife360, the family's location app, which keeps them in its own iCloud container
/// (PLAN.md §19, "Places from Wife360"). ScreenThyme only reads them: places are added and changed in Wife360, by its
/// admins (parents).
public enum Wife360 {
    public static let containerIdentifier = "iCloud.com.danfoygel.wife360"
    /// The family's zone: in the creator's private database, and in every other member's shared one.
    public static let groupZonePrefix = "group-"
    public static let placeRecordType = "Place"
    /// Every Wife360 record keeps its content as one JSON blob in `encryptedValues["payload"]`.
    public static let payloadKey = "payload"
}

/// A Wife360 Place as Wife360 saves it: only the fields ScreenThyme uses. Wife360's own model (`WifeKit.Place`) has
/// more (icon, address, activity, starred, who made it); a change to these four there changes this.
public struct Wife360Place: Decodable, Sendable, Hashable {
    public struct Coordinate: Decodable, Sendable, Hashable {
        public var latitude: Double
        public var longitude: Double

        public init(latitude: Double, longitude: Double) {
            self.latitude = latitude
            self.longitude = longitude
        }
    }

    /// "place-<uuid>" for every Place Wife360 makes.
    public var id: String
    public var name: String
    public var coordinate: Coordinate
    /// Meters.
    public var radius: Double

    public init(id: String, name: String, coordinate: Coordinate, radius: Double) {
        self.id = id
        self.name = name
        self.coordinate = coordinate
        self.radius = radius
    }

    /// One record's payload; nil when it isn't a Place.
    public static func decode(payload: Data) -> Wife360Place? {
        try? JSONDecoder().decode(Wife360Place.self, from: payload)
    }

    static let idPrefix = "place-"

    /// The UUID inside Wife360's id, so a place keeps one id in both apps; a stable one made from the id otherwise.
    public var placeID: UUID {
        if id.hasPrefix(Self.idPrefix), let uuid = UUID(uuidString: String(id.dropFirst(Self.idPrefix.count))) {
            return uuid
        }
        return Replay.stableUUID("wife360-place", id)
    }

    /// As ScreenThyme's places are: iOS misses crossings of fences under 100 m, and Wife360 raises smaller ones too.
    public var place: Place {
        Place(id: placeID, name: name, latitude: coordinate.latitude, longitude: coordinate.longitude,
              radius: max(radius, Place.minimumRadius))
    }

    /// Every Place of the family's groups, once each, by name.
    public static func places(_ places: [Wife360Place]) -> [Place] {
        var seen = Set<UUID>()
        return places.map(\.place)
            .filter { seen.insert($0.id).inserted }
            .sorted { ($0.name.localizedLowercase, $0.id.uuidString) < ($1.name.localizedLowercase, $1.id.uuidString) }
    }
}

/// ScreenThyme's own places from before Wife360's, each to the Wife360 place where it was (PLAN.md §19): kids'
/// schedules move to that place, and old events at it show at it. Places with none were dropped.
public enum PlaceAliases {
    /// An old place matches a new one when their centres are within the smaller of the two fences, so both mark the same
    /// spot: a big place around a small one (a town around a pool) isn't it. It also matches one of the same name (case
    /// and spaces ignored) whose fence holds its centre, as when Wife360 drew the same place bigger and a little off.
    /// The nearest centre wins.
    public static func build(old: [Place], new: [Place]) -> [UUID: UUID] {
        let newIDs = Set(new.map(\.id))
        var aliases: [UUID: UUID] = [:]
        for place in old where !newIDs.contains(place.id) {
            let name = matchingName(place.name)
            let match = new
                .map { (place: $0, distance: Place.distance(place.latitude, place.longitude, $0.latitude, $0.longitude)) }
                .filter {
                    $0.distance <= min(place.radius, $0.place.radius)
                        || ($0.distance <= $0.place.radius && !name.isEmpty && matchingName($0.place.name) == name)
                }
                .min { ($0.distance, $0.place.id.uuidString) < ($1.distance, $1.place.id.uuidString) }
            if let match { aliases[place.id] = match.place.id }
        }
        return aliases
    }

    /// A place's name as names are compared: lowercased, without spaces.
    static func matchingName(_ name: String) -> String {
        String(name.lowercased().filter { !$0.isWhitespace })
    }
}

extension PlaceEvent {
    /// The same event at the place its old place became (`PlaceAliases`).
    public func aliased(_ aliases: [UUID: UUID]) -> PlaceEvent {
        guard let place, let alias = aliases[place] else { return self }
        var event = self
        event.place = alias
        return event
    }
}

extension Schedule {
    /// The places its modes' geofences use.
    public var placeIDs: Set<UUID> { Set(modes.compactMap { $0.geofence?.place }) }

    /// Its modes' geofences at the places their old places became (`PlaceAliases`).
    public func withPlaceAliases(_ aliases: [UUID: UUID]) -> Schedule {
        var schedule = self
        for index in schedule.modes.indices {
            if let place = schedule.modes[index].geofence?.place, let alias = aliases[place] {
                schedule.modes[index].geofence?.place = alias
            }
        }
        return schedule
    }
}

extension Policy {
    /// Its schedule's geofences at the places their old places became (`PlaceAliases`), its temporary changes' too: a
    /// change that ends puts back its `before`.
    public func withPlaceAliases(_ aliases: [UUID: UUID]) -> Policy {
        guard !aliases.isEmpty else { return self }
        var policy = self
        policy.schedule = schedule.withPlaceAliases(aliases)
        for index in policy.temporary.indices {
            policy.temporary[index].before = policy.temporary[index].before.withPlaceAliases(aliases)
            policy.temporary[index].after = policy.temporary[index].after.withPlaceAliases(aliases)
        }
        return policy
    }
}

/// Which places a kid's phone fences: iOS watches 20 regions per app at most, so with more places than fit, the nearest
/// ones and a circle around the phone that, once left, plans again (as Wife360 does, PLAN.md §19).
public enum FencePlan {
    public static let regionLimit = 20
    /// Every region but the re-plan circle.
    public static let maxPlaces = regionLimit - 1
    static let minimumReplanRadius = 200.0
    static let maximumReplanRadius = 50_000.0

    public struct Plan: Sendable, Equatable {
        public var places: [Place]
        /// The re-plan circle around the phone, in meters; nil when every place fits, or where the phone is isn't known.
        public var replanRadius: Double?

        public init(places: [Place], replanRadius: Double?) {
            self.places = places
            self.replanRadius = replanRadius
        }

        /// Whether a fix would make a better plan: places were left out with nothing to choose by.
        public var needsLocation: Bool = false
    }

    /// Places the kid's schedule uses (`pinned`) first, wherever the phone is, so a mode's place is always watched; then
    /// the nearest to the phone by the distance to their fence. The re-plan circle reaches the fence of the nearest one
    /// left out (200 m to 50 km), so the phone leaves it before reaching that place. Without a location, the rest go
    /// by name until one comes.
    public static func plan(places: [Place], pinned: Set<UUID> = [], latitude: Double?, longitude: Double?,
                            maxPlaces: Int = maxPlaces) -> Plan {
        var seen = Set<UUID>()
        let unique = places.filter { seen.insert($0.id).inserted }
        let limit = max(0, maxPlaces)
        guard unique.count > limit else { return Plan(places: unique, replanRadius: nil) }

        let edge: (Place) -> Double? = { place in
            guard let latitude, let longitude else { return nil }
            return max(0, Place.distance(latitude, longitude, place.latitude, place.longitude) - place.radius)
        }
        let order: (Place, Place) -> Bool = { a, b in
            let (ea, eb) = (edge(a) ?? 0, edge(b) ?? 0)
            if ea != eb { return ea < eb }
            return (a.name.localizedLowercase, a.id.uuidString) < (b.name.localizedLowercase, b.id.uuidString)
        }
        let first = unique.filter { pinned.contains($0.id) }.sorted(by: order).prefix(limit)
        let rest = unique.filter { !pinned.contains($0.id) }.sorted(by: order).prefix(limit - first.count)
        let chosen = Array(first) + Array(rest)
        let chosenIDs = Set(chosen.map(\.id))
        let nearestLeftOut = unique.filter { !chosenIDs.contains($0.id) }.compactMap(edge).min()
        var plan = Plan(places: chosen, replanRadius: nearestLeftOut.map {
            min(maximumReplanRadius, max(minimumReplanRadius, $0))
        })
        plan.needsLocation = latitude == nil || longitude == nil
        return plan
    }
}
