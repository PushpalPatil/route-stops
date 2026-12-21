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
