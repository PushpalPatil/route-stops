import Foundation

/// A latitude/longitude pair. Kept free of CoreLocation so the model layer is plain Swift.
struct GeoPoint: Hashable, Codable {
    var lat: Double
    var lng: Double
}

enum PlaceCategory: String, CaseIterable, Identifiable, Codable {
    case coffee, food, dessert, viewpoint, sights, bathroom

    var id: String { rawValue }

    /// Accepts the spellings used in the project's CSVs ("viewpoints", "bathrooms", ...).
    init?(csvValue: String) {
        switch csvValue.trimmingCharacters(in: .whitespaces).lowercased() {
        case "coffee": self = .coffee
        case "food", "breakfast", "lunch": self = .food
        case "dessert", "desserts": self = .dessert
        case "viewpoint", "viewpoints": self = .viewpoint
        case "sight", "sights": self = .sights
        case "bathroom", "bathrooms": self = .bathroom
        default: return nil
        }
    }

    var title: String {
        switch self {
        case .coffee: return "Coffee"
        case .food: return "Food"
        case .dessert: return "Dessert"
        case .viewpoint: return "Views"
        case .sights: return "Sights"
        case .bathroom: return "Bathroom"
        }
    }

    var symbol: String {
        switch self {
        case .coffee: return "cup.and.saucer.fill"
        case .food: return "fork.knife"
        case .dessert: return "birthday.cake.fill"
        case .viewpoint: return "binoculars.fill"
        case .sights: return "building.columns.fill"
        case .bathroom: return "toilet.fill"
        }
    }

    /// Typical time spent at a stop, used to push back the ETA of later stops.
    var typicalDwell: TimeInterval {
        switch self {
        case .coffee: return 15 * 60
        case .food: return 40 * 60
        case .dessert: return 15 * 60
        case .viewpoint: return 10 * 60
        case .sights: return 20 * 60
        case .bathroom: return 5 * 60
        }
    }

    /// Project rule: bathrooms skip the 4.5 rating / 100 review bar.
    var skipsQualityBar: Bool { self == .bathroom }
}

struct Place: Identifiable, Hashable {
    let id: String
    let name: String
    let address: String
    let category: PlaceCategory
    /// The reason to go, e.g. "the chocolate chip walnut cookie".
    let why: String
    let hours: WeeklyHours
    let location: GeoPoint
    let rating: Double?
    let reviewCount: Int?
    /// Names of the user's Google Maps lists this place is saved in (from Takeout). Empty if not saved.
    var lists: [String] = []

    var isSavedInGoogleMaps: Bool { !lists.isEmpty }

    static let minRating = 4.5
    static let minReviews = 100

    /// "Good place" rule from the project notes: 4.5+ stars and 100+ reviews.
    var passesQualityBar: Bool {
        // Bathrooms skip the bar, and so do places you saved yourself: you've already vouched for them.
        if category.skipsQualityBar || isSavedInGoogleMaps { return true }
        guard let rating, let reviewCount else { return false }
        return rating >= Place.minRating && reviewCount >= Place.minReviews
    }

    var ratingText: String? {
        guard let rating else { return nil }
        let count = reviewCount.map { " (\($0.formatted()))" } ?? ""
        return String(format: "%.1f★", rating) + count
    }

    /// The nudge sentence: "get the chocolate chip walnut cookie at Levain".
    var pitch: String {
        why.isEmpty ? "stop at \(name)" : "get \(why) at \(name)"
    }

    /// The neighborhood, from the ZIP code in the address ("Flatiron", "Williamsburg"),
    /// or the borough or city when the ZIP isn't in the table. nil when the address has neither.
    var neighborhood: String? {
        if let range = address.range(of: #"\b1\d{4}\b"#, options: [.regularExpression, .backwards]),
           let name = Place.neighborhoodByZIP[String(address[range])] {
            return name
        }
        let parts = address.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        return parts.count >= 3 ? parts[parts.count - 2] : nil
    }

    private static let neighborhoodByZIP: [String: String] = [
        // Manhattan
        "10001": "Chelsea", "10002": "Lower East Side", "10003": "East Village", "10004": "Financial District",
        "10005": "Financial District", "10006": "Financial District", "10007": "Tribeca", "10009": "East Village",
        "10010": "Flatiron", "10011": "Chelsea", "10012": "SoHo", "10013": "Tribeca", "10014": "West Village",
        "10016": "Murray Hill", "10017": "Midtown East", "10018": "Garment District", "10019": "Midtown West",
        "10020": "Midtown", "10021": "Upper East Side", "10022": "Midtown East", "10023": "Upper West Side",
        "10024": "Upper West Side", "10025": "Upper West Side", "10026": "Harlem", "10027": "Harlem",
        "10028": "Upper East Side", "10029": "East Harlem", "10030": "Harlem", "10031": "Hamilton Heights",
        "10032": "Washington Heights", "10033": "Washington Heights", "10034": "Inwood", "10035": "East Harlem",
        "10036": "Midtown West", "10037": "Harlem", "10038": "Financial District", "10039": "Harlem",
        "10040": "Washington Heights", "10044": "Roosevelt Island", "10065": "Upper East Side",
        "10069": "Upper West Side", "10075": "Upper East Side", "10128": "Upper East Side",
        "10280": "Battery Park City", "10281": "Battery Park City", "10282": "Battery Park City",
        // Brooklyn
        "11201": "Brooklyn Heights", "11205": "Fort Greene", "11206": "Williamsburg", "11209": "Bay Ridge",
        "11211": "Williamsburg", "11215": "Park Slope", "11216": "Bed-Stuy", "11217": "Boerum Hill",
        "11218": "Kensington", "11220": "Sunset Park", "11221": "Bushwick", "11222": "Greenpoint",
        "11225": "Crown Heights", "11226": "Flatbush", "11231": "Carroll Gardens", "11232": "Sunset Park",
        "11233": "Bed-Stuy", "11237": "Bushwick", "11238": "Prospect Heights", "11249": "Williamsburg",
        // Queens
        "11101": "Long Island City", "11102": "Astoria", "11103": "Astoria", "11104": "Sunnyside",
        "11105": "Astoria", "11106": "Astoria", "11109": "Long Island City", "11354": "Flushing",
        "11355": "Flushing", "11372": "Jackson Heights", "11373": "Elmhurst", "11377": "Woodside",
    ]

    var googleMapsURL: URL? {
        var c = URLComponents(string: "https://www.google.com/maps/search/")!
        c.queryItems = [URLQueryItem(name: "api", value: "1"),
                        URLQueryItem(name: "query", value: "\(name) \(address)")]
        if id.hasPrefix("ChIJ") {
            c.queryItems?.append(URLQueryItem(name: "query_place_id", value: id))
        }
        return c.url
    }
}
