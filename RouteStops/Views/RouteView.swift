import MapKit
import SwiftUI

/// Idea 1: pick a category, see good places along the route, drag one onto the trip to add it as a stop.
struct RouteView: View {
    @Environment(TripPlanner.self) private var planner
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
                    CategoryBar(selected: $planner.selectedCategory)
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    bottomPanel(candidates: candidates)
                }
                .overlay(alignment: .trailing) {
                    zoomButtons
                        .padding(.trailing, 10)
                }
                .navigationTitle(planner.route?.name ?? "Route")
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
                .sheet(isPresented: $showingItinerary) {
                    ItineraryView()
                        .presentationDetents([.medium, .large])
                }
        }
    }

    // MARK: Map

    private func map(candidates: [Candidate]) -> some View {
        let routeCoordinates = planner.route?.points.map(\.coordinate) ?? []
        let ends = routeEnds
        let pins = candidates.filter { !planner.isStop($0.id) }
        let stops = Array(planner.stops.enumerated())

        return Map(position: $camera, selection: $selection) {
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
            if let category = planner.selectedCategory {
                Text(summary(for: category, count: candidates.count))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
            }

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
                                    onToggleStop: { toggleStop(candidate.id) },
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

    private func summary(for category: PlaceCategory, count: Int) -> String {
        let radius = Int(planner.mode.maxDetour)
        switch count {
        case 0: return "No \(category.title.lowercased()) within \(radius) m of the route that meets the 4.5★ / 100-review bar."
        case 1: return "1 \(category.title.lowercased()) spot within \(radius) m, in the order you'll pass it."
        default: return "\(count) \(category.title.lowercased()) spots within \(radius) m, in the order you'll pass them."
        }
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
                Text("\(Int(candidate.offRoute)) m off")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(action: onToggleStop) {
                    Image(systemName: isStop ? "checkmark.circle.fill" : "plus.circle.fill")
                        .font(.title2)
                        .foregroundStyle(isStop ? Color.green : place.category.color)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isStop ? "Remove stop" : "Add stop")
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
