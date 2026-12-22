import MapKit
import SwiftUI
import UniformTypeIdentifiers

/// The "Fan into ride" design: one screen that changes, never a pushed page.
///
/// 1. Fan: opens by itself. Six category buttons on an arc around your thumb, with counts.
/// 2. Plan: the buttons fly to a row at the top, a sheet slides up with the best three places
///    near a point in time (route) or within a few minutes (no route), and a slider to move that point.
/// 3. Ride: after Go, the map turns dark, the sheet turns ink and counts down to the next stop.
struct RouteView: View {
    @Environment(TripPlanner.self) private var planner
    @EnvironmentObject private var location: LocationProvider
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var chipSpace

    enum Screen { case fan, plan, ride }

    @State private var screen: Screen = .fan
    @State private var bloomed = false
    @State private var camera: MapCameraPosition = .automatic
    @State private var visibleRegion: MKCoordinateRegion?
    @State private var selection: String?
    /// Metres along the route the planning slider points at.
    @State private var scrubAlong: Double = 0
    @State private var showingDestination = false
    @State private var showingAll = false
    @State private var showingItinerary = false
    @State private var isRouting = false
    /// Where the fan's close button goes back to, when it was opened with "+".
    @State private var fanReturn: Screen?

    private var motion: Animation? {
        reduceMotion ? nil : .spring(response: 0.55, dampingFraction: 0.82)
    }

    var body: some View {
        ZStack {
            map
                .safeAreaPadding(.top, screen == .plan ? 150 : 70)
                .safeAreaPadding(.bottom, screen == .fan ? 0 : (screen == .plan ? 360 : 330))
                .ignoresSafeArea()

            switch screen {
            case .fan:
                fan
                    .transition(.opacity)
            case .plan:
                planChrome
                    .transition(.opacity)
            case .ride:
                rideChrome
                    .transition(.opacity)
            }
        }
        .sheet(isPresented: $showingDestination) {
            DestinationSearchView(
                onPick: { completion in Task { await buildRoute(to: .search(completion)) } },
                onDemo: {
                    planner.loadDemoRoute()
                    afterNewRoute()
                },
                onImport: { url in
                    planner.importRoute(from: url)
                    afterNewRoute()
                }
            )
        }
        .sheet(isPresented: $showingAll) {
            allPlacesSheet
                .presentationDetents([.medium, .large])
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
        .onChange(of: rideFrameKey) { _, _ in frameRide() }
        // Demo playback for routes that aren't live: about 5 to 15 seconds a leg.
        .task(id: isSimulating) {
            guard isSimulating else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                planner.simulateRide(seconds: 0.1)
            }
        }
        .onAppear { location.startFollowing() }
    }

    private var isSimulating: Bool {
        screen == .ride && planner.isRiding && !planner.isLive && planner.ridePhase == .riding
    }

    private func go(to newScreen: Screen) {
        withAnimation(motion) { screen = newScreen }
    }

    // MARK: - Map

    private var map: some View {
        let route = planner.route
        let riding = screen == .ride
        let candidates = screen == .plan ? planner.visibleCandidates : []
        let options = screen == .plan ? self.options(from: candidates) : []
        let letters = Dictionary(uniqueKeysWithValues: options.enumerated().map { ($0.element.id, Self.letter($0.offset)) })
        let others = candidates.filter { letters[$0.id] == nil && !planner.isStop($0.id) }
        let target = planner.rideTarget
        let rideLegs = riding ? legs(route: route, target: target) : nil
        let stops = Array(planner.stops.enumerated())
        let reach = (route == nil && screen != .ride) ? [Reach(center: planner.origin, radius: planner.reachRadius)] : []
        let scrubPoint = (screen == .plan ? route?.point(at: scrubAlong) : nil).map { [$0] } ?? []
        let rider = riding ? route.map { [$0.point(at: planner.progressAlong)] } ?? [] : []

        return Map(position: $camera, selection: $selection) {
            ForEach(reach) { circle in
                MapCircle(center: circle.center.coordinate, radius: circle.radius)
                    .foregroundStyle(Palette.green.opacity(0.08))
                    .stroke(Palette.green.opacity(0.4), lineWidth: 1)
            }

            if let rideLegs {
                MapPolyline(coordinates: rideLegs.rest.map(\.coordinate))
                    .stroke(Palette.green, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                MapPolyline(coordinates: rideLegs.done.map(\.coordinate))
                    .stroke(Palette.ridden, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                MapPolyline(coordinates: rideLegs.current.map(\.coordinate))
                    .stroke(Palette.yellow, style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))
            } else {
                MapPolyline(coordinates: route?.points.map(\.coordinate) ?? [])
                    .stroke(Palette.green, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
            }

            // Everything else in the category: small dots.
            ForEach(others) { candidate in
                Annotation(candidate.place.name, coordinate: candidate.place.location.coordinate, anchor: .center) {
                    Button {
                        selection = candidate.id
                    } label: {
                        Circle()
                            .fill(candidate.openAtETA == false ? Color.gray : candidate.place.category.color)
                            .frame(width: 11, height: 11)
                            .overlay(Circle().stroke(.white, lineWidth: 2))
                            .padding(8)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
                .annotationTitles(.hidden)
            }

            // The three options, lettered like the list.
            ForEach(options) { candidate in
                Marker(candidate.place.name, monogram: Text(letters[candidate.id] ?? ""),
                       coordinate: candidate.place.location.coordinate)
                    .tint(candidate.place.category.color)
                    .tag(candidate.id)
            }

            ForEach(stops, id: \.element.id) { index, stop in
                Annotation(stop.place.name, coordinate: stop.place.location.coordinate) {
                    RideStopPin(number: index + 1, category: stop.place.category,
                                isVisited: planner.visitedStopIDs.contains(stop.id),
                                isNext: riding && target?.stop?.id == stop.id)
                }
                .annotationTitles(riding ? .hidden : .automatic)
            }

            // Where the slider points (planning) or where you are (riding a demo route).
            ForEach(scrubPoint, id: \.self) { point in
                Annotation("", coordinate: point.coordinate, anchor: .center) {
                    RiderDot(size: 18)
                }
            }
            ForEach(rider, id: \.self) { point in
                Annotation("", coordinate: point.coordinate, anchor: .center) {
                    RiderDot(size: 22)
                }
            }

            if let route, let end = route.end, riding || screen == .fan {
                Marker(target?.isFinish == true || !riding ? "Finish" : "",
                       systemImage: "flag.checkered", coordinate: end.coordinate)
                    .tint(Palette.green)
            }

            UserAnnotation()
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .environment(\.colorScheme, riding ? .dark : .light)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.7), value: riding)
        .onMapCameraChange(frequency: .onEnd) { context in
            visibleRegion = context.region
        }
        .onChange(of: selection) { _, newValue in
            guard let newValue, let place = planner.places.first(where: { $0.id == newValue }) else { return }
            center(on: place.location)
        }
    }

    private struct Reach: Identifiable {
        let center: GeoPoint
        let radius: Double
        var id: String { "reach" }
    }

    private struct Legs {
        let done: [GeoPoint]
        let current: [GeoPoint]
        let rest: [GeoPoint]
    }

    /// Ridden part, the leg to the next stop, and the rest of the route.
    private func legs(route: Route?, target: TripPlanner.RideTarget?) -> Legs? {
        guard let route else { return nil }
        let here = planner.progressAlong
        let next = max(here, target?.along ?? route.length)
        var current = route.points(from: here, to: next)
        if let stop = target?.stop { current.append(stop.place.location) }
        return Legs(done: route.points(from: 0, to: here),
                    current: current,
                    rest: route.points(from: next, to: route.length))
    }

    private func center(on point: GeoPoint) {
        let current = visibleRegion?.span ?? MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)
        let span = current.latitudeDelta < 0.04 ? current : MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015)
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.5)) {
            camera = .region(MKCoordinateRegion(center: point.coordinate, span: span))
        }
    }

    private func frame(_ points: [GeoPoint]) {
        guard let first = points.first else { return }
        var minLat = first.lat, maxLat = first.lat, minLng = first.lng, maxLng = first.lng
        for p in points {
            minLat = min(minLat, p.lat); maxLat = max(maxLat, p.lat)
            minLng = min(minLng, p.lng); maxLng = max(maxLng, p.lng)
        }
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLng + maxLng) / 2),
            span: MKCoordinateSpan(latitudeDelta: max((maxLat - minLat) * 1.6, 0.006),
                                   longitudeDelta: max((maxLng - minLng) * 1.6, 0.006)))
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.9)) {
            camera = .region(region)
        }
    }

    /// Changes when the ride moves to a new leg or phase, so the camera reframes then and not every tick.
    private var rideFrameKey: String {
        guard screen == .ride else { return "plan" }
        return "\(planner.ridePhase)-\(planner.rideTarget?.stop?.id ?? "finish")"
    }

    /// Frame the leg while riding, the stop when there, the whole route at the end.
    private func frameRide() {
        guard screen == .ride, let route = planner.route else { return }
        switch planner.ridePhase {
        case .finished:
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.9)) { camera = .automatic }
        case .atStop:
            if let stop = planner.rideTarget?.stop { frame([stop.place.location, route.point(at: stop.along)]) }
        case .riding:
            var points = [route.point(at: planner.progressAlong)]
            if let target = planner.rideTarget {
                points.append(route.point(at: target.along))
                if let stop = target.stop { points.append(stop.place.location) }
            }
            frame(points)
        }
    }

    // MARK: - Fan

    private var fan: some View {
        GeometryReader { geo in
            let scale = min(1, geo.size.width / 390)
            let anchor = CGPoint(x: geo.size.width - 64 * scale, y: geo.size.height - 76 * scale)
            ZStack(alignment: .topLeading) {
                Palette.ink.opacity(0.8)
                    .ignoresSafeArea()

                VStack(alignment: .leading, spacing: 10) {
                    Text("What do you need?")
                        .font(.system(size: 40, weight: .black))
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(fanSubtitle)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Palette.onInk)
                    HStack(spacing: 8) {
                        if !planner.isRiding {
                            whereToPill(onInk: true)
                        }
                        modeToggle
                        Spacer(minLength: 0)
                        if let back = fanReturn {
                            Button {
                                closeFan(to: back)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 17, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 44, height: 44)
                                    .background(Circle().fill(Palette.darkButton))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(back == .ride ? "Back to ride" : "Back to stops")
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 24)

                ForEach(Array(Self.fanOrder.enumerated()), id: \.element) { index, category in
                    let center = petalCenter(index, anchor: anchor, scale: scale)
                    petal(category)
                        .scaleEffect(bloomed ? 1 : 0.15)
                        .opacity(bloomed ? 1 : 0)
                        .position(bloomed ? center : anchor)
                        .animation(reduceMotion ? nil : .spring(response: 0.55, dampingFraction: 0.7)
                            .delay(0.25 + Double(Self.fanOrder.count - 1 - index) * 0.06), value: bloomed)
                }

                Button {
                    planner.selectedCategory = nil
                    openPlan()
                } label: {
                    VStack(spacing: 0) {
                        Image(systemName: "square.grid.2x2.fill").font(.system(size: 20, weight: .bold))
                        Text("All").font(.system(size: 17, weight: .heavy))
                    }
                    .foregroundStyle(Palette.ink)
                    .frame(width: 88, height: 88)
                    .background(Palette.yellow, in: Circle())
                    .shadow(color: .black.opacity(0.3), radius: 8, y: 3)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Show every kind of stop")
                .position(anchor)
            }
        }
        .onAppear {
            guard !bloomed else { return }
            DispatchQueue.main.async { bloomed = true }
        }
    }

    /// Arc order from straight up to the left, as in the design.
    private static let fanOrder: [PlaceCategory] = [.viewpoint, .sights, .dessert, .food, .coffee, .bathroom]

    private func petalCenter(_ index: Int, anchor: CGPoint, scale: CGFloat) -> CGPoint {
        let degrees = 91 + Double(index) * (178 - 91) / Double(Self.fanOrder.count - 1)
        let radians = degrees * .pi / 180
        let radius = 275 * scale
        return CGPoint(x: anchor.x + radius * CGFloat(cos(radians)), y: anchor.y - radius * CGFloat(sin(radians)))
    }

    private func petal(_ category: PlaceCategory) -> some View {
        let count = planner.candidates(for: category).count
        let empty = count == 0
        return Button {
            planner.selectedCategory = category
            openPlan()
        } label: {
            VStack(spacing: 1) {
                Image(systemName: category.symbol).font(.system(size: 20, weight: .semibold))
                Text(category.shortTitle).font(.system(size: 13, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.7)
                Text(count == 1 ? "1 stop" : "\(count) stops").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(empty ? Color.gray : Palette.muted)
            }
            .foregroundStyle(empty ? Color.gray : category.color)
            .frame(width: 80, height: 80)
            .background(Circle().fill(.white))
            .matchedGeometryEffect(id: category, in: chipSpace)
            .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(category.title), \(count) stops")
    }

    private var fanSubtitle: String {
        let travel = planner.mode == .bike ? "by bike" : "on foot"
        if planner.isRiding { return "Still ahead on your ride" }
        if let route = planner.route { return "Good stops on your ride \(route.name.lowercased().hasPrefix("to ") ? route.name.lowercased() : "· " + route.name)" }
        return "Good places within \(planner.maxMinutes) min \(travel)"
    }

    private func openFan(from screen: Screen) {
        fanReturn = screen
        bloomed = true
        go(to: .fan)
    }

    private func closeFan(to back: Screen) {
        fanReturn = nil
        if back == .ride { planner.resumeRide() }
        go(to: back)
    }

    private func openPlan() {
        fanReturn = nil
        selection = nil
        if let route = planner.route {
            scrubAlong = min(max(scrubAlong, planner.progressAlong), route.length)
        }
        withAnimation(motion) { screen = .plan }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.6)) { camera = .automatic }
    }

    // MARK: - Plan

    private var planChrome: some View {
        let candidates = planner.visibleCandidates
        let options = options(from: candidates)
        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                if !planner.isRiding {
                    whereToPill(onInk: false)
                }
                Spacer(minLength: 0)
                modeToggle
            }
            .padding(.horizontal, 12)
            chipRow
            Spacer(minLength: 0)
            planSheet(candidates: candidates, options: options)
                .overlay(alignment: .topTrailing) {
                    Button {
                        openFan(from: .plan)
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 52, height: 52)
                            .background(Palette.green, in: Circle())
                            .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Pick another kind of stop")
                    .offset(x: -14, y: -62)
                }
        }
        .padding(.top, 4)
    }

    private var chipRow: some View {
        HStack(spacing: 6) {
            ForEach(PlaceCategory.allCases) { category in
                let on = planner.selectedCategory == category
                Button {
                    withAnimation(motion) { planner.selectedCategory = on ? nil : category }
                    selection = nil
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: category.symbol).font(.system(size: 18, weight: .semibold))
                        Text(category.shortTitle).font(.system(size: 11, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .foregroundStyle(on ? Color.white : category.color)
                    .frame(maxWidth: .infinity)
                    .frame(height: 60)
                    .background(RoundedRectangle(cornerRadius: 20).fill(on ? category.color : Color.white))
                    .matchedGeometryEffect(id: category, in: chipSpace)
                    .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.horizontal, 12)
    }

    /// Both choices always visible; the one you're using is filled green.
    private var modeToggle: some View {
        ModeSwitch(mode: planner.mode, motion: motion) { planner.mode = $0 }
    }

    private func whereToPill(onInk: Bool) -> some View {
        HStack(spacing: 0) {
            Button {
                showingDestination = true
            } label: {
                HStack(spacing: 8) {
                    if isRouting {
                        ProgressView()
                    } else {
                        Image(systemName: planner.isLive ? "location.fill" : "magnifyingglass")
                    }
                    Text(planner.route?.name ?? "Where to?")
                        .lineLimit(1)
                }
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(onInk ? Color.white : Palette.ink)
                .padding(.leading, 14)
                .padding(.trailing, planner.route == nil ? 14 : 4)
                .frame(height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isRouting)
            if planner.route != nil {
                Button {
                    withAnimation(motion) { planner.clearRoute() }
                    selection = nil
                    camera = .automatic
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(onInk ? Palette.onInk : Palette.muted)
                        .frame(width: 36, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear route, show places around you")
            }
        }
        .background(Capsule().fill(onInk ? Palette.darkButton : Color.white))
        .shadow(color: .black.opacity(onInk ? 0 : 0.12), radius: 4, y: 1)
    }

    private static func letter(_ index: Int) -> String {
        String(UnicodeScalar(UInt8(65 + min(index, 25))))
    }

    /// With a route: the three places nearest the slider's point, in riding order.
    /// Without one: the three best within the chosen minutes.
    private func options(from candidates: [Candidate]) -> [Candidate] {
        if planner.route != nil {
            return Array(candidates.sorted { abs($0.along - scrubAlong) < abs($1.along - scrubAlong) }.prefix(3))
                .sorted { $0.along < $1.along }
        }
        return Array(PinLayout.ranked(candidates, saved: planner.savedPlaceIDs).prefix(3))
    }

    private func minutesAdded(_ candidate: Candidate) -> Int {
        let detour = 2 * candidate.offRoute / planner.mode.speed
        return Int(((candidate.place.category.typicalDwell + detour) / 60).rounded())
    }

    private func planSheet(candidates: [Candidate], options: [Candidate]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            // Large time (route) or reach (no route), with "See all".
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(sheetBigText)
                        .font(.system(size: 34, weight: .black))
                        .foregroundStyle(Palette.ink)
                        .contentTransition(.numericText())
                    Text(sheetSubtitle)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Palette.muted)
                }
                Spacer()
                if candidates.count > options.count {
                    Button("See all \(candidates.count)") { showingAll = true }
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Palette.green)
                }
            }

            MinutesChips(minutes: planner.maxMinutes,
                         label: planner.route == nil ? "Up to" : "Off route",
                         motion: motion) { minutes in
                planner.maxMinutes = minutes
                selection = nil
            }

            if options.isEmpty {
                Text(planner.isRiding ? "None left on this ride." : "Nothing here yet. Try another kind of stop, or a longer time.")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            }
            ForEach(Array(options.enumerated()), id: \.element.id) { index, candidate in
                OptionRow(letter: Self.letter(index), candidate: candidate,
                          isStop: planner.isStop(candidate.id),
                          isVisited: planner.visitedStopIDs.contains(candidate.id),
                          isSelected: selection == candidate.id,
                          minutesAdded: minutesAdded(candidate),
                          onSelect: { selection = candidate.id },
                          onAction: { primaryAction(for: candidate) })
            }

            slider
            footer
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 36).fill(.white))
        .shadow(color: .black.opacity(0.15), radius: 12, y: 2)
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
    }

    private var sheetBigText: String {
        if planner.route != nil { return planner.eta(along: scrubAlong).shortTime }
        return "≤ \(planner.maxMinutes) min"
    }

    private var sheetSubtitle: String {
        let kind = planner.selectedCategory?.title.lowercased() ?? "stops"
        if let route = planner.route {
            let km = String(format: "%.1f", scrubAlong / 1000)
            return scrubAlong < 50 ? "Best \(kind) near the start" : "Best \(kind) near \(km) of \(String(format: "%.1f", route.length / 1000)) km"
        }
        return "Best \(kind) \(planner.mode == .bike ? "by bike" : "on foot") from you"
    }

    @ViewBuilder
    private var slider: some View {
        if let route = planner.route, route.length > planner.progressAlong + 1 {
            VStack(spacing: 2) {
                Slider(value: $scrubAlong, in: planner.progressAlong...route.length)
                    .tint(Palette.green)
                    .accessibilityLabel("Time along the route")
                    .accessibilityValue(planner.eta(along: scrubAlong).shortTime)
                HStack {
                    Text(planner.isRiding ? "You" : "Start")
                    Spacer()
                    Text("\(route.name.replacingOccurrences(of: "To ", with: "")), \(planner.finishTime?.shortTime ?? "")")
                        .lineLimit(1)
                }
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Palette.muted)
            }
        }
    }

    @ViewBuilder
    private var footer: some View {
        if planner.isRiding {
            BigButton(title: "Back to ride", background: Palette.yellow, foreground: Palette.ink) {
                planner.resumeRide()
                go(to: .ride)
            }
        } else if planner.route != nil {
            HStack(spacing: 8) {
                Button {
                    showingItinerary = true
                } label: {
                    Image(systemName: "list.number")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(Palette.green)
                        .frame(width: 56, height: 56)
                        .background(Circle().fill(Palette.green.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Trip details")
                BigButton(title: goTitle, background: Palette.green, foreground: .white) {
                    planner.startRide()
                    go(to: .ride)
                    frameRide()
                }
            }
        }
    }

    private var goTitle: String {
        let arrive = "arrive \(planner.finishTime?.shortTime ?? "")"
        if planner.stops.isEmpty { return "Just go · \(arrive)" }
        let count = planner.stops.count == 1 ? "1 stop" : "\(planner.stops.count) stops"
        return "Go · \(count) · \(arrive)"
    }

    /// Along a route: add or remove the stop. Around you: plan a route to the place.
    private func primaryAction(for candidate: Candidate) {
        if candidate.isAlongRoute {
            guard !planner.visitedStopIDs.contains(candidate.id) else { return }
            withAnimation(motion) {
                if planner.isStop(candidate.id) {
                    planner.removeStop(placeID: candidate.id)
                } else {
                    planner.addStop(placeID: candidate.id)
                }
            }
        } else {
            Task {
                await buildRoute(to: .place(candidate.place))
                guard planner.route != nil, !planner.isRiding else { return }
                planner.startRide()
                go(to: .ride)
                frameRide()
            }
        }
    }

    private var allPlacesSheet: some View {
        let candidates = planner.visibleCandidates
        let top = PinLayout.topPicks(candidates, saved: planner.savedPlaceIDs)
        return NavigationStack {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(candidates) { candidate in
                        PlaceRow(candidate: candidate, isTopPick: top.contains(candidate.id),
                                 isStop: planner.isStop(candidate.id),
                                 onPrimary: { primaryAction(for: candidate) })
                            .contentShape(Rectangle())
                            .onTapGesture {
                                selection = candidate.id
                                showingAll = false
                            }
                        Divider().padding(.leading, 60)
                    }
                }
            }
            .navigationTitle(planner.selectedCategory?.title ?? "All stops")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showingAll = false }
                }
            }
        }
    }

    // MARK: - Ride

    private var rideChrome: some View {
        VStack(spacing: 0) {
            HStack {
                if planner.ridePhase != .finished {
                    Button {
                        planner.endRide()
                        go(to: .plan)
                    } label: {
                        Text("End ride")
                            .font(.system(size: 17, weight: .heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 20)
                            .frame(height: 48)
                            .background(Capsule().fill(Palette.darkButton))
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                if planner.ridePhase != .finished {
                    Button {
                        openFan(from: .ride)
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 48, height: 48)
                            .background(Circle().fill(Palette.green))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Add a stop ahead")
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)

            Spacer(minLength: 0)

            rideSheet
        }
    }

    private var rideSheet: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                switch planner.ridePhase {
                case .riding: ridingContent
                case .atStop: atStopContent
                case .finished: finishedContent
                }
            }
            .transition(.opacity)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.3).delay(0.2), value: planner.ridePhase)

            ProgressLine(planner: planner)
                .padding(.top, 18)
        }
        .padding(.horizontal, 22)
        .padding(.top, 20)
        .padding(.bottom, 18)
        .foregroundStyle(.white)
        .background(RoundedRectangle(cornerRadius: 36).fill(Palette.ink))
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
    }

    private var ridingContent: some View {
        let target = planner.rideTarget
        let minutes = planner.minutesLeft()
        let arrival = target.map { planner.arrival(at: $0) }
        let then = planner.stopAfterTarget?.place.name ?? (target?.isFinish == false ? "the finish" : nil)
        return VStack(alignment: .leading, spacing: 0) {
            Text(target?.isFinish == true ? "Last stretch" : "Next stop")
                .font(.system(size: 19, weight: .bold))
            BigNumber(value: "\(minutes)", unit: "min left")
            Text(target?.name ?? "")
                .font(.system(size: 27, weight: .black))
                .lineLimit(1)
            Text([arrival.map { "Arrive \($0.shortTime)" }, then.map { "then \($0)" }].compactMap { $0 }.joined(separator: ", "))
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Palette.onInk)
                .lineLimit(1)
            BigButton(title: "I'm here", background: minutes <= 1 ? Palette.yellow : .white, foreground: Palette.ink) {
                withAnimation(motion) { planner.arriveAtTarget() }
            }
            .padding(.top, 14)
        }
    }

    private var atStopContent: some View {
        let stop = planner.rideTarget?.stop
        let next = planner.stopAfterTarget
        let nextMinutes: Int? = stop.map { here in
            let along = next?.along ?? planner.route?.length ?? here.along
            let metres = max(0, along - here.along) + here.offRoute + (next?.offRoute ?? 0)
            return max(1, Int((metres / planner.mode.speed / 60).rounded()))
        }
        return VStack(alignment: .leading, spacing: 0) {
            Text("You're here. Leave by")
                .font(.system(size: 19, weight: .bold))
            BigNumber(value: planner.leaveBy?.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute()) ?? "",
                      unit: planner.leaveBy.map { $0.formatted(.dateTime.hour(.defaultDigits(amPM: .abbreviated))).filter { $0.isLetter } } ?? "")
            Text(stop?.place.name ?? "")
                .font(.system(size: 27, weight: .black))
                .lineLimit(1)
            Text("Next: \(next?.place.name ?? "the finish")\(nextMinutes.map { ", \($0) min" } ?? "")")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Palette.onInk)
                .lineLimit(1)
            BigButton(title: "Keep riding", background: Palette.yellow, foreground: Palette.ink) {
                withAnimation(motion) { planner.keepRiding() }
            }
            .padding(.top, 14)
        }
    }

    private var finishedContent: some View {
        let finished = planner.finishedAt ?? Date()
        let total = planner.rideStartedAt.map { finished.timeIntervalSince($0) } ?? 0
        let visited = planner.visitedStopIDs.count
        return VStack(alignment: .leading, spacing: 0) {
            Text("You made it at")
                .font(.system(size: 19, weight: .bold))
            BigNumber(value: finished.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute()),
                      unit: finished.formatted(.dateTime.hour(.defaultDigits(amPM: .abbreviated))).filter { $0.isLetter })
            Text("\(visited == 1 ? "1 stop" : "\(visited) stops"), \(Self.duration(total)) in all")
                .font(.system(size: 22, weight: .black))
                .lineLimit(1)
            BigButton(title: "Done", background: Palette.yellow, foreground: Palette.ink) {
                planner.endRide()
                planner.clearRoute()
                bloomed = true
                go(to: .fan)
                withAnimation { camera = .automatic }
            }
            .padding(.top, 14)
        }
    }

    private static func duration(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded()))
        if minutes < 60 { return "\(minutes) min" }
        return "\(minutes / 60) hr \(minutes % 60) min"
    }

    // MARK: - Routing

    private func afterNewRoute() {
        selection = nil
        scrubAlong = 0
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.6)) { camera = .automatic }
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
            afterNewRoute()
            fanReturn = nil
            if screen == .fan { openPlan() }
        } catch {
            planner.loadError = "Couldn't find a route there. \(error.localizedDescription)"
        }
    }
}

// MARK: - Pieces

/// Bike and walk icons side by side, with the current choice filled.
private struct ModeSwitch: View {
    let mode: TravelMode
    let motion: Animation?
    let onChange: (TravelMode) -> Void
    @Namespace private var selection

    var body: some View {
        HStack(spacing: 2) {
            ForEach(TravelMode.allCases) { option in
                let on = option == mode
                Button {
                    withAnimation(motion) { onChange(option) }
                } label: {
                    Image(systemName: option.symbol)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(on ? Color.white : Palette.muted)
                    .frame(width: 46, height: 38)
                    .background {
                        if on {
                            Capsule().fill(Palette.green).matchedGeometryEffect(id: "on", in: selection)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option == .bike ? "Bike" : "Walk")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule().fill(.white))
        .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
    }
}

/// "Off route  1  2  3  5  10  15 min": how far you'll go for this stop. Shown every time you pick one.
private struct MinutesChips: View {
    let minutes: Int
    let label: String
    let motion: Animation?
    let onChange: (Int) -> Void

    var body: some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Palette.muted)
                .fixedSize()
            ForEach(TripPlanner.minuteChoices, id: \.self) { choice in
                let on = choice == minutes
                Button {
                    withAnimation(motion) { onChange(choice) }
                } label: {
                    Text("\(choice)")
                        .font(.system(size: 15, weight: .heavy))
                        .monospacedDigit()
                        .foregroundStyle(on ? Color.white : Palette.ink)
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(Capsule().fill(on ? Palette.green : Palette.paper))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(choice) minutes")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            Text("min")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Palette.muted)
                .fixedSize()
        }
    }
}

/// Huge yellow number with its unit, like "8 min left".
private struct BigNumber: View {
    let value: String
    let unit: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(value)
                .font(.system(size: 104, weight: .black, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(unit)
                .font(.system(size: 30, weight: .heavy))
        }
        .foregroundStyle(Palette.yellow)
        .animation(.easeOut(duration: 0.35), value: value)
    }
}

private struct BigButton: View {
    let title: String
    let background: Color
    let foreground: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 20, weight: .heavy))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(foreground)
                .frame(maxWidth: .infinity)
                .frame(height: 60)
                .background(Capsule().fill(background))
        }
        .buttonStyle(.plain)
        .animation(.easeInOut(duration: 0.4), value: background)
    }
}

/// Yellow "you" dot with an ink ring.
private struct RiderDot: View {
    let size: CGFloat

    var body: some View {
        Circle()
            .fill(Palette.yellow)
            .frame(width: size, height: size)
            .overlay(Circle().stroke(Palette.ink, lineWidth: 3))
            .shadow(color: .black.opacity(0.3), radius: 3)
    }
}

/// Numbered stop pin. Checked once visited; the next stop is larger with a pulsing yellow ring.
private struct RideStopPin: View {
    let number: Int
    let category: PlaceCategory
    let isVisited: Bool
    let isNext: Bool
    @State private var pulse = false

    var body: some View {
        ZStack {
            if isNext {
                Circle()
                    .fill(Palette.yellow)
                    .frame(width: 34, height: 34)
                    .scaleEffect(pulse ? 2 : 0.9)
                    .opacity(pulse ? 0 : 0.9)
                    .onAppear {
                        withAnimation(.easeOut(duration: 1.8).repeatForever(autoreverses: false)) { pulse = true }
                    }
            }
            Group {
                if isVisited {
                    Image(systemName: "checkmark").font(.system(size: 13, weight: .black))
                } else {
                    Text("\(number)").font(.system(size: isNext ? 16 : 13, weight: .black))
                }
            }
            .foregroundStyle(.white)
            .frame(width: isNext ? 36 : 28, height: isNext ? 36 : 28)
            .background(Circle().fill(isVisited ? Palette.green : category.color))
            .overlay(Circle().stroke(.white, lineWidth: 2.5))
            .shadow(color: .black.opacity(0.3), radius: 2)
        }
    }
}

/// The slider's line, become the trip: ridden part in yellow, numbered stops, the finish and its time.
private struct ProgressLine: View {
    let planner: TripPlanner

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                let width = geo.size.width
                let length = max(1, planner.route?.length ?? 1)
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.emptyLine).frame(height: 8)
                    Capsule().fill(Palette.yellow).frame(width: max(8, width * planner.rideFraction), height: 8)
                    ForEach(Array(planner.stops.enumerated()), id: \.element.id) { index, stop in
                        let visited = planner.visitedStopIDs.contains(stop.id)
                        Group {
                            if visited {
                                Image(systemName: "checkmark").font(.system(size: 10, weight: .black))
                            } else {
                                Text("\(index + 1)").font(.system(size: 11, weight: .black))
                            }
                        }
                        .foregroundStyle(visited ? Palette.ink : .white)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(visited ? Palette.yellow : Palette.darkButton))
                        .overlay(Circle().stroke(Palette.ink, lineWidth: 2))
                        .position(x: min(width - 11, max(11, width * stop.along / length)), y: 11)
                    }
                    RiderDotSmall()
                        .position(x: min(width - 9, max(9, width * planner.rideFraction)), y: 11)
                }
                .frame(height: 22)
            }
            .frame(height: 22)
            HStack {
                Text(planner.isLive ? "You" : "Start")
                Spacer()
                Text("\(planner.route?.name.replacingOccurrences(of: "To ", with: "") ?? "Finish"), \(planner.finishTime?.shortTime ?? "")")
                    .lineLimit(1)
            }
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(Palette.onInk)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Trip progress")
        .accessibilityValue("\(Int(planner.rideFraction * 100)) percent, \(planner.visitedStopIDs.count) of \(planner.stops.count) stops visited")
    }
}

private struct RiderDotSmall: View {
    var body: some View {
        Circle()
            .fill(Palette.yellow)
            .frame(width: 18, height: 18)
            .overlay(Circle().stroke(Palette.ink, lineWidth: 3))
    }
}

/// One of the three options: letter matching its pin, reason to go, numbers, and Add.
private struct OptionRow: View {
    let letter: String
    let candidate: Candidate
    let isStop: Bool
    let isVisited: Bool
    let isSelected: Bool
    let minutesAdded: Int
    let onSelect: () -> Void
    let onAction: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(letter)
                .font(.system(size: 17, weight: .black))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(Circle().fill(candidate.place.category.color))
            VStack(alignment: .leading, spacing: 1) {
                Text(candidate.place.name)
                    .font(.system(size: 17, weight: .heavy))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Text(candidate.headline)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Palette.ink.opacity(0.8))
                    .lineLimit(1)
                Text(candidate.meta)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button(action: onAction) {
                Group {
                    if !candidate.isAlongRoute {
                        Text("Go")
                    } else if isVisited {
                        Image(systemName: "checkmark")
                    } else if isStop {
                        Label("Added", systemImage: "checkmark").labelStyle(.titleAndIcon)
                    } else {
                        Text("Add +\(minutesAdded)m")
                    }
                }
                .font(.system(size: 15, weight: .heavy))
                .foregroundStyle(isStop ? Palette.green : .white)
                .padding(.horizontal, 14)
                .frame(height: 40)
                .background(Capsule().fill(isStop ? Palette.green.opacity(0.12) : Palette.green))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(!candidate.isAlongRoute ? "Plan a route here"
                                : isStop ? "Remove stop" : "Add stop, adds \(minutesAdded) minutes")
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 18).fill(isSelected ? Palette.paper : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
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
