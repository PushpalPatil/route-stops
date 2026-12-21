import SwiftUI
import UniformTypeIdentifiers

extension PlaceCategory {
    var color: Color {
        switch self {
        case .coffee: return .brown
        case .food: return .orange
        case .dessert: return .pink
        case .viewpoint: return .yellow
        case .sights: return .green
        case .bathroom: return .blue
        }
    }
}

extension UTType {
    static let gpxRoute = UTType(filenameExtension: "gpx") ?? .xml
    static let kmlDocument = UTType(filenameExtension: "kml") ?? .xml
}

extension Date {
    var shortTime: String { formatted(date: .omitted, time: .shortened) }
}

/// Numbered pin for a chosen stop.
struct StopBadge: View {
    let number: Int
    let category: PlaceCategory

    var body: some View {
        Text("\(number)")
            .font(.caption.bold())
            .foregroundStyle(.white)
            .frame(width: 26, height: 26)
            .background(category.color, in: Circle())
            .overlay(Circle().stroke(.white, lineWidth: 2))
            .shadow(radius: 2)
    }
}

struct CategoryIcon: View {
    let category: PlaceCategory
    var size: CGFloat = 30

    var body: some View {
        Image(systemName: category.symbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(category.color.gradient, in: RoundedRectangle(cornerRadius: size * 0.3))
    }
}

/// "Open at 9:14 AM" / "Closed at 9:14 AM" / "Hours unknown".
struct OpenBadge: View {
    let isOpen: Bool?
    let time: Date

    var body: some View {
        let (text, color): (String, Color) = {
            switch isOpen {
            case .some(true): return ("Open at \(time.shortTime)", .green)
            case .some(false): return ("Closed at \(time.shortTime)", .red)
            case .none: return ("Hours unknown", .secondary)
            }
        }()
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.12), in: Capsule())
    }
}

/// The route's stops as a .kml file, for importing into Google My Maps.
struct KMLFile: Transferable {
    let name: String
    let kml: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .kmlDocument) { file in
            let safeName = file.name.replacingOccurrences(of: "/", with: "-")
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent(safeName)
                .appendingPathExtension("kml")
            try file.kml.write(to: url, atomically: true, encoding: .utf8)
            return SentTransferredFile(url)
        }
    }
}
