import Foundation

/// Opening hours in the CSV format the project uses:
/// "Mon-Fri 07:00-18:00; Sat-Sun 08:00-17:00", "Mon 08:00-20:00", "Open 24 hours".
/// A closing time at or before the opening time runs past midnight ("06:00-01:00").
struct WeeklyHours: Hashable {
    /// Open intervals in minutes since Monday 00:00. `end` may run past the end of the week.
    private(set) var intervals: [Range<Int>] = []
    private(set) var isAlwaysOpen = false
    let text: String

    static let minutesPerDay = 24 * 60
    static let minutesPerWeek = 7 * minutesPerDay
    private static let dayNames = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]

    /// New York time, since every place in the prototype is in NYC.
    static let calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York") ?? .current
        return cal
    }()

    var isKnown: Bool { isAlwaysOpen || !intervals.isEmpty }

    init(_ text: String) {
        self.text = text.trimmingCharacters(in: .whitespaces)
        let lower = self.text.lowercased()
        if lower.contains("24 hours") {
            isAlwaysOpen = true
            return
        }
        for chunk in lower.split(separator: ";") {
            let parts = chunk.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count == 2, let days = Self.parseDays(String(parts[0])),
                  let times = Self.parseTimes(String(parts[1])) else { continue }
            let (open, close) = times
            for day in days {
                let start = day * Self.minutesPerDay + open
                var end = day * Self.minutesPerDay + close
                if close <= open { end += Self.minutesPerDay }
                intervals.append(start..<end)
            }
        }
    }

    /// Returns true/false, or nil when the hours are unknown.
    func isOpen(at date: Date) -> Bool? {
        if isAlwaysOpen { return true }
        guard !intervals.isEmpty else { return nil }
        let m = Self.minuteOfWeek(date)
        return intervals.contains { $0.contains(m) || $0.contains(m + Self.minutesPerWeek) }
    }

    static func minuteOfWeek(_ date: Date) -> Int {
        let c = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        // Calendar weekday: 1 = Sunday ... 7 = Saturday. Shift to 0 = Monday.
        let day = ((c.weekday ?? 2) + 5) % 7
        return day * minutesPerDay + (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    /// "mon-fri" -> [0,1,2,3,4], "sun" -> [6], "fri-mon" wraps -> [4,5,6,0].
    private static func parseDays(_ s: String) -> [Int]? {
        let ends = s.split(separator: "-").map { String($0.prefix(3)) }
        guard let first = ends.first, let a = dayNames.firstIndex(of: first) else { return nil }
        guard ends.count == 2 else { return ends.count == 1 ? [a] : nil }
        guard let b = dayNames.firstIndex(of: ends[1]) else { return nil }
        var days = [a]
        var d = a
        while d != b {
            d = (d + 1) % 7
            days.append(d)
        }
        return days
    }

    /// "07:00-18:00" -> (420, 1080). "24:00" means midnight at the end of the day.
    private static func parseTimes(_ s: String) -> (Int, Int)? {
        let ends = s.split(separator: "-")
        guard ends.count == 2, let open = minutes(ends[0]), var close = minutes(ends[1]) else { return nil }
        if close == 0 { close = minutesPerDay }
        return (open, close)
    }

    private static func minutes(_ s: Substring) -> Int? {
        let hm = s.split(separator: ":")
        guard hm.count == 2, let h = Int(hm[0]), let m = Int(hm[1]) else { return nil }
        return h * 60 + m
    }
}
