import Foundation
import UserNotifications

/// Schedules local notifications as the in-app version of the Twilio text nudges.
/// Each window gets its own pick for each of the next 7 days (3 x 7 = 21, under iOS's 64 pending limit).
enum NudgeScheduler {
    static let idPrefix = "nudge."

    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    /// Returns how many nudges were scheduled.
    @discardableResult
    static func scheduleWeek(windows: [NudgeWindow], places: [Place], origin: GeoPoint, mode: TravelMode,
                             saved: Set<String>, categories: Set<PlaceCategory>, now: Date = Date()) async -> Int {
        let center = UNUserNotificationCenter.current()
        await cancelAll()
        let cal = WeeklyHours.calendar
        var recent: [String] = []
        var count = 0
        for dayOffset in 0..<7 {
            guard let day = cal.date(byAdding: .day, value: dayOffset, to: now) else { continue }
            for window in windows {
                guard let fire = cal.date(bySettingHour: window.hour, minute: window.minute, second: 0, of: day),
                      fire > now,
                      let nudge = NudgePicker.pick(places: places, from: origin, at: fire, mode: mode, saved: saved,
                                                   categories: categories, avoiding: Set(recent.suffix(4)))
                else { continue }
                recent.append(nudge.place.id)
                let content = UNMutableNotificationContent()
                content.title = nudge.place.category.title + " nearby"
                content.body = nudge.message
                content.sound = .default
                let parts = cal.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
                let request = UNNotificationRequest(
                    identifier: "\(idPrefix)\(dayOffset).\(window.id)",
                    content: content,
                    trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
                if (try? await center.add(request)) != nil { count += 1 }
            }
        }
        return count
    }

    /// Fires one nudge a few seconds from now, for demos.
    static func sendTest(_ nudge: Nudge, after seconds: TimeInterval = 5) async {
        let content = UNMutableNotificationContent()
        content.title = nudge.place.category.title + " nearby"
        content.body = nudge.message
        content.sound = .default
        let request = UNNotificationRequest(identifier: "\(idPrefix)test.\(UUID().uuidString)", content: content,
                                            trigger: UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false))
        try? await UNUserNotificationCenter.current().add(request)
    }

    static func cancelAll() async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(idPrefix) })
    }

    static func pendingCount() async -> Int {
        await UNUserNotificationCenter.current().pendingNotificationRequests()
            .filter { $0.identifier.hasPrefix(idPrefix) }.count
    }
}
