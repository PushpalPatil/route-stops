import Foundation

/// Reads the place database CSV (the same columns as places-v1.csv):
/// name, location, category, why, hours, lat, lng, rating, review_count, google_place_id
enum PlaceCSV {
    enum LoadError: Error { case missingColumns([String]) }

    static func parse(_ text: String) throws -> [Place] {
        let rows = parseRows(text)
        guard let header = rows.first else { return [] }
        let index = Dictionary(header.enumerated().map { ($1.trimmingCharacters(in: .whitespaces), $0) },
                               uniquingKeysWith: { first, _ in first })
        let required = ["name", "category", "lat", "lng"]
        let missing = required.filter { index[$0] == nil }
        guard missing.isEmpty else { throw LoadError.missingColumns(missing) }

        var places: [Place] = []
        var seen = Set<String>()
        for row in rows.dropFirst() {
            func field(_ name: String) -> String {
                guard let i = index[name], i < row.count else { return "" }
                return row[i].trimmingCharacters(in: .whitespaces)
            }
            guard let category = PlaceCategory(csvValue: field("category")),
                  let lat = Double(field("lat")), let lng = Double(field("lng")) else { continue }
            let name = field("name")
            let placeID = field("google_place_id")
            let id = placeID.isEmpty ? "\(name)@\(lat),\(lng)" : placeID
            guard seen.insert(id).inserted else { continue }
            places.append(Place(
                id: id,
                name: name,
                address: field("location"),
                category: category,
                why: field("why"),
                hours: WeeklyHours(field("hours")),
                location: GeoPoint(lat: lat, lng: lng),
                rating: Double(field("rating")),
                reviewCount: Int(field("review_count")),
                lists: field("lists").split(separator: "|").map(String.init)
            ))
        }
        return places
    }

    /// RFC 4180-style parsing: quoted fields, doubled quotes, commas and newlines inside quotes.
    static func parseRows(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var iterator = text.makeIterator()
        var pending: Character? = nil

        func endRow() {
            row.append(field)
            field = ""
            if !(row.count == 1 && row[0].isEmpty) { rows.append(row) }
            row = []
        }

        while let ch = pending ?? iterator.next() {
            pending = nil
            if inQuotes {
                if ch == "\"" {
                    if let next = iterator.next() {
                        if next == "\"" { field.append("\"") } else { inQuotes = false; pending = next }
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(ch)
                }
            } else if ch == "\"" {
                inQuotes = true
            } else if ch == "," {
                row.append(field)
                field = ""
            } else if ch == "\n" || ch == "\r\n" || ch == "\r" {
                endRow()
            } else {
                field.append(ch)
            }
        }
        if !field.isEmpty || !row.isEmpty { endRow() }
        return rows
    }
}
