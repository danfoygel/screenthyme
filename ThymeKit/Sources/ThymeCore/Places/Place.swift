import Foundation

/// A place a kid's phone watches with a geofence: home, school (PLAN.md §19). The family's come from Wife360
/// (`Wife360Place`), where parents add and change them.
public struct Place: Codable, Sendable, Hashable, Identifiable {
    public var id: UUID
    public var name: String
    public var latitude: Double
    public var longitude: Double
    /// Meters. iOS doesn't notice crossings of fences much smaller than about 100 m.
    public var radius: Double

    public static let defaultRadius: Double = 150
    /// The smallest fence a parent can set: iOS misses crossings of smaller ones.
    public static let minimumRadius: Double = 100
    /// The largest fence a parent can set: big enough for a ski area or a campus, where a smaller fence turns a
    /// place's mode off at each trip past its edge.
    public static let maximumRadius: Double = 5000
    /// The largest fence suggested for a spot kids' phones stayed at: a vague visit's spread shouldn't make one huge.
    public static let maximumSuggestedRadius: Double = 1000

    /// The fence sizes a parent picks from: 25 m apart up to 1 km, then 250 m apart up to `maximumRadius`, so a
    /// slider over them stays fine-grained where most places are.
    public static let radiusChoices: [Double] =
        Array(stride(from: minimumRadius, through: 1000, by: 25)) + Array(stride(from: 1250, through: maximumRadius, by: 250))

    /// The index in `radiusChoices` of the choice nearest `radius` (a fence saved before, or suggested, may be between).
    public static func radiusChoiceIndex(nearest radius: Double) -> Int {
        radiusChoices.indices.min { abs(radiusChoices[$0] - radius) < abs(radiusChoices[$1] - radius) } ?? 0
    }

    /// A fence's size for display: meters under 1 km ("150 m"), else kilometers ("1 km", "2.5 km").
    public static func radiusText(_ radius: Double) -> String {
        guard radius >= 1000 else { return "\(Int(radius.rounded())) m" }
        let tenths = (radius / 100).rounded()
        return tenths.truncatingRemainder(dividingBy: 10) == 0
            ? "\(Int(tenths / 10)) km" : String(format: "%.1f km", tenths / 10)
    }

    public init(id: UUID = UUID(), name: String, latitude: Double, longitude: Double, radius: Double = Place.defaultRadius) {
        self.id = id
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.radius = radius
    }

    /// Whether a point (with its accuracy, in meters) may be inside the fence.
    public func contains(latitude: Double, longitude: Double, accuracy: Double = 0) -> Bool {
        Place.distance(self.latitude, self.longitude, latitude, longitude) <= radius + max(accuracy, 0)
    }

    /// Great-circle distance in meters (haversine).
    public static func distance(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let radians = Double.pi / 180
        let dLat = (lat2 - lat1) * radians
        let dLon = (lon2 - lon1) * radians
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1 * radians) * cos(lat2 * radians) * sin(dLon / 2) * sin(dLon / 2)
        return 6_371_000 * 2 * atan2(a.squareRoot(), (1 - a).squareRoot())
    }
}

/// A name for a new place, from the map's named points (a school, a park, a shop): the nearest one inside the fence,
/// or nil without one.
public enum PlaceNameSuggestion {
    public struct Candidate: Sendable, Hashable {
        public var name: String
        public var latitude: Double
        public var longitude: Double

        public init(name: String, latitude: Double, longitude: Double) {
            self.name = name
            self.latitude = latitude
            self.longitude = longitude
        }
    }

    public static func nearest(_ candidates: [Candidate], latitude: Double, longitude: Double, within radius: Double) -> String? {
        candidates
            .map { (name: $0.name.trimmingCharacters(in: .whitespacesAndNewlines),
                    distance: Place.distance(latitude, longitude, $0.latitude, $0.longitude)) }
            .filter { !$0.name.isEmpty && $0.distance <= radius }
            .min { $0.distance < $1.distance }?
            .name
    }
}

/// The family's places, all in one. Before places came from Wife360, parents saved them in ScreenThyme as one record
/// under a fixed name, which phones fetched by name: it's kept, and read, only to move what used its places to
/// Wife360's (`PlaceAliases`). Phones also keep Wife360's places in this form, as last fetched (PLAN.md §19).
public struct FamilyPlaces: Codable, Sendable, Hashable, Identifiable {
    public static let fixedID = Replay.stableUUID("family-places")

    public var id: UUID
    public var places: [Place]
    public var updatedAt: Date

    public init(places: [Place], updatedAt: Date = Date()) {
        self.id = Self.fixedID
        self.places = places
        self.updatedAt = updatedAt
    }
}

/// What iOS told the kid app about where the phone is: a geofence crossing or a visit (PLAN.md §19).
/// Uploaded to the family zone for parents; never in the journal, whose notes go into bug reports.
public struct PlaceEvent: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        /// The phone is inside `place`'s fence (also iOS's first answer after a fence is added).
        case enter
        case exit
        /// iOS noticed the phone staying somewhere, from `at` until `departure` (nil while still there).
        /// It reports each visit twice: on arrival, then again with the departure.
        case visit
    }

    /// Which of iOS's two geofence APIs reported a crossing (PLAN.md §19).
    public enum Source: String, Codable, Sendable {
        /// `CLMonitor` (iOS 17): dropped after the comparison; only in older events.
        case monitor
        /// `CLLocationManager` region monitoring, the older API, and the one kept.
        case region
    }

    public var id: UUID
    /// Whose phone: set when recorded, and at upload for events from before uploads.
    public var kidID: UUID?
    public var kind: Kind
    /// When it happened, by iOS's account.
    public var at: Date
    /// When the app heard about it: how late iOS is.
    public var observedAt: Date
    public var place: UUID?
    /// For crossings; nil in events from before the comparison, which were all `monitor`'s.
    public var source: Source?
    public var departure: Date?
    public var latitude: Double?
    public var longitude: Double?
    /// Meters.
    public var accuracy: Double?

    public init(id: UUID = UUID(), kidID: UUID? = nil, kind: Kind, at: Date, observedAt: Date = Date(),
                place: UUID? = nil, source: Source? = nil, departure: Date? = nil, latitude: Double? = nil,
                longitude: Double? = nil, accuracy: Double? = nil) {
        self.id = id
        self.kidID = kidID
        self.kind = kind
        self.at = at
        self.observedAt = observedAt
        self.place = place
        self.source = source
        self.departure = departure
        self.latitude = latitude
        self.longitude = longitude
        self.accuracy = accuracy
    }

    public var delay: TimeInterval { observedAt.timeIntervalSince(departure ?? at) }

    /// The day the parents' mirror files it under: when it happened.
    public var day: DayKey { DayKey(at) }
}
