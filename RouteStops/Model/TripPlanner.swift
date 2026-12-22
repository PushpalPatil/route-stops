import Foundation
import Observation

/// A place near the route, with when you'd reach it.
struct Candidate: Identifiable, Hashable {
    let place: Place
    /// Straight-line metres from the route to the place.
    let offRoute: Double
    /// Metres from the route start to the point where you'd turn off.
    let along: Double
    let eta: Date
    /// nil when the hours are unknown.
    let openAtETA: Bool?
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
    var startTime: Date = TripPlanner.nextMorning()
    var selectedCategory: PlaceCategory? = .coffee
    private(set) var stops: [Stop] = []
    var savedPlaceIDs: Set<String> = []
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
            if let url = bundle.url(forResource: "flatiron-to-battery", withExtension: "gpx") {
                route = GPXParser.parse(try Data(contentsOf: url), fallbackName: "Flatiron to the Battery")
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
    }

    // MARK: Suggestions

    /// Places in `category` close to the route, in the order you'd pass them.
    func candidates(for category: PlaceCategory) -> [Candidate] {
        guard let route else { return [] }
        return places
            .filter { $0.category == category && $0.passesQualityBar }
            .compactMap { place -> Candidate? in
                let (offRoute, along) = route.project(place.location)
                guard offRoute <= mode.maxDetour else { return nil }
                let arrival = eta(along: along, offRoute: offRoute, excluding: place.id)
                return Candidate(place: place, offRoute: offRoute, along: along,
                                 eta: arrival, openAtETA: place.hours.isOpen(at: arrival))
            }
            .sorted { $0.along < $1.along }
    }

    var visibleCandidates: [Candidate] {
        selectedCategory.map(candidates(for:)) ?? []
    }

    /// Arrival time at a point `along` metres into the route, including time spent at earlier stops.
    func eta(along: Double, offRoute: Double = 0, excluding placeID: String? = nil) -> Date {
        var seconds = (along + offRoute) / mode.speed
        for stop in stops where stop.along < along && stop.id != placeID {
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
}
