import Foundation
import UserNotifications

/// When a to-do rings: by a rule the system repeats by itself, or at fixed times set in advance.
enum Ring: Equatable, Sendable {
    case repeating(ReminderData.Repeat, from: Date)
    case fixed([Date])

    /// How far ahead fixed times are set. Opening the app sets the following ones.
    static let ahead = 12

    static func of(_ data: ReminderData, now: Date, calendar: Calendar = .current) -> Ring? {
        guard let next = data.next(after: now, calendar: calendar), let due = data.due else { return nil }
        guard data.repeats != .none else { return .fixed([next]) }
        // The system's own repeating starts at the next match. Ticked early, that one must stay silent.
        let natural = calendar.nextDate(after: now, matching: calendar.dateComponents(data.repeats.components, from: due), matchingPolicy: .nextTime)
        if let natural, next > natural { return .fixed(data.times(after: now, count: ahead, calendar: calendar)) }
        return .repeating(data.repeats, from: due)
    }
}

/// Local notifications for to-dos. Everything stays on the phone; the pending list is rebuilt from the
/// records after every change, so edits, deletes and restores need no special handling.
enum ReminderScheduler {
    /// iOS keeps at most 64 pending notifications per app; the soonest win.
    static let limit = 64

    /// `alarms`: records that already ring as an alarm.
    static func requests(for entries: [RecordEntry], hidesText: Bool, alarms: Set<String> = [], now: Date = Date(),
                         calendar: Calendar = .current) -> [UNNotificationRequest] {
        var wanted: [(date: Date, request: UNNotificationRequest)] = []
        for entry in entries where entry.category == .todo && !alarms.contains(entry.id) {
            let reminder = entry.reminder
            guard let next = reminder.next(after: now, calendar: calendar),
                  let ring = Ring.of(reminder, now: now, calendar: calendar) else { continue }
            let content = UNMutableNotificationContent()
            content.title = AppConfig.displayName
            content.body = words(entry, hidesText: hidesText)
            content.sound = .default
            func add(_ date: Date, _ parts: DateComponents, repeats: Bool, _ suffix: String) {
                let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: repeats)
                wanted.append((date, UNNotificationRequest(identifier: "reminder.\(entry.id)\(suffix)", content: content, trigger: trigger)))
            }
            switch ring {
            case .repeating(let rule, let start):
                add(next, calendar.dateComponents(rule.components, from: start), repeats: true, "")
            case .fixed(let dates):
                for (index, date) in dates.enumerated() {
                    add(date, calendar.dateComponents(ReminderData.Repeat.none.components, from: date), repeats: false, ".\(index)")
                }
            }
        }
        return wanted.sorted { $0.date < $1.date }.prefix(limit).map(\.request)
    }

    /// With the app lock on, the words stay off the lock screen.
    static func words(_ entry: RecordEntry, hidesText: Bool) -> String {
        hidesText ? String(localized: "You have something to do.") : entry.body
    }

    /// Asks for permission the first time there is something to ring.
    static func sync(_ entries: [RecordEntry], hidesText: Bool) async {
        let center = UNUserNotificationCenter.current()
        let alarms = await AlarmScheduler.sync(entries, hidesText: hidesText)
        let wanted = requests(for: entries, hidesText: hidesText, alarms: alarms)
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
