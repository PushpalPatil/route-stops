import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// A cycling or walking route, e.g. a GPX exported from Strava or AllTrails.
struct Route: Equatable {
    var name: String
    var points: [GeoPoint]
    /// Metres from the start to each point.
    let cumulative: [Double]

    init(name: String, points: [GeoPoint]) {
        self.name = name
        self.points = points
        var cum: [Double] = [0]
        for i in points.indices.dropFirst() {
            cum.append(cum[i - 1] + Geo.distance(points[i - 1], points[i]))
        }
        self.cumulative = cum
    }

    var length: Double { cumulative.last ?? 0 }
    var start: GeoPoint? { points.first }
    var end: GeoPoint? { points.last }

    /// The point `along` metres from the start.
    func point(at along: Double) -> GeoPoint {
        guard let first = points.first else { return GeoPoint(lat: 0, lng: 0) }
        if along <= 0 { return first }
        for i in 1..<points.count where cumulative[i] >= along {
            let seg = cumulative[i] - cumulative[i - 1]
            let t = seg > 0 ? (along - cumulative[i - 1]) / seg : 0
            let a = points[i - 1], b = points[i]
            return GeoPoint(lat: a.lat + (b.lat - a.lat) * t, lng: a.lng + (b.lng - a.lng) * t)
        }
        return points.last ?? first
    }

    /// The part of the route between two distances, for drawing a leg.
    func points(from start: Double, to end: Double) -> [GeoPoint] {
        guard end > start, points.count > 1 else { return [] }
        var result = [point(at: start)]
        for i in points.indices where cumulative[i] > start && cumulative[i] < end {
            result.append(points[i])
        }
        result.append(point(at: end))
        return result
    }

    /// Distance from `p` to the closest point on the route, and how far along the route that is.
    func project(_ p: GeoPoint) -> (offRoute: Double, along: Double) {
        guard points.count > 1 else {
            return (points.first.map { Geo.distance($0, p) } ?? .infinity, 0)
        }
        var best = (offRoute: Double.infinity, along: 0.0)
        // Local flat projection around p, accurate enough at city scale.
        let kx = 111_320 * cos(p.lat * .pi / 180)
        let ky = 110_540.0
        for i in 0..<(points.count - 1) {
            let a = points[i], b = points[i + 1]
            let ax = (a.lng - p.lng) * kx, ay = (a.lat - p.lat) * ky
            let bx = (b.lng - p.lng) * kx, by = (b.lat - p.lat) * ky
            let dx = bx - ax, dy = by - ay
            let len2 = dx * dx + dy * dy
            let t = len2 == 0 ? 0 : max(0, min(1, -(ax * dx + ay * dy) / len2))
            let cx = ax + t * dx, cy = ay + t * dy
            let d = (cx * cx + cy * cy).squareRoot()
            if d < best.offRoute {
                best = (d, cumulative[i] + t * (cumulative[i + 1] - cumulative[i]))
            }
        }
        return best
    }
}

enum Geo {
    /// Haversine distance in metres.
    static func distance(_ a: GeoPoint, _ b: GeoPoint) -> Double {
        let r = 6_371_000.0
        let lat1 = a.lat * .pi / 180, lat2 = b.lat * .pi / 180
        let dLat = lat2 - lat1
        let dLng = (b.lng - a.lng) * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(lat1) * cos(lat2) * sin(dLng / 2) * sin(dLng / 2)
        return 2 * r * asin(min(1, h.squareRoot()))
    }
}

enum TravelMode: String, CaseIterable, Identifiable {
    case bike, walk
    var id: String { rawValue }
    var title: String { self == .bike ? "Bike" : "Walk" }
    var symbol: String { self == .bike ? "bicycle" : "figure.walk" }
    /// Average moving speed in metres per second (15 km/h and 4.8 km/h).
    var speed: Double { self == .bike ? 15_000.0 / 3600 : 4_800.0 / 3600 }
    /// How far off the route a stop may be, in metres.
    var maxDetour: Double { self == .bike ? 400 : 200 }
    /// Detours are there and back, and city routes wind, so scale straight-line distance.
    func minutes(forMetres m: Double) -> Int { max(1, Int((m * 1.3 / speed / 60).rounded())) }
}

/// Reads track points (`trkpt`) or route points (`rtept`) from a GPX file.
final class GPXParser: NSObject, XMLParserDelegate {
    private var points: [GeoPoint] = []
    private var name: String?
    private var text = ""

    static func parse(_ data: Data, fallbackName: String) -> Route? {
        let delegate = GPXParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse(), delegate.points.count >= 2 else { return nil }
        return Route(name: delegate.name ?? fallbackName, points: delegate.points)
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        text = ""
        if elementName == "trkpt" || elementName == "rtept",
           let lat = attributeDict["lat"].flatMap(Double.init),
           let lon = attributeDict["lon"].flatMap(Double.init) {
            points.append(GeoPoint(lat: lat, lng: lon))
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        if elementName == "name", name == nil {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { name = trimmed }
        }
    }
}

// MARK: - Pin layout

/// Several nearby places shown as one numbered bubble.
struct PinCluster: Identifiable, Hashable {
    let id: String
    let center: GeoPoint
    let count: Int
    let minLat: Double, maxLat: Double, minLng: Double, maxLng: Double
}

/// Keeps the map readable: top picks get full pins, the rest are small dots, and dots that would
/// overlap at the current zoom are grouped into clusters that split apart as you zoom in.
enum PinLayout {
    struct Result {
        var pins: [Candidate] = []
        var dots: [Candidate] = []
        var clusters: [PinCluster] = []
    }

    /// Best first: rating, your saves, whether there's a reason to go, open when you'd arrive, and closeness.
    static func ranked(_ items: [Candidate], saved: Set<String>) -> [Candidate] {
        func score(_ c: Candidate) -> Double {
            var s = (c.place.rating ?? 4.0) * 10
            if saved.contains(c.id) { s += 8 }
            if !c.place.why.isEmpty { s += 3 }
            if c.openAtETA == false { s -= 30 }
            return s - Double(c.minutes)
        }
        return items.map { ($0, score($0)) }.sorted { $0.1 > $1.1 }.map { $0.0 }
    }

    /// The ids of the best few places.
    static func topPicks(_ items: [Candidate], saved: Set<String>, count: Int = 5) -> Set<String> {
        Set(ranked(items, saved: saved).prefix(count).map(\.id))
    }

    /// `cellLat`/`cellLng` are the grid size in degrees; 0 turns clustering off.
    static func layout(_ items: [Candidate], topIDs: Set<String>, keep: Set<String>,
                       cellLat: Double, cellLng: Double) -> Result {
        var result = Result()
        var rest: [Candidate] = []
        for c in items {
            if topIDs.contains(c.id) || keep.contains(c.id) { result.pins.append(c) } else { rest.append(c) }
        }
        guard cellLat > 0, cellLng > 0 else {
            result.dots = rest
            return result
        }
        var cells: [String: [Candidate]] = [:]
        var order: [String] = []
        for c in rest {
            let row = Int((c.place.location.lat / cellLat).rounded(.down))
            let col = Int((c.place.location.lng / cellLng).rounded(.down))
            let key = "\(row):\(col)"
            if cells[key] == nil { order.append(key) }
            cells[key, default: []].append(c)
        }
        for key in order {
            guard let group = cells[key] else { continue }
            if group.count == 1 {
                result.dots.append(group[0])
                continue
            }
            let lats = group.map(\.place.location.lat)
            let lngs = group.map(\.place.location.lng)
            result.clusters.append(PinCluster(
                id: "cluster:" + key,
                center: GeoPoint(lat: lats.reduce(0, +) / Double(lats.count), lng: lngs.reduce(0, +) / Double(lngs.count)),
                count: group.count,
                minLat: lats.min() ?? 0, maxLat: lats.max() ?? 0,
                minLng: lngs.min() ?? 0, maxLng: lngs.max() ?? 0))
        }
        return result
    }
}
