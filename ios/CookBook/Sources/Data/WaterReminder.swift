import Foundation
import UserNotifications

/// A quiet note to drink some water. Off until the person turns it on, and planned on this phone only.
@MainActor enum WaterReminder {
    private static let key = "remindsWater", prefix = "water-"
    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    /// Returns whether it is on afterwards. Apple asks the person first, and they may say no.
    static func turn(on: Bool, log: SavedLog) async -> Bool {
        let allowed = on ? (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])) ?? false : false
        UserDefaults.standard.set(allowed, forKey: key)
        await plan(for: log)
        return allowed
    }

    /// Replaces what was planned. Logging a drink moves the next note later.
    static func plan(for log: SavedLog) async {
        let center = UNUserNotificationCenter.current()
        let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: old)
        guard isOn else { return }
        let drinks = log.entries.compactMap(\.drink).filter(\.countsAsWater)
        let today = DayTotals(day: .today, entries: log.entries.filter { $0.day == .today })
        let isGoalMet = log.goals.values.waterMilliliters.map { today.waterMilliliters >= $0 } ?? false
        for time in times(now: .now, lastDrink: drinks.compactMap(\.loggedAt).max(), isGoalMet: isGoalMet) {
            let content = UNMutableNotificationContent()
            content.title = "Time for some water?"
            content.body = "Tap to add a glass."
            content.interruptionLevel = .passive
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: time)
            try? await center.add(UNNotificationRequest(identifier: prefix + time.ISO8601Format(), content: content, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
        }
    }

    /// 10, 1, 4 and 7 o'clock for three days, leaving out any within two hours of the last drink and the rest of a day whose goal is met.
    nonisolated static func times(now: Date, lastDrink: Date?, isGoalMet: Bool, calendar: Calendar = .current) -> [Date] {
        let quietUntil = max(now, lastDrink?.addingTimeInterval(2 * 3600) ?? now)
        return ((isGoalMet ? 1 : 0)..<3).flatMap { ago in [10, 13, 16, 19].compactMap { hour in
            calendar.date(byAdding: .day, value: ago, to: now).flatMap { calendar.date(bySettingHour: hour, minute: 0, second: 0, of: $0) }
        } }.filter { $0 > quietUntil }
    }
}
