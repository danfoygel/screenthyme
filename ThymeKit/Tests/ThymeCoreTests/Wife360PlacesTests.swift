import Foundation
import Testing
@testable import ThymeCore

struct Wife360PlacesTests {
    /// As Wife360 writes a Place (`JSONEncoder.wife`: sorted keys, dates in milliseconds), with fields ScreenThyme skips.
    let payload = Data("""
    {"activity":null,"address":"1 Main St","coordinate":{"latitude":47.6,"longitude":-122.3},\
    "createdAt":1766400000000,"createdBy":"member-1","icon":"house.fill",\
    "id":"place-0b5f3c1e-8f7a-4c1b-9d2e-3a4b5c6d7e8f","name":"Home","radius":60,"starred":true}
    """.utf8)

    @Test func decodesWifePlaceKeepingItsUUID() throws {
        let place = try #require(Wife360Place.decode(payload: payload))
        #expect(place.name == "Home")
        #expect(place.placeID == UUID(uuidString: "0B5F3C1E-8F7A-4C1B-9D2E-3A4B5C6D7E8F"))
        let converted = place.place
        #expect(converted.latitude == 47.6 && converted.longitude == -122.3)
        // Raised to the smallest fence iOS notices, as Wife360 does.
        #expect(converted.radius == Place.minimumRadius)
    }

    @Test func otherRecordsAndOddIdsDecodeSafely() {
        #expect(Wife360Place.decode(payload: Data(#"{"id":"member-1","name":"Dan"}"#.utf8)) == nil)
        let odd = Wife360Place(id: "home", name: "Home", coordinate: .init(latitude: 0, longitude: 0), radius: 150)
        #expect(odd.placeID == odd.placeID)
        #expect(odd.placeID == Replay.stableUUID("wife360-place", "home"))
    }

    @Test func placesAreUniqueAndByName() {
        let a = Wife360Place(id: "place-\(UUID().uuidString)", name: "school", coordinate: .init(latitude: 0, longitude: 0), radius: 150)
        let b = Wife360Place(id: "place-\(UUID().uuidString)", name: "Home", coordinate: .init(latitude: 1, longitude: 0), radius: 150)
        #expect(Wife360Place.places([a, b, a]).map(\.name) == ["Home", "school"])
    }

    @Test func oldPlacesMatchTheWifePlaceWhereTheyWere() {
        let home = Place(name: "Home", latitude: 0, longitude: 0, radius: 150)
        let school = Place(name: "School", latitude: 0.02, longitude: 0, radius: 150)    // ~2.2 km away
        let park = Place(name: "Park", latitude: 0.05, longitude: 0, radius: 150)        // nothing in Wife360
        let pool = Place(name: "Pool", latitude: 0.04, longitude: 0, radius: 100)        // inside Town only
        let wifeHome = Place(name: "Home", latitude: 0.0008, longitude: 0, radius: 100)  // ~90 m off: same spot
        let wifeTown = Place(name: "Town", latitude: 0.03, longitude: 0, radius: 5000)  // around School and Pool
        let wifeNearSchool = Place(name: "School", latitude: 0.0205, longitude: 0, radius: 100)  // ~56 m off
        let aliases = PlaceAliases.build(old: [home, school, park, pool], new: [wifeHome, wifeTown, wifeNearSchool])
        #expect(aliases[home.id] == wifeHome.id)
        #expect(aliases[school.id] == wifeNearSchool.id)
        #expect(aliases[park.id] == nil)
        // A big place around a small one isn't it: the pool's mode doesn't spread over the town.
        #expect(aliases[pool.id] == nil)
        // A place already in both keeps its id.
        #expect(PlaceAliases.build(old: [wifeHome], new: [wifeHome]).isEmpty)
    }

    @Test func anOldPlaceMatchesTheSameNamedWifePlaceAroundIt() {
        // Wife360 drew it bigger and a little off: ~1.4 km apart, more than the old 1 km fence, inside the new 2.2 km one.
        let oldPark = Place(name: "Lakeside Park", latitude: 0, longitude: 0, radius: 1000)
        let wifePark = Place(name: " lakeside  park", latitude: 0.0128, longitude: 0, radius: 2184)
        #expect(PlaceAliases.build(old: [oldPark], new: [wifePark]) == [oldPark.id: wifePark.id])
        // Named otherwise, it's still a big place around a small one.
        let wifeTown = Place(name: "Town", latitude: 0.0128, longitude: 0, radius: 2184)
        #expect(PlaceAliases.build(old: [oldPark], new: [wifeTown]).isEmpty)
        // The same name, but its centre outside the new fence, isn't it.
        let wifeSmall = Place(name: "Lakeside Park", latitude: 0.0128, longitude: 0, radius: 1300)
        #expect(PlaceAliases.build(old: [oldPark], new: [wifeSmall]).isEmpty)
        // The nearest centre still wins over a farther one of the same name.
        let wifeNear = Place(name: "Lodge", latitude: 0.0001, longitude: 0, radius: 300)
        #expect(PlaceAliases.build(old: [oldPark], new: [wifePark, wifeNear]) == [oldPark.id: wifeNear.id])
    }

    @Test func aliasesMoveEventsAndScheduleGeofences() {
        let old = UUID(), new = UUID(), other = UUID()
        let event = PlaceEvent(kind: .enter, at: Date(), place: old)
        #expect(event.aliased([old: new]).place == new)
        #expect(PlaceEvent(kind: .visit, at: Date()).aliased([old: new]).place == nil)

        let swimming = ScheduleMode(name: "Swimming", geofence: ModeGeofence(place: old, miles: 2))
        let skiing = ScheduleMode(name: "Skiing", geofence: ModeGeofence(place: other))
        let reading = ScheduleMode(name: "Reading")
        let policy = Policy(kidID: UUID(), schedule: Schedule(modes: [swimming, skiing, reading]))
        let moved = policy.withPlaceAliases([old: new])
        #expect(moved.schedule.modes.map { $0.geofence?.place } == [new, other, nil])
        #expect(moved.schedule.modes[0].geofence?.miles == 2)
        #expect(moved.schedule.placeIDs == [new, other])
        #expect(policy.withPlaceAliases([:]) == policy)

        // A temporary change's policies too: one that ends puts back its `before`.
        var temporary = policy
        temporary.temporary = [TemporaryChange(id: UUID(), until: Date(), before: policy, after: policy)]
        let movedTemporary = temporary.withPlaceAliases([old: new]).temporary[0]
        #expect(movedTemporary.before.schedule.placeIDs == [new, other])
        #expect(movedTemporary.after.schedule.placeIDs == [new, other])
    }

    /// Places 1 km apart along the equator, 100 m fences.
    func row(_ count: Int) -> [Place] {
        (0..<count).map { Place(name: "P\($0)", latitude: 0, longitude: Double($0) * 0.009, radius: 100) }
    }

    @Test func everyPlaceFitsWithNoReplanCircle() {
        let places = row(FencePlan.maxPlaces)
        let plan = FencePlan.plan(places: places, latitude: nil, longitude: nil)
        #expect(plan.places == places)
        #expect(plan.replanRadius == nil)
        #expect(!plan.needsLocation)
    }

    @Test func nearestPlacesAndACircleToTheNextOne() throws {
        let places = row(25)
        // At P10: the nearest 19 are P1…P19.
        let plan = FencePlan.plan(places: places, latitude: 0, longitude: 10 * 0.009)
        #expect(plan.places.count == FencePlan.maxPlaces)
        #expect(Set(plan.places.map(\.name)) == Set((1...19).map { "P\($0)" }))
        // P0 (or P20) is ~10 km away, less its 100 m fence.
        let radius = try #require(plan.replanRadius)
        #expect(abs(radius - (Place.distance(0, 0, 0, 10 * 0.009) - 100)) < 1)
        #expect(!plan.needsLocation)
    }

    @Test func pinnedPlacesAreFencedWhereverThePhoneIs() {
        let places = row(25)
        let far = places[24]
        let plan = FencePlan.plan(places: places, pinned: [far.id], latitude: 0, longitude: 0)
        #expect(plan.places.first == far)
        #expect(plan.places.count == FencePlan.maxPlaces)
        // P0…P17 besides P24: P18 is the nearest left out.
        #expect(Set(plan.places.map(\.name)) == Set((0...17).map { "P\($0)" } + ["P24"]))
    }

    @Test func replanCircleIsClampedAndWaitsForALocation() {
        // 20 places all at one spot: the next left out is right here, so the circle is the smallest.
        let crowded = (0..<20).map { Place(name: "Q\($0)", latitude: 0, longitude: 0, radius: 100) }
        #expect(FencePlan.plan(places: crowded, latitude: 0, longitude: 0).replanRadius == 200)
        let unknown = FencePlan.plan(places: row(25), latitude: nil, longitude: nil)
        #expect(unknown.places.count == FencePlan.maxPlaces)
        #expect(unknown.replanRadius == nil)
        #expect(unknown.needsLocation)
    }

    @Test func fetchReportCountsTimeWithoutPlaces() {
        let start = at(8, 0)
        // A first attempt that brought none starts the count; later ones keep it.
        let first = Wife360FetchReport.after(nil, at: start, outcome: "failed: CKError 9", worked: false, places: nil)
        #expect(first.withoutPlacesSince == start)
        let second = Wife360FetchReport.after(first, at: start + 1800, outcome: "not in a Wife360 family", worked: false,
                                              places: nil)
        #expect(second == Wife360FetchReport(at: start + 1800, outcome: "not in a Wife360 family", worked: false,
                                             withoutPlacesSince: start))
        // Places end it; a failure after that keeps them, so the count doesn't start again.
        let worked = Wife360FetchReport.after(second, at: start + 3600, outcome: "3 places", worked: true, places: 3)
        #expect(worked.withoutPlacesSince == nil)
        let failed = Wife360FetchReport.after(worked, at: start + 5400, outcome: "failed: CKError 4", worked: false,
                                              places: 3)
        #expect(failed.withoutPlacesSince == nil)
        // A fetch that found none starts it again.
        let none = Wife360FetchReport.after(failed, at: start + 7200, outcome: "0 places", worked: true, places: 0)
        #expect(none.withoutPlacesSince == start + 7200)
    }
}
