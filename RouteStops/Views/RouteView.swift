import MapKit
import SwiftUI

/// Idea 1: pick a category, see good places along the route, drag one onto the trip to add it as a stop.
struct RouteView: View {
    @Environment(TripPlanner.self) private var planner
    @EnvironmentObject private var location: LocationProvider
    @State private var showingDestination = false
    @State private var isRouting = false
    @State private var camera: MapCameraPosition = .automatic
    @State private var selection: String?
    @State private var showingImporter = false
    @State private var showingItinerary = false
    @State private var isDropTargeted = false
    /// The region on screen, kept up to date so the zoom buttons know what to scale.
    @State private var visibleRegion: MKCoordinateRegion?

    var body: some View {
        @Bindable var planner = planner
        let candidates = planner.visibleCandidates

        NavigationStack {
            map(candidates: candidates)
                .safeAreaInset(edge: .top, spacing: 0) {
                    VStack(spacing: 0) {
                        whereToBar
                        CategoryBar(selected: $planner.selectedCategory)
                    }
                    .background(.regularMaterial)
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    bottomPanel(candidates: candidates)
                }
                .overlay(alignment: .trailing) {
                    zoomButtons
                        .padding(.trailing, 10)
                }
                .navigationTitle(planner.route?.name ?? "Around you")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            showingImporter = true
                        } label: {
                            Label("Import GPX", systemImage: "square.and.arrow.down")
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Picker("Mode", selection: $planner.mode) {
                            ForEach(TravelMode.allCases) { mode in
                                Image(systemName: mode.symbol).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 100)
                    }
                }
                .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.gpxRoute, .xml]) { result in
                    if case .success(let url) = result {
                        planner.importRoute(from: url)
                        selection = nil
                        camera = .automatic
                    }
                }
                .sheet(isPresented: $showingDestination) {
                    DestinationSearchView(
                        onPick: { completion in Task { await buildRoute(to: .search(completion)) } },
                        onDemo: {
                            planner.loadDemoRoute()
                            selection = nil
                            camera = .automatic
                        }
                    )
                }
                .onChange(of: location.current) { _, newValue in
                    guard let newValue else { return }
                    planner.origin = newValue
                    planner.updateLivePosition(newValue)
                }
                .onAppear { location.startFollowing() }
                .sheet(isPresented: $showingItinerary) {
                    ItineraryView()
                        .presentationDetents([.medium, .large])
                }
        }
    }

    // MARK: Destination

    /// "Where to?" button, plus a status line while live tracking has no fix yet.
    private var whereToBar: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                showingDestination = true
            } label: {
                HStack(spacing: 8) {
                    if isRouting {
                        ProgressView()
                    } else {
                        Image(systemName: planner.isLive ? "location.fill" : "magnifyingglass")
                            .foregroundStyle(planner.isLive ? Color.blue : Color.secondary)
                    }
                    Text(planner.route?.name ?? "Where to?")
                        .foregroundStyle(planner.route == nil ? Color.secondary : Color.primary)
                        .lineLimit(1)
                    Spacer()
                    if planner.isLive, let finish = planner.finishTime {
                        Text("Arrive \(finish.shortTime)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.leading, 12)
                .padding(.trailing, planner.route == nil ? 12 : 40)
                .padding(.vertical, 10)
                .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .disabled(isRouting)
            .overlay(alignment: .trailing) {
                if planner.route != nil {
                    Button {
                        withAnimation { planner.clearRoute() }
                        selection = nil
                        camera = .automatic
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear route, show places around you")
                }
            }

            if let status = locationStatus {
                Label(status, systemImage: "location.slash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal)
        .padding(.top, 8)
    }

    private var locationStatus: String? {
        if location.isDenied {
            return "Location is off for Route Stops. Turn it on in Settings to start from where you are."
        }
        guard location.current == nil else { return nil }
        #if targetEnvironment(simulator)
        return "No location yet. In the Simulator, choose Features > Location > Custom Location."
        #else
        return "Finding your location…"
        #endif
    }

    @MainActor
    private func buildRoute(to destination: LiveRouting.Destination) async {
        isRouting = true
        defer { isRouting = false }
        location.startFollowing()
        do {
            let route = try await LiveRouting.route(from: location.current, fallback: LocationProvider.home,
                                                    to: destination, mode: planner.mode)
            planner.setLiveRoute(route)
            selection = nil
            camera = .automatic
        } catch {
            planner.loadError = "Couldn't find a route there. \(error.localizedDescription)"
        }
    }

    // MARK: Map

    private func map(candidates: [Candidate]) -> some View {
        let routeCoordinates = planner.route?.points.map(\.coordinate) ?? []
        let ends = routeEnds
        let pins = candidates.filter { !planner.isStop($0.id) }
        let stops = Array(planner.stops.enumerated())
        let reach = planner.route == nil ? [ReachCircle(center: planner.origin, radius: planner.reachRadius)] : []

        return Map(position: $camera, selection: $selection) {
            // How far you can get in the chosen minutes, when there's no route.
            ForEach(reach) { circle in
                MapCircle(center: circle.center.coordinate, radius: circle.radius)
                    .foregroundStyle(Color.blue.opacity(0.08))
                    .stroke(Color.blue.opacity(0.35), lineWidth: 1)
            }

            MapPolyline(coordinates: routeCoordinates)
                .stroke(.blue.opacity(0.8), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))

            ForEach(ends) { end in
                Marker(end.title, systemImage: end.symbol, coordinate: end.point.coordinate)
                    .tint(end.color)
            }

            ForEach(pins) { candidate in
                Marker(candidate.place.name, systemImage: candidate.place.category.symbol,
                       coordinate: candidate.place.location.coordinate)
                    .tint(candidate.openAtETA == false ? Color.gray : candidate.place.category.color)
                    .tag(candidate.id)
            }

            ForEach(stops, id: \.element.id) { index, stop in
                Annotation(stop.place.name, coordinate: stop.place.location.coordinate) {
                    StopBadge(number: index + 1, category: stop.place.category)
                }
                .tag(stop.id)
            }

            UserAnnotation()
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .mapControls {
            MapUserLocationButton()
            MapCompass()
            MapScaleView()
        }
        .onMapCameraChange(frequency: .onEnd) { context in
            visibleRegion = context.region
        }
    }

    // MARK: Zoom

    /// Pinch and double-tap zoom work too; these buttons make it easy in the simulator and one-handed.
    private var zoomButtons: some View {
        VStack(spacing: 0) {
            Button { zoom(by: 0.5) } label: {
                Image(systemName: "plus").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Zoom in")
            Divider().frame(width: 44)
            Button { zoom(by: 2) } label: {
                Image(systemName: "minus").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Zoom out")
        }
        .font(.title3.weight(.semibold))
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
    }

    /// factor < 1 zooms in, > 1 zooms out. Clamped between about a block and the whole city.
    private func zoom(by factor: Double) {
        guard let region = visibleRegion else { return }
        let latDelta = min(max(region.span.latitudeDelta * factor, 0.002), 1.5)
        let lngDelta = min(max(region.span.longitudeDelta * factor, 0.002), 1.5)
        withAnimation(.easeInOut(duration: 0.3)) {
            camera = .region(MKCoordinateRegion(
                center: region.center,
                span: MKCoordinateSpan(latitudeDelta: latDelta, longitudeDelta: lngDelta)))
        }
    }

    private struct ReachCircle: Identifiable {
        let center: GeoPoint
        let radius: Double
        var id: String { "reach" }
    }

    private struct RouteEnd: Identifiable {
        let id: String
        let title: String
        let symbol: String
        let color: Color
        let point: GeoPoint
    }

    private var routeEnds: [RouteEnd] {
        guard let route = planner.route, let start = route.start, let end = route.end else { return [] }
        return [RouteEnd(id: "start", title: "Start \(planner.startTime.shortTime)", symbol: "flag.fill",
                         color: .green, point: start),
                RouteEnd(id: "finish", title: "Finish", symbol: "flag.checkered", color: .black, point: end)]
    }

    // MARK: Bottom panel

    private func bottomPanel(candidates: [Candidate]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                if let category = planner.selectedCategory {
                    Text(summary(for: category, count: candidates.count))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Pick a category to see places.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                minutesMenu
            }
            .padding(.horizontal)

            if !candidates.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 12) {
                            ForEach(candidates) { candidate in
                                CandidateCard(
                                    candidate: candidate,
                                    isStop: planner.isStop(candidate.id),
                                    isSelected: selection == candidate.id,
                                    isSaved: planner.savedPlaceIDs.contains(candidate.id),
                                    onToggleStop: {
                                        if candidate.isAlongRoute {
                                            toggleStop(candidate.id)
                                        } else {
                                            Task { await buildRoute(to: .place(candidate.place)) }
                                        }
                                    },
                                    onToggleSaved: { planner.toggleSaved(candidate.id) }
                                )
                                .id(candidate.id)
                                .onTapGesture { focus(on: candidate) }
                                .draggable(candidate.id) {
                                    Label(candidate.place.name, systemImage: candidate.place.category.symbol)
                                        .padding(8)
                                        .background(.thickMaterial, in: Capsule())
                                }
                            }
                        }
                        .padding(.horizontal)
                    }
                    .frame(height: 150)
                    .onChange(of: selection) { _, newValue in
                        guard let newValue else { return }
                        withAnimation { proxy.scrollTo(newValue, anchor: .center) }
                    }
                }
            }

            tripBar
                .padding(.horizontal)
        }
        .padding(.vertical, 12)
        .background(.regularMaterial)
    }

    /// Drop target and summary for the trip. Drag a card here to add it as a stop.
    private var tripBar: some View {
        Button {
            showingItinerary = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: isDropTargeted ? "plus.circle.fill" : "list.number")
                    .font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(planner.stops.isEmpty ? "Drag a place here to add a stop" : stopsTitle)
                        .font(.subheadline.weight(.semibold))
                    if let finish = planner.finishTime {
                        Text("Leave \(planner.startTime.shortTime) · arrive \(finish.shortTime)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                HStack(spacing: -6) {
                    ForEach(Array(planner.stops.prefix(5).enumerated()), id: \.element.id) { index, stop in
                        StopBadge(number: index + 1, category: stop.place.category)
                    }
                }
                Image(systemName: "chevron.up")
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 14)
                    .fill(isDropTargeted ? Color.accentColor.opacity(0.2) : Color(.secondarySystemBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(isDropTargeted ? Color.accentColor : .clear, style: StrokeStyle(lineWidth: 2, dash: [6]))
            )
        }
        .buttonStyle(.plain)
        .dropDestination(for: String.self) { ids, _ in
            var added = false
            for id in ids where planner.addStop(placeID: id) { added = true }
            return added
        } isTargeted: { targeted in
            withAnimation(.snappy) { isDropTargeted = targeted }
        }
    }

    private var stopsTitle: String {
        planner.stops.count == 1 ? "1 stop" : "\(planner.stops.count) stops"
    }

    /// "Within 3 min ▾": how far off the route (or from you) places may be.
    private var minutesMenu: some View {
        @Bindable var planner = planner
        return Menu {
            Picker("Show places within", selection: $planner.maxMinutes) {
                ForEach(TripPlanner.minuteChoices, id: \.self) { minutes in
                    Text("\(minutes) min").tag(minutes)
                }
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: planner.mode.symbol)
                Text("≤ \(planner.maxMinutes) min")
                Image(systemName: "chevron.down").font(.caption2)
            }
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color(.secondarySystemBackground), in: Capsule())
        }
        .accessibilityLabel("Show places within \(planner.maxMinutes) minutes")
    }

    private func summary(for category: PlaceCategory, count: Int) -> String {
        let name = category.title.lowercased()
        let spots = count == 1 ? "1 \(name) spot" : "\(count) \(name) spots"
        let travel = planner.mode == .bike ? "by bike" : "on foot"
        if planner.route == nil {
            return count == 0
                ? "No \(name) within \(planner.maxMinutes) min \(travel). Try a longer time."
                : "\(spots) within \(planner.maxMinutes) min \(travel), closest first."
        }
        return count == 0
            ? "No \(name) within \(planner.maxMinutes) min of the route. Try a longer time."
            : "\(spots) within \(planner.maxMinutes) min of the route, in the order you'll pass them."
    }

    private func toggleStop(_ id: String) {
        withAnimation(.snappy) {
            if planner.isStop(id) { planner.removeStop(placeID: id) } else { planner.addStop(placeID: id) }
        }
    }

    private func focus(on candidate: Candidate) {
        selection = candidate.id
        withAnimation {
            camera = .camera(MapCamera(centerCoordinate: candidate.place.location.coordinate, distance: 1500))
        }
    }
}

// MARK: - Category bar

struct CategoryBar: View {
    @Binding var selected: PlaceCategory?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(PlaceCategory.allCases) { category in
                    let isOn = selected == category
                    Button {
                        withAnimation(.snappy) { selected = isOn ? nil : category }
                    } label: {
                        Label(category.title, systemImage: category.symbol)
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .foregroundStyle(isOn ? Color.white : category.color)
                            .background(isOn ? category.color : Color(.systemBackground), in: Capsule())
                            .overlay(Capsule().stroke(category.color.opacity(0.4)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        .background(.regularMaterial)
    }
}

// MARK: - Candidate card

struct CandidateCard: View {
    let candidate: Candidate
    let isStop: Bool
    let isSelected: Bool
    let isSaved: Bool
    let onToggleStop: () -> Void
    let onToggleSaved: () -> Void

    private var place: Place { candidate.place }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                CategoryIcon(category: place.category)
                VStack(alignment: .leading, spacing: 1) {
                    Text(place.name)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if let rating = place.ratingText {
                        Text(rating).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                Button(action: onToggleSaved) {
                    Image(systemName: isSaved ? "heart.fill" : "heart")
                        .foregroundStyle(isSaved ? Color.pink : Color.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isSaved ? "Unsave" : "Save")
            }

            Text(place.why.isEmpty ? place.address : "Get \(place.why)")
                .font(.caption)
                .italic(!place.why.isEmpty)
                .lineLimit(2)
                .foregroundStyle(.secondary)

            Spacer(minLength: 0)

            HStack {
                OpenBadge(isOpen: candidate.openAtETA, time: candidate.eta)
                Text(candidate.isAlongRoute ? "\(candidate.minutes) min off route" : "\(candidate.minutes) min away")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(action: onToggleStop) {
                    Image(systemName: !candidate.isAlongRoute ? "arrow.triangle.turn.up.right.circle.fill"
                          : isStop ? "checkmark.circle.fill" : "plus.circle.fill")
                        .font(.title2)
                        .foregroundStyle(isStop ? Color.green : place.category.color)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(!candidate.isAlongRoute ? "Route here" : isStop ? "Remove stop" : "Add stop")
            }
        }
        .padding(12)
        .frame(width: 270, height: 140)
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(isSelected ? place.category.color : Color.clear, lineWidth: 2)
        )
        .shadow(color: .black.opacity(0.08), radius: 4, y: 2)
        .contentShape(RoundedRectangle(cornerRadius: 16))
    }
}

// MARK: - Destination search

/// Autocomplete for the destination, biased to New York.
final class DestinationSearch: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    @Published var query = "" {
        didSet {
            if query.isEmpty { results = [] } else { completer.queryFragment = query }
        }
    }
    @Published private(set) var results: [MKLocalSearchCompletion] = []
    private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
        completer.region = MKCoordinateRegion(center: LocationProvider.home.coordinate,
                                              latitudinalMeters: 40_000, longitudinalMeters: 40_000)
    }

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        results = completer.results
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        results = []
    }
}

struct DestinationSearchView: View {
    @StateObject private var search = DestinationSearch()
    @Environment(\.dismiss) private var dismiss
    let onPick: (MKLocalSearchCompletion) -> Void
    let onDemo: () -> Void

    var body: some View {
        NavigationStack {
            List {
                if search.query.isEmpty {
                    Section {
                        Button {
                            onDemo()
                            dismiss()
                        } label: {
                            Label("Demo route: Flatiron to the Battery", systemImage: "bicycle")
                        }
                    } footer: {
                        Text("Search for a place or address to plan a route from where you are now.")
                    }
                }
                ForEach(search.results, id: \.self) { item in
                    Button {
                        onPick(item)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).foregroundStyle(Color.primary)
                            if !item.subtitle.isEmpty {
                                Text(item.subtitle).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .searchable(text: $search.query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Search for a place or address")
            .navigationTitle("Where to?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

/// Plans a route from the live location (or the fallback start) to a searched destination.
enum LiveRouting {
    struct NoRoute: LocalizedError {
        var errorDescription: String? { "Apple Maps didn't return a route." }
    }

    enum Destination {
        /// A result from the "Where to?" search.
        case search(MKLocalSearchCompletion)
        /// A place from the database, e.g. tapped on a card while browsing around you.
        case place(Place)
    }

    static func route(from start: GeoPoint?, fallback: GeoPoint,
                      to target: Destination, mode: TravelMode) async throws -> Route {
        let destination: MKMapItem
        let fallbackName: String
        switch target {
        case .search(let completion):
            let found = try await MKLocalSearch(request: MKLocalSearch.Request(completion: completion)).start()
            guard let item = found.mapItems.first else { throw NoRoute() }
            destination = item
            fallbackName = completion.title
        case .place(let place):
            destination = MKMapItem(placemark: MKPlacemark(coordinate: place.location.coordinate))
            destination.name = place.name
            fallbackName = place.name
        }

        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: (start ?? fallback).coordinate))
        request.destination = destination
        // Cycling directions for bike trips (needs the iOS 26 SDK, i.e. Xcode 26). If Apple Maps has no
        // cycling route there, fall back to walking directions, which also follow paths and parks.
        var best: MKRoute?
        if mode == .bike {
            request.transportType = .cycling
            best = try? await MKDirections(request: request).calculate().routes.first
        }
        if best == nil {
            request.transportType = .walking
            best = try await MKDirections(request: request).calculate().routes.first
        }
        guard let best, best.polyline.pointCount >= 2 else { throw NoRoute() }

        let polyline = best.polyline
        var coordinates = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: polyline.pointCount)
        polyline.getCoordinates(&coordinates, range: NSRange(location: 0, length: polyline.pointCount))
        let name = destination.name ?? fallbackName
        return Route(name: "To \(name)",
                     points: coordinates.map { GeoPoint(lat: $0.latitude, lng: $0.longitude) })
    }
}
