import Foundation
import UserNotifications

/// Local notifications for reminders. Everything stays on the phone; the pending list is rebuilt from the
/// records after every change, so edits, deletes and restores need no special handling.
enum ReminderScheduler {
    /// iOS keeps at most 64 pending notifications per app; the soonest win.
    static let limit = 64

    static func requests(for entries: [RecordEntry], hidesText: Bool, now: Date = Date(),
                         calendar: Calendar = .current) -> [UNNotificationRequest] {
        entries.filter { $0.category == .reminders }
            .compactMap { entry in entry.reminder.next(after: now, calendar: calendar).map { (entry, $0) } }
            .sorted { $0.1 < $1.1 }
            .prefix(limit)
            .map { entry, _ in
                let reminder = entry.reminder
                let content = UNMutableNotificationContent()
                content.title = AppConfig.displayName
                // With the app lock on, the words stay off the lock screen.
                content.body = hidesText ? String(localized: "You have a reminder.") : entry.body
                content.sound = .default
                let parts = calendar.dateComponents(reminder.repeats.components, from: reminder.due ?? now)
                let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: reminder.repeats != .none)
                return UNNotificationRequest(identifier: "reminder.\(entry.id)", content: content, trigger: trigger)
            }
    }

    /// Asks for permission the first time there is something to ring.
    static func sync(_ entries: [RecordEntry], hidesText: Bool) async {
        let center = UNUserNotificationCenter.current()
        let wanted = requests(for: entries, hidesText: hidesText)
        center.removeAllPendingNotificationRequests()
        guard !wanted.isEmpty, (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }
        for request in wanted {
            try? await center.add(request)
        }
    }
}

/// Shows a reminder that comes due while the app is open.
final class ForegroundNotifications: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ForegroundNotifications()

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }
}
