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
