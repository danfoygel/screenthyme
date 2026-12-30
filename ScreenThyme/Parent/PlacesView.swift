import BugFilerUI
import MapKit
import SwiftUI
import ThymeCore

/// The family's places (PLAN.md §19): a map of where kids' phones stayed over a range you choose, the family's places
/// (Wife360's: added and changed there, `Wife360PlaceFetch`), and the spots no place covers. Visits to one spot are one
/// circle (`VisitClusters`).
struct PlacesView: View {
    @Environment(AppModel.self) private var model
    @State private var kidFilter: UUID?
    @AppStorage("placesRange") private var range: PlacesRange = .month
    @State private var showing: PlaceDetail.Subject?
    @State private var position = MapCameraPosition.automatic
    @State private var spotOrder = SpotOrder.mostVisits

    private struct FitPoint {
        let id: UUID
        let coordinate: CLLocationCoordinate2D
    }

    private enum SpotOrder: String, CaseIterable {
        case mostVisits = "Most visits"
        case mostRecent = "Most recent"
    }

    var body: some View {
        let places = model.data.places
        let visits = model.visits(kid: kidFilter, range: range)
        let clusters = VisitClusters.build(visits, excluding: places)
        // The list only; the map keeps the clusters as built.
        let listed = spotOrder == .mostVisits ? clusters : clusters.sorted {
            ($0.lastVisit ?? .distantPast, $0.visits.count) > ($1.lastVisit ?? .distantPast, $1.visits.count)
        }
        let counts = Dictionary(grouping: visits.compactMap { VisitClusters.place(of: $0, in: places)?.id }, by: { $0 })
            .mapValues(\.count)
        let visitedPlaces = places.filter { counts[$0.id] != nil }
        // With no visit in the range, the map frames where each kid was last seen, not every place.
        let lastSeen = visits.isEmpty ? model.lastVisitsBefore(kid: kidFilter, range: range) : []
        let fitted: [FitPoint] = clusters.map { FitPoint(id: $0.id, coordinate: $0.coordinate) }
            + visitedPlaces.map { FitPoint(id: $0.id, coordinate: $0.coordinate) }
            + lastSeen.compactMap { visit in
                visit.latitude.flatMap { lat in visit.longitude.map { FitPoint(id: visit.id, coordinate: .init(latitude: lat, longitude: $0)) } }
            }
        let fitPoints = fitted.isEmpty ? places.map { FitPoint(id: $0.id, coordinate: $0.coordinate) } : fitted
        NavigationStack {
            List {
                RebuildingNotice()
                Section {
                    RangeChips(range: $range).walkthroughTarget("places.range")
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                Section {
                    Map(position: $position) {
                        ForEach(places) { place in
                            MapCircle(center: place.coordinate, radius: place.radius)
                                .foregroundStyle(.blue.opacity(0.18))
                                .stroke(.blue, lineWidth: 2)
                            Annotation(place.name, coordinate: place.coordinate) {
                                Button { showing = .place(place) } label: {
                                    Image(systemName: "mappin.circle.fill")
                                        .font(.title2)
                                        .foregroundStyle(.white, .blue)
                                }
                                // A List row with default-style buttons fires them on a tap anywhere in the row, so a tap on
                                // empty map opened some other spot. Borderless buttons take only their own taps.
                                .buttonStyle(.borderless)
                            }
                        }
                        ForEach(clusters) { cluster in
                            MapCircle(center: cluster.coordinate, radius: max(cluster.accuracy, 25))
                                .foregroundStyle(.orange.opacity(0.18))
                                .stroke(.orange, lineWidth: 1.5)
                            Annotation("", coordinate: cluster.coordinate) {
                                Button { showing = .cluster(cluster) } label: {
                                    Text("\(cluster.visits.count)")
                                        .font(.caption.bold())
                                        .foregroundStyle(.white)
                                        .frame(minWidth: 24, minHeight: 24)
                                        .background(Circle().fill(.orange))
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }
                    .frame(height: 320)
                    .walkthroughTarget("places.map")
                    .listRowInsets(EdgeInsets())
                    // Fits the spots and the places visited in this range and kid (where each kid was last seen when the range has no visits, else all places),
                    // whenever that changes (`.automatic` framed the wrong spot). Other places stay on the map.
                    .onChange(of: fitPoints.map(\.id), initial: true) {
                        if let region = MKCoordinateRegion(fitting: fitPoints.map(\.coordinate)) {
                            position = .region(region)
                        }
                    }
                } footer: {
                    Text("Blue: the family's places. Orange: where a kid's phone stayed that no place covers, with the number of visits; tap one to see its visits. Each circle is as wide as iOS's guess of where the phone was is uncertain.")
                }
                if model.data.sortedKids.count > 1 {
                    Picker("Kid", selection: $kidFilter) {
                        Text("All kids").tag(UUID?.none)
                        ForEach(model.data.sortedKids) { Text($0.displayName).tag(UUID?.some($0.id)) }
                    }
                    .walkthroughTarget("places.kid")
                }
                Section { WalkthroughRows("places.list") {
                    ForEach(places) { place in
                        Button { showing = .place(place) } label: {
                            LabeledContent {
                                Text("\(counts[place.id] ?? 0) visits")
                            } label: {
                                Label {
                                    Text(place.name)
                                    Text("\(Place.radiusText(place.radius)) fence")
                                } icon: {
                                    Image(systemName: "mappin.circle.fill").foregroundStyle(.blue)
                                }
                            }
                        }
                        .tint(.primary)
                    }
                    if places.isEmpty {
                        Text("No places yet. Add them in Wife360 › Places.").foregroundStyle(.secondary)
                    }
                } } header: {
                    Text("Places").walkthroughScrollAnchor("places.list")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("The family's places come from Wife360: add or change them in Wife360 › Places. Use at a place counts there when a visit was inside its fence, or the phone's own fence said it was inside.")
                        if let attempt = Wife360PlaceFetch.lastAttempt, !attempt.worked {
                            Text("Wife360, \(attempt.at.formatted(date: .abbreviated, time: .shortened)): \(attempt.summary)")
                                .foregroundStyle(.orange)
                        }
                    }
                }
                Section {
                    ForEach(listed) { cluster in
                        Button { showing = .cluster(cluster) } label: { ClusterRow(cluster: cluster) }
                            .tint(.primary)
                            .walkthroughArea("places.spots")
                    }
                    if clusters.isEmpty {
                        Text(visits.isEmpty ? "No visits reported \(range.period)." : "Every visit is at a named place.")
                            .foregroundStyle(.secondary)
                            .walkthroughArea("places.spots")
                    }
                } header: {
                    HStack {
                        Text("Not named yet")
                        Spacer()
                        Picker("Sort", selection: $spotOrder) {
                            ForEach(SpotOrder.allCases, id: \.self) { Text($0.rawValue) }
                        }
                        .textCase(nil)
                    }
                    .walkthroughScrollAnchor("places.spots")
                } footer: {
                    Text("Visits whose centers are within their accuracy of each other count as one spot. Use during these visits shows as \u{201C}Other locations\u{201D}; use outside any visit as \u{201C}While moving\u{201D}.")
                }
            }
            .navigationTitle("Places")
            .walkthrough(Walkthroughs.places(hasKids: model.data.sortedKids.count > 1), help: .places)
            .bugButton()
            .refreshable { await model.refresh() }
            .sheet(item: $showing) { subject in
                PlaceDetail(subject: subject)
            }
        }
    }
}

/// The Places range as chips above the map.
private struct RangeChips: View {
    @Binding var range: PlacesRange

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(PlacesRange.allCases, id: \.self) { option in
                    Button { range = option } label: {
                        Text(option.title)
                            .font(.subheadline)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(range == option ? Color.accentColor : Color(.secondarySystemFill)))
                            .foregroundStyle(range == option ? Color.white : Color.primary)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityAddTraits(range == option ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
        }
    }
}

/// A spot not named yet: its address, visits and accuracy.
private struct ClusterRow: View {
    @Environment(AppModel.self) private var model
    let cluster: VisitCluster
    @State private var address: String?
    /// The name the editor would start with: the nearest named point on the map inside the editor's starting fence.
    @State private var nearName: String?

    var body: some View {
        Label {
            Text(address ?? String(format: "%.5f, %.5f", cluster.latitude, cluster.longitude))
            if let nearName { Text("near \(nearName)") }
            Text(summary)
        } icon: {
            Image(systemName: "mappin.and.ellipse").foregroundStyle(.orange)
        }
        .task(id: cluster.id) {
            address = await Addresses.lookUp(latitude: cluster.latitude, longitude: cluster.longitude)
            // No address usually means MapKit is throttling us: leave the quota for the editor's own suggestion.
            guard address != nil else { return }
            nearName = await Addresses.nearestPointOfInterest(latitude: cluster.latitude, longitude: cluster.longitude,
                                                              within: cluster.suggestedRadius)
        }
    }

    private var summary: String {
        let kids = cluster.kids.compactMap { model.data.kids[$0]?.displayName }.sorted().joined(separator: ", ")
        let last = cluster.lastVisit.map { " · last \($0.formatted(.dateTime.month(.abbreviated).day()))" } ?? ""
        return "\(cluster.visits.count) \(cluster.visits.count == 1 ? "visit" : "visits") · ±\(Int(cluster.accuracy)) m\(last)"
            + (kids.isEmpty ? "" : " · \(kids)")
    }
}

/// A place or a spot no place covers: its fence or circle on a map, its address and its visits. Places are added and
/// changed in Wife360, not here.
struct PlaceDetail: View {
    enum Subject: Identifiable {
        case cluster(VisitCluster)
        case place(Place)

        var id: UUID {
            switch self {
            case let .cluster(cluster): cluster.id
            case let .place(place): place.id
            }
        }
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let subject: Subject
    @State private var address: String?
    @State private var camera = MapCameraPosition.automatic
    /// Every kid's visits over the map's days, read once.
    @State private var allVisits: [PlaceEvent] = []

    var body: some View {
        let visits = allVisits.filter { visit in
            switch subject {
            case let .cluster(cluster): cluster.visits.contains { $0.id == visit.id }
            case let .place(place): VisitClusters.place(of: visit, in: [place]) != nil
            }
        }
        NavigationStack {
            Form {
                Section {
                    Map(position: $camera) {
                        MapCircle(center: center, radius: radius)
                            .foregroundStyle(color.opacity(0.18))
                            .stroke(color, lineWidth: 2)
                        ForEach(visits) { visit in
                            if let coordinate = visit.coordinate {
                                MapCircle(center: coordinate, radius: max(visit.accuracy ?? 0, 5))
                                    .foregroundStyle(.orange.opacity(0.1))
                                    .stroke(.orange, lineWidth: 1)
                            }
                        }
                    }
                    .frame(height: 260)
                    .listRowInsets(EdgeInsets())
                } footer: {
                    if let address { Text(address) }
                }
                Section {
                    switch subject {
                    case let .place(place):
                        LabeledContent("Fence", value: Place.radiusText(place.radius))
                    case let .cluster(cluster):
                        LabeledContent("Visits within", value: "±\(Int(cluster.accuracy)) m")
                    }
                } footer: {
                    Text(isPlace
                         ? "Change or remove it in Wife360 › Places. Use during a visit inside the fence counts here; kids' phones also watch the fence and note arriving and leaving."
                         : "To make it a place, add it in Wife360 › Places. Until then, use during these visits shows as \u{201C}Other locations\u{201D}.")
                }
                Section("Visits · \(visits.count)") {
                    ForEach(visits.prefix(30)) { visit in
                        VisitRow(visit: visit, showsKid: true)
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .onAppear(perform: load)
        .task { address = await Addresses.lookUp(latitude: center.latitude, longitude: center.longitude) }
    }

    private var isPlace: Bool {
        if case .place = subject { true } else { false }
    }

    private var title: String {
        switch subject {
        case let .place(place): place.name
        case .cluster: "Not a place"
        }
    }

    private var center: CLLocationCoordinate2D {
        switch subject {
        case let .cluster(cluster): cluster.coordinate
        case let .place(place): place.coordinate
        }
    }

    private var radius: Double {
        switch subject {
        case let .cluster(cluster): max(cluster.accuracy, 25)
        case let .place(place): place.radius
        }
    }

    private var color: Color { isPlace ? .blue : .orange }

    private func load() {
        allVisits = model.visits(kid: nil, range: .allTime).sorted { $0.at > $1.at }
        camera = .region(MKCoordinateRegion(center: center, latitudinalMeters: max(radius * 5, 600),
                                            longitudinalMeters: max(radius * 5, 600)))
    }
}

/// One visit: when, how precise, and (on the map's lists) whose.
struct VisitRow: View {
    @Environment(AppModel.self) private var model
    let visit: PlaceEvent
    var showsKid = false

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(times).monospacedDigit()
                if showsKid, let kid = visit.kidID.flatMap({ model.data.kids[$0] }) {
                    Text(kid.displayName).font(.caption).foregroundStyle(kid.color)
                }
            }
            Spacer()
            if let accuracy = visit.accuracy {
                Text("±\(Int(accuracy)) m").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var times: String {
        let day = visit.at.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        return "\(day), \(Format.time(visit.at))–\(visit.departure.map(Format.time) ?? "now")"
    }
}

extension MKCoordinateRegion {
    /// Around every coordinate, with a margin, and at least 1 km across; nil without any.
    init?(fitting coordinates: [CLLocationCoordinate2D]) {
        guard let first = coordinates.first else { return nil }
        var (minLat, maxLat, minLon, maxLon) = (first.latitude, first.latitude, first.longitude, first.longitude)
        for c in coordinates {
            (minLat, maxLat) = (min(minLat, c.latitude), max(maxLat, c.latitude))
            (minLon, maxLon) = (min(minLon, c.longitude), max(maxLon, c.longitude))
        }
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2)
        // About 1 km of latitude; the same width at this latitude.
        let minimum = 0.009
        self.init(center: center, span: MKCoordinateSpan(
            latitudeDelta: max((maxLat - minLat) * 1.4, minimum),
            longitudeDelta: max((maxLon - minLon) * 1.4, minimum / max(cos(center.latitude * .pi / 180), 0.1))))
    }
}

extension Place {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

extension VisitCluster {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

extension PlaceEvent {
    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}
