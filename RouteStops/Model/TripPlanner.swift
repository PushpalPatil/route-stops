import Foundation
import Observation

/// A place near the route (or near you, when there's no route), with when you'd reach it.
struct Candidate: Identifiable, Hashable {
    let place: Place
    /// Straight-line metres from the route (or from you) to the place.
    let offRoute: Double
    /// Metres from the route start to the point where you'd turn off (or from you, when there's no route).
    let along: Double
    let eta: Date
    /// nil when the hours are unknown.
    let openAtETA: Bool?
    /// Minutes off the route, or minutes away from you.
    let minutes: Int
    /// false when there's no route and the place is measured from your location.
    let isAlongRoute: Bool
    var id: String { place.id }
}

struct Stop: Identifiable, Hashable {
    let place: Place
    let offRoute: Double
    let along: Double
    var dwell: TimeInterval
    var id: String { place.id }
}

/// All the route-planning state: the route, the place database, the chosen stops.
@Observable
final class TripPlanner {
    private(set) var places: [Place] = []
    private(set) var route: Route?
    var mode: TravelMode = .bike
    /// Show places up to this many minutes off the route, or away from you when there's no route.
    var maxMinutes: Int = 3
    static let minuteChoices = [1, 3, 5, 10, 15, 20]
    /// 16 Madison Square West, the project's fixed start point, used until there's a location fix.
    static let defaultOrigin = GeoPoint(lat: 40.7425, lng: -73.9895)
    /// Where you are now (or the default start). Places are measured from here when there's no route.
    var origin: GeoPoint = TripPlanner.defaultOrigin
    var startTime: Date = TripPlanner.nextMorning()
    var selectedCategory: PlaceCategory? = .coffee
    private(set) var stops: [Stop] = []
    var savedPlaceIDs: Set<String> = []
    /// True when the route starts at the phone's live location; ETAs then count from now and from where you are.
    private(set) var isLive = false
    /// Metres along the route you've already covered (live routes only). Places behind you are hidden.
    private(set) var progressAlong: Double = 0
    var loadError: String?

    init(places: [Place] = [], route: Route? = nil) {
        self.places = places
        self.route = route
    }

    // MARK: Loading

    func loadBundledData(bundle: Bundle = .main) {
        do {
            if let url = bundle.url(forResource: "places", withExtension: "csv") {
                places = try PlaceCSV.parse(String(contentsOf: url, encoding: .utf8))
            }
            // Restaurants and cafes from the user's Google Maps saved lists (tools/import_saved_places.py).
            if let url = bundle.url(forResource: "saved-places", withExtension: "csv") {
                merge(saved: try PlaceCSV.parse(String(contentsOf: url, encoding: .utf8)))
            }
        } catch {
            loadError = "Couldn't load the sample data: \(error.localizedDescription)"
        }
    }

    /// Adds saved places, and marks ones already in the database as saved instead of adding them twice.
    func merge(saved: [Place]) {
        let existing = Set(places.map(\.id))
        for place in saved {
            if place.isSavedInGoogleMaps { savedPlaceIDs.insert(place.id) }
            if existing.contains(place.id) {
                if let i = places.firstIndex(where: { $0.id == place.id }) { places[i].lists = place.lists }
            } else {
                places.append(place)
            }
        }
    }

    /// Use a route planned from the live location to a destination.
    func setLiveRoute(_ newRoute: Route) {
        route = newRoute
        stops = []
        isLive = true
        progressAlong = 0
        startTime = Date()
    }

    /// Called as the live location changes: move along the route and restart the clock from now.
    func updateLivePosition(_ point: GeoPoint, now: Date = Date()) {
        guard isLive, let route else { return }
        let (offRoute, along) = route.project(point)
        // Ignore fixes far from the route (e.g. a jump while the GPS settles); never move backwards much.
        guard offRoute < 300, along > progressAlong - 100 else { return }
        progressAlong = along
        startTime = now
    }

    func loadDemoRoute(bundle: Bundle = .main) {
        guard let url = bundle.url(forResource: "flatiron-to-battery", withExtension: "gpx"),
              let data = try? Data(contentsOf: url),
              let demo = GPXParser.parse(data, fallbackName: "Flatiron to the Battery") else { return }
        route = demo
        stops = []
        isLive = false
        progressAlong = 0
        startTime = Date()
    }

    /// Back to "around you": no route, places measured from your location.
    func clearRoute() {
        route = nil
        stops = []
        isLive = false
        progressAlong = 0
    }

    /// Straight-line radius you can cover in `maxMinutes`, for drawing the reach circle.
    var reachRadius: Double {
        Double(maxMinutes * 60) * mode.speed / 1.3
    }

    func importRoute(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url),
              let newRoute = GPXParser.parse(data, fallbackName: url.deletingPathExtension().lastPathComponent)
        else {
            loadError = "That file doesn't look like a GPX route with at least two points."
            return
        }
        route = newRoute
        stops = []
        isLive = false
        progressAlong = 0
        startTime = Date()
    }

    // MARK: Suggestions

    /// Places in `category` close to the route, in the order you'd pass them.
    /// With a route: places within `maxMinutes` of it, in the order you'll pass them.
    /// Without one: places within `maxMinutes` of `origin`, closest first.
    func candidates(for category: PlaceCategory, now: Date = Date()) -> [Candidate] {
        let pool = places.filter { $0.category == category && $0.passesQualityBar }
        guard let route else {
            return pool
                .compactMap { place -> Candidate? in
                    let distance = Geo.distance(origin, place.location)
                    let minutes = mode.minutes(forMetres: distance)
                    guard minutes <= maxMinutes else { return nil }
                    let arrival = now.addingTimeInterval(TimeInterval(minutes * 60))
                    return Candidate(place: place, offRoute: distance, along: distance, eta: arrival,
                                     openAtETA: place.hours.isOpen(at: arrival), minutes: minutes, isAlongRoute: false)
                }
                .sorted { $0.along < $1.along }
        }
        return pool
            .compactMap { place -> Candidate? in
                let (offRoute, along) = route.project(place.location)
                let minutes = mode.minutes(forMetres: offRoute)
                guard minutes <= maxMinutes, along >= progressAlong - 50 else { return nil }
                let arrival = eta(along: along, offRoute: offRoute, excluding: place.id)
                return Candidate(place: place, offRoute: offRoute, along: along, eta: arrival,
                                 openAtETA: place.hours.isOpen(at: arrival), minutes: minutes, isAlongRoute: true)
            }
            .sorted { $0.along < $1.along }
    }

    /// The selected category, or every category ("All") when none is selected.
    var visibleCandidates: [Candidate] {
        if let selectedCategory { return candidates(for: selectedCategory) }
        return PlaceCategory.allCases.flatMap { candidates(for: $0) }.sorted { $0.along < $1.along }
    }

    /// Arrival time at a point `along` metres into the route, including time spent at earlier stops.
    func eta(along: Double, offRoute: Double = 0, excluding placeID: String? = nil) -> Date {
        var seconds = (max(0, along - progressAlong) + offRoute) / mode.speed
        for stop in stops where stop.along < along && stop.along >= progressAlong - 50
            && stop.id != placeID && !visitedStopIDs.contains(stop.id) {
            seconds += stop.dwell + 2 * stop.offRoute / mode.speed
        }
        return startTime.addingTimeInterval(seconds)
    }

    func eta(for stop: Stop) -> Date {
        eta(along: stop.along, offRoute: stop.offRoute, excluding: stop.id)
    }

    var finishTime: Date? {
        guard let route else { return nil }
        return eta(along: route.length + 1)
    }

    // MARK: Stops

    func isStop(_ placeID: String) -> Bool { stops.contains { $0.id == placeID } }

    @discardableResult
    func addStop(placeID: String) -> Bool {
        guard !isStop(placeID), let route,
              let place = places.first(where: { $0.id == placeID }) else { return false }
        let (offRoute, along) = route.project(place.location)
        stops.append(Stop(place: place, offRoute: offRoute, along: along, dwell: place.category.typicalDwell))
        stops.sort { $0.along < $1.along }
        return true
    }

    func removeStop(placeID: String) {
        stops.removeAll { $0.id == placeID }
        visitedStopIDs.remove(placeID)
    }

    func removeStops(at offsets: IndexSet) {
        for i in offsets.sorted(by: >) { stops.remove(at: i) }
    }

    func setDwell(_ dwell: TimeInterval, for placeID: String) {
        guard let i = stops.firstIndex(where: { $0.id == placeID }) else { return }
        stops[i].dwell = dwell
    }

    func toggleSaved(_ placeID: String) {
        if savedPlaceIDs.contains(placeID) { savedPlaceIDs.remove(placeID) } else { savedPlaceIDs.insert(placeID) }
    }

    // MARK: Helpers

    static func nextMorning(hour: Int = 9, from now: Date = Date()) -> Date {
        let cal = WeeklyHours.calendar
        let today = cal.date(bySettingHour: hour, minute: 0, second: 0, of: now) ?? now
        return today > now ? today : cal.date(byAdding: .day, value: 1, to: today) ?? today
    }

    // MARK: Ride (the journey after Go)

    enum RidePhase: Equatable {
        case riding, atStop, finished
    }

    /// Where the rider is heading next: an unvisited stop, or the end of the route.
    struct RideTarget: Equatable {
        let name: String
        let along: Double
        let offRoute: Double
        let stop: Stop?
        var isFinish: Bool { stop == nil }
    }

    private(set) var isRiding = false
    private(set) var ridePhase: RidePhase = .riding
    /// Stops already reached. Kept, so the trip still shows them checked and counts them at the end.
    private(set) var visitedStopIDs: Set<String> = []
    private(set) var rideStartedAt: Date?
    private(set) var arrivedAt: Date?
    private(set) var finishedAt: Date?

    func startRide(now: Date = Date()) {
        guard route != nil else { return }
        isRiding = true
        ridePhase = .riding
        visitedStopIDs = []
        arrivedAt = nil
        finishedAt = nil
        rideStartedAt = now
        startTime = now
    }

    /// After a mid-ride "+": back to riding from where you are, keeping what you've visited.
    func resumeRide(now: Date = Date()) {
        guard isRiding else { return }
        if ridePhase == .finished { ridePhase = .riding }
        startTime = now
    }

    /// Ends the ride and returns to planning, with the same route and stops.
    func endRide() {
        isRiding = false
        ridePhase = .riding
        visitedStopIDs = []
        arrivedAt = nil
        finishedAt = nil
        rideStartedAt = nil
        if !isLive { progressAlong = 0 }
    }

    var rideTarget: RideTarget? {
        guard let route else { return nil }
        if let stop = stops.first(where: { !visitedStopIDs.contains($0.id) }) {
            return RideTarget(name: stop.place.name, along: stop.along, offRoute: stop.offRoute, stop: stop)
        }
        return RideTarget(name: route.end == nil ? "Finish" : route.name.replacingOccurrences(of: "To ", with: ""),
                          along: route.length, offRoute: 0, stop: nil)
    }

    /// The stop after the current target, for "then X".
    var stopAfterTarget: Stop? {
        let unvisited = stops.filter { !visitedStopIDs.contains($0.id) }
        return unvisited.count > 1 ? unvisited[1] : nil
    }

    func arrival(at target: RideTarget) -> Date {
        if let stop = target.stop { return eta(for: stop) }
        return eta(along: target.along + 1)
    }

    /// Whole minutes until the next target, never below 0.
    func minutesLeft(now: Date = Date()) -> Int {
        guard let target = rideTarget else { return 0 }
        return max(0, Int((arrival(at: target).timeIntervalSince(now) / 60).rounded(.up)))
    }

    /// "I'm here": arrive at the next stop, or finish.
    func arriveAtTarget(now: Date = Date()) {
        guard isRiding, let target = rideTarget else { return }
        progressAlong = max(progressAlong, target.along)
        if target.isFinish {
            ridePhase = .finished
            finishedAt = now
        } else {
            ridePhase = .atStop
            arrivedAt = now
        }
    }

    var leaveBy: Date? {
        guard ridePhase == .atStop, let arrivedAt, let stop = rideTarget?.stop else { return nil }
        return arrivedAt.addingTimeInterval(stop.dwell)
    }

    /// Leave the stop you're at and start the next leg.
    func keepRiding(now: Date = Date()) {
        guard ridePhase == .atStop, let stop = rideTarget?.stop else { return }
        visitedStopIDs.insert(stop.id)
        arrivedAt = nil
        ridePhase = .riding
        startTime = now
    }

    /// Demo playback for routes that aren't live (the demo and imported GPX): move along the route,
    /// holding about a minute short of the next target until the rider taps "I'm here".
    func simulateRide(seconds: TimeInterval, speedup: Double = 40, now: Date = Date()) {
        guard isRiding, !isLive, ridePhase == .riding, let target = rideTarget else { return }
        let hold = max(progressAlong, target.along - mode.speed * 45)
        progressAlong = min(progressAlong + mode.speed * seconds * speedup, hold)
        startTime = now
    }

    /// 0...1 along the route, for the progress line.
    var rideFraction: Double {
        guard let length = route?.length, length > 0 else { return 0 }
        return min(1, max(0, progressAlong / length))
    }
}
