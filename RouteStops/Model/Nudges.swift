import Foundation

/// One suggestion: "Cycle 6 minutes and get the chocolate chip walnut cookie at Levain."
struct Nudge: Hashable {
    let place: Place
    let minutes: Int
    let mode: TravelMode

    var message: String {
        let verb = mode == .bike ? "Cycle" : "Walk"
        return "\(verb) \(minutes) min and \(place.pitch)."
    }
}

/// A daily time window for nudges, e.g. 8:30-8:45.
struct NudgeWindow: Identifiable, Hashable {
    var id: String { label }
    let label: String
    let hour: Int
    let minute: Int

    /// The windows from the project notes.
    static let defaults = [
        NudgeWindow(label: "Morning, 8:30", hour: 8, minute: 30),
        NudgeWindow(label: "Afternoon, 3:00", hour: 15, minute: 0),
        NudgeWindow(label: "Evening, 9:30", hour: 21, minute: 30),
    ]
}

/// Picks a good place that is close and open when you'd get there.
enum NudgePicker {
    static func rank(places: [Place], from origin: GeoPoint, at date: Date, mode: TravelMode,
                     maxMinutes: Int = 15, saved: Set<String> = [],
                     categories: Set<PlaceCategory> = Set(PlaceCategory.allCases)) -> [Nudge] {
        places.compactMap { place -> (Nudge, Double)? in
            guard categories.contains(place.category), place.passesQualityBar else { return nil }
            let minutes = mode.minutes(forMetres: Geo.distance(origin, place.location))
            guard minutes <= maxMinutes else { return nil }
            let arrival = date.addingTimeInterval(TimeInterval(minutes * 60))
            guard place.hours.isOpen(at: arrival) == true else { return nil }
            // Higher rating, a real "why", and places you saved rank first; long trips rank lower.
            var score = (place.rating ?? 4.0) * 10
            score += place.why.isEmpty ? 0 : 3
            score += saved.contains(place.id) ? 8 : 0
            score -= Double(minutes) * 0.5
            return (Nudge(place: place, minutes: minutes, mode: mode), score)
        }
        .sorted { $0.1 > $1.1 }
        .map { $0.0 }
    }

    /// Different pick for each day and window, so you don't get the same place every time.
    static func pick(places: [Place], from origin: GeoPoint, at date: Date, mode: TravelMode,
                     saved: Set<String> = [], categories: Set<PlaceCategory>, avoiding recent: Set<String> = []) -> Nudge? {
        let ranked = rank(places: places, from: origin, at: date, mode: mode, saved: saved, categories: categories)
        let fresh = ranked.filter { !recent.contains($0.place.id) }
        let pool = Array((fresh.isEmpty ? ranked : fresh).prefix(3))
        guard !pool.isEmpty else { return nil }
        let seed = WeeklyHours.minuteOfWeek(date)
        return pool[seed % pool.count]
    }
}

/// Writes stops as KML, which Google My Maps imports (one layer per category plus the route).
enum KMLExporter {
    static func kml(route: Route, stops: [Stop], etaFor: (Stop) -> Date) -> String {
        let timeFormat = Date.FormatStyle(date: .omitted, time: .shortened)
            .weekday(.abbreviated)
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
        }
        let line = route.points.map { "\($0.lng),\($0.lat),0" }.joined(separator: " ")
        var folders = ""
        for category in PlaceCategory.allCases {
            let inCategory = stops.filter { $0.place.category == category }
            guard !inCategory.isEmpty else { continue }
            folders += "<Folder><name>\(category.title)</name>\n"
            for (i, stop) in inCategory.enumerated() {
                let p = stop.place
                let desc = [p.why.isEmpty ? nil : "Get \(p.why)",
                            "ETA \(etaFor(stop).formatted(timeFormat))",
                            p.ratingText, p.address].compactMap { $0 }.joined(separator: " · ")
                folders += """
                <Placemark><name>\(i + 1). \(esc(p.name))</name><description>\(esc(desc))</description>\
                <Point><coordinates>\(p.location.lng),\(p.location.lat),0</coordinates></Point></Placemark>

                """
            }
            folders += "</Folder>\n"
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <kml xmlns="http://www.opengis.net/kml/2.2"><Document><name>\(esc(route.name)) stops</name>
        <Folder><name>Route</name><Placemark><name>\(esc(route.name))</name>\
        <LineString><tessellate>1</tessellate><coordinates>\(line)</coordinates></LineString></Placemark></Folder>
        \(folders)</Document></kml>
        """
    }
}
