import SwiftUI
import UniformTypeIdentifiers

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

/// Colors from the "Fan into ride" design. Green is the route and "add/go", yellow is you and time,
/// ink is riding. Category colors stay on icons and pins.
enum Palette {
    static let ink = Color(hex: 0x10201A)
    static let paper = Color(hex: 0xF4F7F5)
    static let green = Color(hex: 0x00704A)
    static let yellow = Color(hex: 0xFFC627)
    static let muted = Color(hex: 0x4C5C55)
    static let line = Color(hex: 0xD5DEDA)
    static let darkButton = Color(hex: 0x2C4338)
    static let emptyLine = Color(hex: 0x3A5548)
    static let onInk = Color(hex: 0xC3D2CA)
    static let ridden = Color(hex: 0x806A2A)
}

extension PlaceCategory {
    var color: Color {
        switch self {
        case .coffee: return Color(hex: 0x7A4526)
        case .food: return Color(hex: 0xC2410C)
        case .dessert: return Color(hex: 0xBE185D)
        case .viewpoint: return Color(hex: 0x0E7490)
        case .sights: return Color(hex: 0x6D28D9)
        case .bathroom: return Color(hex: 0x1E40AF)
        }
    }

    /// Fits the fan buttons and the filter row.
    var shortTitle: String { self == .bathroom ? "WC" : title }
}

extension UTType {
    static let gpxRoute = UTType(filenameExtension: "gpx") ?? .xml
    static let kmlDocument = UTType(filenameExtension: "kml") ?? .xml
}

extension Date {
    var shortTime: String { formatted(date: .omitted, time: .shortened) }

    /// "5:02" and "PM", split for the big ride numbers (no leading zero).
    var clockParts: (time: String, amPM: String) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "h:mm"
        let time = formatter.string(from: self)
        formatter.dateFormat = "a"
        return (time, formatter.string(from: self))
    }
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
