import MapKit
import SwiftUI
import UniformTypeIdentifiers

/// Idea 1, laid out like Apple Maps: a full-screen map, floating search and categories,
/// and a drawer of places you can drag between a peek, a card carousel and a full list.
struct RouteView: View {
    @Environment(TripPlanner.self) private var planner
    @EnvironmentObject private var location: LocationProvider
    @Namespace private var mapScope

    @State private var camera: MapCameraPosition = .automatic
    /// The region on screen: drives the zoom buttons and how pins are grouped.
    @State private var visibleRegion: MKCoordinateRegion?
    /// The place picked on the map or in the drawer. Map and cards follow it.
    @State private var selection: String?
    /// The card centered in the carousel.
    @State private var scrolledID: String?
    @State private var drawer: DrawerSize = .cards
    @State private var dragOffset: CGFloat = 0
    @State private var showingDestination = false
    @State private var showingItinerary = false
    @State private var isRouting = false
    @State private var isDropTargeted = false

    enum DrawerSize: CaseIterable {
        case peek, cards, list
    }

    /// Height of the floating search bar and category chips, so the map keeps its content below them.
    private let topChromeHeight: CGFloat = 116

    var body: some View {
        let candidates = planner.visibleCandidates
        let topIDs = PinLayout.topPicks(candidates.filter { !planner.isStop($0.id) }, saved: planner.savedPlaceIDs)

        GeometryReader { geo in
            let restingHeight = drawerHeight(drawer, total: geo.size.height)
            let liveHeight = min(max(restingHeight - dragOffset, 60), geo.size.height * 0.85)

            ZStack(alignment: .bottom) {
                map(candidates: candidates, topIDs: topIDs)
                    .safeAreaPadding(.top, geo.safeAreaInsets.top + topChromeHeight)
                    .safeAreaPadding(.bottom, geo.safeAreaInsets.bottom + restingHeight)
                    .ignoresSafeArea()

                drawerView(candidates: candidates, topIDs: topIDs, total: geo.size.height)
                    .frame(height: liveHeight, alignment: .top)
                    .frame(maxWidth: .infinity)
                    .background(.regularMaterial, in: UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22))
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22))
                    .shadow(color: .black.opacity(0.12), radius: 10, y: -2)
            }
            .overlay(alignment: .top) {
                topChrome
            }
            .overlay(alignment: .topTrailing) {
                mapButtons
                    .padding(.top, topChromeHeight + 8)
                    .padding(.trailing, 12)
            }
            .mapScope(mapScope)
        }
        .sheet(isPresented: $showingDestination) {
            DestinationSearchView(
                onPick: { completion in Task { await buildRoute(to: .search(completion)) } },
                onDemo: {
                    planner.loadDemoRoute()
                    resetSelection()
                    camera = .automatic
                },
                onImport: { url in
                    planner.importRoute(from: url)
                    resetSelection()
                    camera = .automatic
                }
            )
        }
        .sheet(isPresented: $showingItinerary) {
            ItineraryView()
                .presentationDetents([.medium, .large])
        }
        .onChange(of: location.current) { _, newValue in
            guard let newValue else { return }
            planner.origin = newValue
            planner.updateLivePosition(newValue)
        }
        .onChange(of: selection) { _, newValue in
            guard let newValue, let candidate = candidates.first(where: { $0.id == newValue }) else { return }
            if scrolledID != newValue { scrolledID = newValue }
            if drawer == .peek { withAnimation(.snappy) { drawer = .cards } }
            center(on: candidate.place.location)
        }
        .onChange(of: scrolledID) { _, newValue in
            if let newValue, newValue != selection { selection = newValue }
        }
        .onChange(of: planner.selectedCategory) { _, _ in resetSelection() }
        .onAppear { location.startFollowing() }
    }

    // MARK: Top chrome

    private var topChrome: some View {
        @Bindable var planner = planner
        return VStack(alignment: .leading, spacing: 8) {
            searchBar
            CategoryBar(selected: $planner.selectedCategory)
            if let status = locationStatus {
                Label(status, systemImage: "location.slash")
                    .font(.caption)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.horizontal)
            }
        }
        .padding(.top, 4)
    }

    /// One bar: where you're going (tap to search), clear, and bike/walk.
    private var searchBar: some View {
        HStack(spacing: 0) {
            Button {
                showingDestination = true
            } label: {
                HStack(spacing: 10) {
                    if isRouting {
                        ProgressView()
                    } else {
                        Image(systemName: planner.isLive ? "location.fill" : "magnifyingglass")
                            .foregroundStyle(planner.isLive ? Color.accentColor : Color.secondary)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(planner.route?.name ?? "Where to?")
                            .font(.body.weight(planner.route == nil ? .regular : .semibold))
                            .foregroundStyle(planner.route == nil ? Color.secondary : Color.primary)
                            .lineLimit(1)
                        if let finish = planner.finishTime {
                            Text("Arrive around \(finish.shortTime)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 14)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isRouting)

            if planner.route != nil {
                Button {
                    withAnimation { planner.clearRoute() }
                    resetSelection()
                    camera = .automatic
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear route, show places around you")
            }

            Divider().frame(height: 26)

            Button {
                withAnimation(.snappy) { planner.mode = planner.mode == .bike ? .walk : .bike }
            } label: {
                Image(systemName: planner.mode.symbol)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 48, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(planner.mode == .bike ? "By bike. Switch to walking" : "On foot. Switch to biking")
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .shadow(color: .black.opacity(0.1), radius: 6, y: 2)
        .padding(.horizontal)
    }

    private var locationStatus: String? {
        if location.isDenied {
            return "Location is off for Route Stops. Turn it on in Settings."
        }
        guard location.current == nil else { return nil }
        #if targetEnvironment(simulator)
        return "No location yet. Simulator: Features > Location > Custom Location."
        #else
        return "Finding your location…"
        #endif
    }

    // MARK: Map

    private func map(candidates: [Candidate], topIDs: Set<String>) -> some View {
        let routeCoordinates = planner.route?.points.map(\.coordinate) ?? []
        let ends = routeEnds
        let onMap = candidates.filter { !planner.isStop($0.id) }
        let keep: Set<String> = selection.map { [$0] } ?? []
        let cell = visibleRegion.map { ($0.span.latitudeDelta / 10, $0.span.longitudeDelta / 7) } ?? (0, 0)
        let layout = PinLayout.layout(onMap, topIDs: topIDs, keep: keep, cellLat: cell.0, cellLng: cell.1)
        let stops = Array(planner.stops.enumerated())
        let reach = planner.route == nil ? [ReachCircle(center: planner.origin, radius: planner.reachRadius)] : []

        return Map(position: $camera, selection: $selection, scope: mapScope) {
            // How far you can get in the chosen minutes, when there's no route.
            ForEach(reach) { circle in
                MapCircle(center: circle.center.coordinate, radius: circle.radius)
                    .foregroundStyle(Color.accentColor.opacity(0.07))
                    .stroke(Color.accentColor.opacity(0.35), lineWidth: 1)
            }

            MapPolyline(coordinates: routeCoordinates)
                .stroke(Color.accentColor.opacity(0.85),
                        style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))

            ForEach(ends) { end in
                Marker(end.title, systemImage: end.symbol, coordinate: end.point.coordinate)
                    .tint(end.color)
            }

            // Top picks and the selected place: full pins.
            ForEach(layout.pins) { candidate in
                Marker(candidate.place.name, systemImage: candidate.place.category.symbol,
                       coordinate: candidate.place.location.coordinate)
                    .tint(candidate.openAtETA == false ? Color.gray : candidate.place.category.color)
                    .tag(candidate.id)
            }

            // Everything else: small dots...
            ForEach(layout.dots) { candidate in
                Annotation(candidate.place.name, coordinate: candidate.place.location.coordinate, anchor: .center) {
                    Button {
                        selection = candidate.id
                    } label: {
                        Circle()
                            .fill(candidate.openAtETA == false ? Color.gray : candidate.place.category.color)
                            .frame(width: 12, height: 12)
                            .overlay(Circle().stroke(.white, lineWidth: 2))
                            .shadow(color: .black.opacity(0.25), radius: 1.5)
                            .padding(8)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
                .annotationTitles(.hidden)
            }

            // ...grouped into numbered bubbles where they'd overlap. Tap to zoom in and split them.
            ForEach(layout.clusters) { cluster in
                Annotation("\(cluster.count) places", coordinate: cluster.center.coordinate, anchor: .center) {
                    Button {
                        zoom(to: cluster)
                    } label: {
                        Text("\(cluster.count)")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color.accentColor)
                            .frame(minWidth: 30, minHeight: 30)
                            .padding(.horizontal, 2)
                            .background(.regularMaterial, in: Capsule())
                            .overlay(Capsule().stroke(Color.accentColor.opacity(0.6), lineWidth: 1.5))
                            .shadow(color: .black.opacity(0.15), radius: 2)
                    }
                    .buttonStyle(.plain)
                }
                .annotationTitles(.hidden)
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
        .onMapCameraChange(frequency: .onEnd) { context in
            visibleRegion = context.region
        }
    }

    private var mapButtons: some View {
        VStack(spacing: 10) {
            MapUserLocationButton(scope: mapScope)
                .buttonBorderShape(.roundedRectangle(radius: 10))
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
            .foregroundStyle(Color.accentColor)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
            MapCompass(scope: mapScope)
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
        return [RouteEnd(id: "start", title: planner.isLive ? "You" : "Start", symbol: "circle.fill",
                         color: .accentColor, point: start),
                RouteEnd(id: "finish", title: route.name.replacingOccurrences(of: "To ", with: ""),
                         symbol: "flag.checkered", color: .gray, point: end)]
    }

    // MARK: Camera

    /// Centers on a place, zooming in only if the map is showing a wide area.
    private func center(on point: GeoPoint) {
        let current = visibleRegion?.span ?? MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)
        let span = current.latitudeDelta < 0.04 ? current : MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015)
        withAnimation(.easeInOut(duration: 0.35)) {
            camera = .region(MKCoordinateRegion(center: point.coordinate, span: span))
        }
    }

    private func zoom(to cluster: PinCluster) {
        let span = MKCoordinateSpan(latitudeDelta: max((cluster.maxLat - cluster.minLat) * 1.8, 0.003),
                                    longitudeDelta: max((cluster.maxLng - cluster.minLng) * 1.8, 0.003))
        withAnimation(.easeInOut(duration: 0.35)) {
            camera = .region(MKCoordinateRegion(center: cluster.center.coordinate, span: span))
        }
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

    private func resetSelection() {
        selection = nil
        scrolledID = nil
    }

    // MARK: Drawer

    private func drawerHeight(_ size: DrawerSize, total: CGFloat) -> CGFloat {
        let base: CGFloat = planner.route == nil ? 78 : 146
        switch size {
        case .peek: return base
        case .cards: return base + 196
        case .list: return max(base + 296, total * 0.72)
        }
    }

    private func drawerView(candidates: [Candidate], topIDs: Set<String>, total: CGFloat) -> some View {
        VStack(spacing: 10) {
            // Grab area: drag between sizes, or tap to cycle.
            VStack(spacing: 8) {
                Capsule()
                    .fill(Color.secondary.opacity(0.5))
                    .frame(width: 38, height: 5)
                    .padding(.top, 7)
                drawerHeader(count: candidates.count)
            }
            .contentShape(Rectangle())
            .onTapGesture { cycleDrawer() }
            .gesture(drawerDrag(total: total))

            if planner.route != nil {
                tripBar
            }

            switch drawer {
            case .peek:
                EmptyView()
            case .cards:
                carousel(candidates: candidates, topIDs: topIDs)
            case .list:
                list(candidates: candidates, topIDs: topIDs)
            }
        }
    }

    private func drawerDrag(total: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in dragOffset = value.translation.height }
            .onEnded { value in
                let target = drawerHeight(drawer, total: total) - value.predictedEndTranslation.height
                let nearest = DrawerSize.allCases.min {
                    abs(drawerHeight($0, total: total) - target) < abs(drawerHeight($1, total: total) - target)
                } ?? drawer
                withAnimation(.snappy) {
                    drawer = nearest
                    dragOffset = 0
                }
            }
    }

    private func cycleDrawer() {
        withAnimation(.snappy) {
            switch drawer {
            case .peek: drawer = .cards
            case .cards: drawer = .list
            case .list: drawer = .peek
            }
        }
    }

    private func drawerHeader(count: Int) -> some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(headerTitle(count: count))
                    .font(.headline)
                Text(headerSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            minutesMenu
        }
        .padding(.horizontal)
    }

    private func headerTitle(count: Int) -> String {
        guard let category = planner.selectedCategory else { return "Pick a category" }
        let name = category.title.lowercased()
        switch count {
        case 0: return "No \(name) spots"
        case 1: return "1 \(name) spot"
        default: return "\(count) \(name) spots"
        }
    }

    private var headerSubtitle: String {
        let travel = planner.mode == .bike ? "by bike" : "on foot"
        if planner.route == nil {
            return "Within \(planner.maxMinutes) min of you \(travel), closest first"
        }
        return "Within \(planner.maxMinutes) min of the route, in the order you'll pass them"
    }

    /// "≤ 3 min ▾": how far off the route (or from you) places may be.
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
                Text("≤ \(planner.maxMinutes) min")
                Image(systemName: "chevron.down").font(.caption2)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.accentColor.opacity(0.12), in: Capsule())
        }
        .accessibilityLabel("Show places within \(planner.maxMinutes) minutes")
    }

    private func carousel(candidates: [Candidate], topIDs: Set<String>) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 10) {
                ForEach(candidates) { candidate in
                    card(for: candidate, isTopPick: topIDs.contains(candidate.id))
                        .containerRelativeFrame(.horizontal) { width, _ in width - 48 }
                }
            }
            .scrollTargetLayout()
        }
        .contentMargins(.horizontal, 16, for: .scrollContent)
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $scrolledID, anchor: .center)
        .frame(height: 176)
    }

    private func card(for candidate: Candidate, isTopPick: Bool) -> some View {
        CandidateCard(
            candidate: candidate,
            isTopPick: isTopPick,
            isStop: planner.isStop(candidate.id),
            isSelected: selection == candidate.id,
            isSaved: planner.savedPlaceIDs.contains(candidate.id),
            onPrimary: { primaryAction(for: candidate) },
            onToggleSaved: { planner.toggleSaved(candidate.id) }
        )
        .onTapGesture { selection = candidate.id }
        .draggable(candidate.id) {
            Label(candidate.place.name, systemImage: candidate.place.category.symbol)
                .padding(8)
                .background(.thickMaterial, in: Capsule())
        }
    }

    private func list(candidates: [Candidate], topIDs: Set<String>) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(candidates) { candidate in
                    PlaceRow(candidate: candidate,
                             isTopPick: topIDs.contains(candidate.id),
                             isStop: planner.isStop(candidate.id),
                             onPrimary: { primaryAction(for: candidate) })
                        .contentShape(Rectangle())
                        .onTapGesture {
                            withAnimation(.snappy) { drawer = .cards }
                            selection = candidate.id
                        }
                    Divider().padding(.leading, 60)
                }
            }
        }
    }

    /// With a route: add or remove the stop. Around you: plan a route to the place.
    private func primaryAction(for candidate: Candidate) {
        if candidate.isAlongRoute {
            withAnimation(.snappy) {
                if planner.isStop(candidate.id) {
                    planner.removeStop(placeID: candidate.id)
                } else {
                    planner.addStop(placeID: candidate.id)
                }
            }
        } else {
            Task { await buildRoute(to: .place(candidate.place)) }
        }
    }

    /// "2 stops · arrive 10:45". Tap for the trip; drop a card here to add it.
    private var tripBar: some View {
        Button {
            showingItinerary = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: isDropTargeted ? "plus.circle.fill" : "list.number")
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 1) {
                    Text(tripTitle)
                        .font(.subheadline.weight(.semibold))
                    Text(planner.stops.isEmpty ? "Tap Add stop on a place, or drag it here"
                         : (planner.isLive ? "Leaving now" : "Leave \(planner.startTime.shortTime)"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: -6) {
                    ForEach(Array(planner.stops.prefix(4).enumerated()), id: \.element.id) { index, stop in
                        StopBadge(number: index + 1, category: stop.place.category)
                    }
                }
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(10)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(isDropTargeted ? Color.accentColor.opacity(0.15) : Color(.secondarySystemBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(isDropTargeted ? Color.accentColor : .clear, style: StrokeStyle(lineWidth: 2, dash: [6]))
            )
        }
        .buttonStyle(.plain)
        .padding(.horizontal)
        .dropDestination(for: String.self) { ids, _ in
            var added = false
            for id in ids where planner.addStop(placeID: id) { added = true }
            return added
        } isTargeted: { targeted in
            withAnimation(.snappy) { isDropTargeted = targeted }
        }
    }

    private var tripTitle: String {
        let stops: String
        switch planner.stops.count {
        case 0: stops = "No stops yet"
        case 1: stops = "1 stop"
        default: stops = "\(planner.stops.count) stops"
        }
        guard let finish = planner.finishTime else { return stops }
        return "\(stops) · arrive \(finish.shortTime)"
    }

    // MARK: Routing

    @MainActor
    private func buildRoute(to destination: LiveRouting.Destination) async {
        isRouting = true
        defer { isRouting = false }
        location.startFollowing()
        do {
            let route = try await LiveRouting.route(from: location.current, fallback: LocationProvider.home,
                                                    to: destination, mode: planner.mode)
            planner.setLiveRoute(route)
            resetSelection()
            camera = .automatic
        } catch {
            planner.loadError = "Couldn't find a route there. \(error.localizedDescription)"
        }
    }
}

// MARK: - Category chips

/// Neutral chips with the category color on the icon; the selected one takes the accent color.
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
                        HStack(spacing: 5) {
                            Image(systemName: category.symbol)
                                .foregroundStyle(isOn ? Color.white : category.color)
                            Text(category.title)
                                .foregroundStyle(isOn ? Color.white : Color.primary)
                        }
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background {
                            if isOn {
                                Capsule().fill(Color.accentColor)
                            } else {
                                Capsule().fill(.regularMaterial)
                            }
                        }
                        .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 2)
        }
    }
}

// MARK: - Card and row

/// Text helpers shared by the card and the list row.
private extension Candidate {
    /// Lead with the reason to go; without one, say where it is.
    var headline: String {
        if !place.why.isEmpty { return "Get \(place.why)" }
        return place.neighborhood ?? place.address
    }

    var distanceText: String {
        isAlongRoute ? "\(minutes) min off route" : "\(minutes) min away"
    }

    var meta: String {
        [distanceText, place.ratingText, place.why.isEmpty ? nil : place.neighborhood]
            .compactMap { $0 }
            .joined(separator: " · ")
    }
}

struct CandidateCard: View {
    let candidate: Candidate
    let isTopPick: Bool
    let isStop: Bool
    let isSelected: Bool
    let isSaved: Bool
    let onPrimary: () -> Void
    let onToggleSaved: () -> Void

    private var place: Place { candidate.place }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                CategoryIcon(category: place.category, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(place.name)
                        .font(.headline)
                        .lineLimit(1)
                    if isTopPick {
                        Text("Top pick")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Color.accentColor)
                    }
                }
                Spacer(minLength: 0)
                Button(action: onToggleSaved) {
                    Image(systemName: isSaved ? "heart.fill" : "heart")
                        .foregroundStyle(isSaved ? Color.pink : Color.secondary)
                        .padding(6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isSaved ? "Unsave" : "Save")
            }

            Text(candidate.headline)
                .font(.subheadline)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            Text(candidate.meta)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer(minLength: 0)

            HStack {
                OpenBadge(isOpen: candidate.openAtETA, time: candidate.eta)
                Spacer()
                PrimaryButton(candidate: candidate, isStop: isStop, action: onPrimary)
            }
        }
        .padding(12)
        .frame(height: 168)
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 2)
        )
        .shadow(color: .black.opacity(0.06), radius: 4, y: 2)
        .contentShape(RoundedRectangle(cornerRadius: 16))
    }
}

/// "Add stop" / "Added" along a route, or "Go" when browsing around you.
private struct PrimaryButton: View {
    let candidate: Candidate
    let isStop: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if !candidate.isAlongRoute {
                Label("Go", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
            } else if isStop {
                Label("Added", systemImage: "checkmark")
            } else {
                Label("Add stop", systemImage: "plus")
            }
        }
        .font(.subheadline.weight(.semibold))
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .controlSize(.small)
        .tint(isStop ? Color.green : Color.accentColor)
        .accessibilityLabel(!candidate.isAlongRoute ? "Plan a route here" : isStop ? "Remove stop" : "Add stop")
    }
}

/// Compact row for the full list.
struct PlaceRow: View {
    let candidate: Candidate
    let isTopPick: Bool
    let isStop: Bool
    let onPrimary: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            CategoryIcon(category: candidate.place.category, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(candidate.place.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    if isTopPick {
                        Image(systemName: "star.fill")
                            .font(.caption2)
                            .foregroundStyle(Color.accentColor)
                            .accessibilityLabel("Top pick")
                    }
                }
                Text(candidate.headline)
                    .font(.caption)
                    .lineLimit(1)
                Text(candidate.meta)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            PrimaryButton(candidate: candidate, isStop: isStop, action: onPrimary)
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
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
    @State private var showingImporter = false
    let onPick: (MKLocalSearchCompletion) -> Void
    let onDemo: () -> Void
    let onImport: (URL) -> Void

    var body: some View {
        NavigationStack {
            List {
                if search.query.isEmpty {
                    Section {
                        Button {
                            showingImporter = true
                        } label: {
                            Label("Import a GPX route (Strava, AllTrails)", systemImage: "square.and.arrow.down")
                        }
                        Button {
                            onDemo()
                            dismiss()
                        } label: {
                            Label("Demo route: Flatiron to the Battery", systemImage: "bicycle")
                        }
                    } footer: {
                        Text("Or search for a place or address to plan a route from where you are now.")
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
            .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.gpxRoute, .xml]) { result in
                if case .success(let url) = result {
                    onImport(url)
                    dismiss()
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
