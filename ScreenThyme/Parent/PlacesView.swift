import BugFilerUI
import MapKit
import SwiftUI
import ThymeCore

/// The family's places (PLAN.md §19): a map of where kids' phones stayed over a range you choose, the places named so
/// far, and the spots not named yet. Visits to one spot are one circle (`VisitClusters`); a parent names it, and kids'
/// phones then watch it with a fence.
struct PlacesView: View {
    @Environment(AppModel.self) private var model
    @State private var kidFilter: UUID?
    @AppStorage("placesRange") private var range: PlacesRange = .month
    @State private var editing: PlaceEditor.Subject?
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
                    RangeChips(range: $range)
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
                                Button { editing = .place(place) } label: {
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
                                Button { editing = .cluster(cluster) } label: {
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
                    .listRowInsets(EdgeInsets())
                    // Fits the spots and the places visited in this range and kid (where each kid was last seen when the range has no visits, else all places),
                    // whenever that changes (`.automatic` framed the wrong spot). Other places stay on the map.
                    .onChange(of: fitPoints.map(\.id), initial: true) {
                        if let region = MKCoordinateRegion(fitting: fitPoints.map(\.coordinate)) {
                            position = .region(region)
                        }
                    }
                } footer: {
                    Text("Blue: the family's places. Orange: where a kid's phone stayed that no place covers, with the number of visits; tap one to name it. Each circle is as wide as iOS's guess of where the phone was is uncertain.")
                }
                if model.data.sortedKids.count > 1 {
                    Picker("Kid", selection: $kidFilter) {
                        Text("All kids").tag(UUID?.none)
                        ForEach(model.data.sortedKids) { Text($0.displayName).tag(UUID?.some($0.id)) }
                    }
                }
                Section {
                    ForEach(places) { place in
                        Button { editing = .place(place) } label: {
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
                        Text("No places yet. Name a spot below or on the map.").foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Places")
                } footer: {
                    Text("Use at a place counts there when a visit was inside its fence, or the phone's own fence said it was inside. Kids' phones watch \(FamilyPlaces.limit) places at most.")
                }
                Section {
                    ForEach(listed) { cluster in
                        Button { editing = .cluster(cluster) } label: { ClusterRow(cluster: cluster) }
                            .tint(.primary)
                    }
                    if clusters.isEmpty {
                        Text(visits.isEmpty ? "No visits reported \(range.period)." : "Every visit is at a named place.")
                            .foregroundStyle(.secondary)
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
                } footer: {
                    Text("Visits whose centers are within their accuracy of each other count as one spot. Use during these visits shows as \u{201C}Other locations\u{201D}; use outside any visit as \u{201C}While moving\u{201D}.")
                }
            }
            .navigationTitle("Places")
            .bugButton(help: .places)
            .refreshable { await model.refresh() }
            .sheet(item: $editing) { subject in
                PlaceEditor(subject: subject)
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

/// Names a spot, or renames, moves, resizes or removes a place. Dragging the map moves the center (the pin stays in
/// the middle); a new spot's name starts as the nearest named point on the map inside the fence.
struct PlaceEditor: View {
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
    @State private var name = ""
    @State private var radius = Place.defaultRadius
    @State private var address: String?
    /// Where the fence's center is: nil until the map moves it from the subject's own.
    @State private var center: CLLocationCoordinate2D?
    @State private var camera = MapCameraPosition.automatic
    /// The last name suggested from the map, replaced at the next suggestion unless the parent changed it.
    @State private var suggestedName: String?
    @State private var confirmingDelete = false
    /// Every kid's visits over the map's days, read once rather than at each keystroke.
    @State private var allVisits: [PlaceEvent] = []

    var body: some View {
        let place = draft
        let visits = allVisits.filter { visit in
            switch subject {
            case let .cluster(cluster): cluster.visits.contains { $0.id == visit.id }
            case .place: VisitClusters.place(of: visit, in: [place]) != nil
            }
        }
        NavigationStack {
            Form {
                Section {
                    Map(position: $camera) {
                        MapCircle(center: place.coordinate, radius: radius)
                            .foregroundStyle(.blue.opacity(0.18))
                            .stroke(.blue, lineWidth: 2)
                        ForEach(visits) { visit in
                            if let coordinate = visit.coordinate {
                                MapCircle(center: coordinate, radius: max(visit.accuracy ?? 0, 5))
                                    .foregroundStyle(.orange.opacity(0.1))
                                    .stroke(.orange, lineWidth: 1)
                            }
                        }
                    }
                    .overlay { CenterPin().allowsHitTesting(false) }
                    .onMapCameraChange(frequency: .continuous) { context in moveCenter(to: context.region.center) }
                    .frame(height: 260)
                    .listRowInsets(EdgeInsets())
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if let address { Text(address) }
                        Text("Drag the map to move the center.")
                    }
                }
                Section {
                    TextField("Name (like Home or School)", text: $name)
                    VStack(alignment: .leading) {
                        LabeledContent("Fence", value: Place.radiusText(radius))
                        // Over the choices, not meters: 25 m steps up to 1 km, 250 m after, up to 5 km.
                        Slider(value: radiusChoice, in: 0...Double(Place.radiusChoices.count - 1), step: 1)
                    }
                } footer: {
                    Text("Use during a visit inside the fence counts here. Kids' phones also watch the fence and note arriving and leaving; iOS misses crossings of fences under \(Int(Place.minimumRadius)) m.")
                }
                Section("Visits · \(visits.count)") {
                    ForEach(visits.prefix(30)) { visit in
                        VisitRow(visit: visit, showsKid: true)
                    }
                }
                if case .place = subject {
                    Section {
                        Button("Remove place", role: .destructive) { confirmingDelete = true }
                            .disabled(model.editsBlocked)
                    }
                }
            }
            .navigationTitle(isNew ? "Name this place" : place.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(place) }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || model.editsBlocked
                                  || isNew && model.data.places.count >= FamilyPlaces.limit)
                }
            }
            .confirmationDialog("Remove \(place.name)?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Remove", role: .destructive) { remove(place) }
            } message: {
                Text("Its visits show as other locations again. Kids' phones stop watching it.")
            }
        }
        .onAppear(perform: load)
        .task(id: String(format: "%.5f,%.5f", place.latitude, place.longitude)) { await lookUp(place) }
    }

    /// The address at the center and, for a new spot, a name; after the map stops for a moment.
    private func lookUp(_ place: Place) async {
        if center != nil {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
        }
        address = await Addresses.lookUp(latitude: place.latitude, longitude: place.longitude)
        guard isNew, !Task.isCancelled else { return }
        let suggestion = await Addresses.nearestPointOfInterest(latitude: place.latitude, longitude: place.longitude,
                                                                within: max(radius, Place.minimumRadius))
        guard !Task.isCancelled else { return }
        if name.isEmpty || name == suggestedName { name = suggestion ?? "" }
        suggestedName = suggestion
    }

    /// Follows the map: moves of under a meter (the map settling on the first frame) keep the exact center.
    private func moveCenter(to coordinate: CLLocationCoordinate2D) {
        let original = origin
        if center == nil,
           Place.distance(original.latitude, original.longitude, coordinate.latitude, coordinate.longitude) < 1 {
            return
        }
        center = coordinate
    }

    private var origin: CLLocationCoordinate2D {
        switch subject {
        case let .cluster(cluster): cluster.coordinate
        case let .place(place): place.coordinate
        }
    }

    private var isNew: Bool {
        if case .cluster = subject { true } else { false }
    }

    private var draft: Place {
        let at = center ?? origin
        return Place(id: subject.id, name: name, latitude: at.latitude, longitude: at.longitude, radius: radius)
    }

    private func load() {
        allVisits = model.visits(kid: nil, range: .allTime).sorted { $0.at > $1.at }
        switch subject {
        case let .cluster(cluster):
            radius = cluster.suggestedRadius
        case let .place(place):
            name = place.name
            radius = place.radius
        }
        camera = Self.camera(around: origin, radius: radius)
    }

    /// The map around a fence, with room to see its edge.
    private static func camera(around center: CLLocationCoordinate2D, radius: Double) -> MapCameraPosition {
        .region(MKCoordinateRegion(center: center, latitudinalMeters: max(radius * 5, 600),
                                   longitudinalMeters: max(radius * 5, 600)))
    }

    /// The slider's place in `Place.radiusChoices`. A fence between two choices keeps its size until the slider moves.
    private var radiusChoice: Binding<Double> {
        Binding {
            Double(Place.radiusChoiceIndex(nearest: radius))
        } set: { index in
            let index = min(max(Int(index.rounded()), 0), Place.radiusChoices.count - 1)
            guard index != Place.radiusChoiceIndex(nearest: radius) else { return }
            let choice = Place.radiusChoices[index]
            radius = choice
            // Zoom to keep the whole fence on the map: a 5 km fence fills a map framed for 150 m.
            camera = Self.camera(around: center ?? origin, radius: choice)
        }
    }

    private func save(_ place: Place) {
        var place = place
        place.name = name.trimmingCharacters(in: .whitespaces)
        var places = model.data.places
        if let index = places.firstIndex(where: { $0.id == place.id }) {
            places[index] = place
        } else {
            // A new id: the cluster's is its first visit's.
            place.id = UUID()
            places.append(place)
        }
        // Closes once saved: without Face ID the edit stays open, to try again or cancel.
        Task { if await model.save(places: places) { dismiss() } }
    }

    private func remove(_ place: Place) {
        let places = model.data.places.filter { $0.id != place.id }
        Task { if await model.save(places: places) { dismiss() } }
    }
}

/// The fence's center, fixed in the middle of the editor's map: a pin whose point is the center.
private struct CenterPin: View {
    var body: some View {
        ZStack {
            Circle().fill(.blue).frame(width: 8, height: 8).overlay(Circle().stroke(.white, lineWidth: 1.5))
            Image(systemName: "mappin")
                .font(.title)
                .foregroundStyle(.red)
                .shadow(radius: 1)
                .alignmentGuide(VerticalAlignment.center) { $0[.bottom] }
        }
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
