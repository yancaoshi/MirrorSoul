import AlarmKit
import CryptoKit
import SwiftUI

/// To-dos that ring like the Clock app's alarms: through silent mode and Focus, until stopped (PRD C10).
enum AlarmScheduler {
    struct Plan: Equatable {
        /// Made from what it holds, so an unchanged alarm is left alone and a changed one becomes a new one.
        var id: UUID
        var entryID: String
        var title: String
        var schedule: Alarm.Schedule
    }

    private struct Metadata: AlarmMetadata {}

    static func plans(for entries: [RecordEntry], hidesText: Bool, now: Date = Date(), calendar: Calendar = .current) -> [Plan] {
        entries.filter { $0.category == .todo && $0.reminder.alarm }.flatMap { entry -> [Plan] in
            let data = entry.reminder
            guard let ring = Ring.of(data, now: now, calendar: calendar) else { return [] }
            let title = ReminderScheduler.words(entry, hidesText: hidesText)
            return schedules(ring, data, now: now, calendar: calendar).map { schedule, key in
                Plan(id: stableID("\(entry.id)|\(title)|\(key)"), entryID: entry.id, title: title, schedule: schedule)
            }
        }
    }

    /// The system repeats alarms by weekday only; monthly and yearly ones are set some way ahead.
    private static func schedules(_ ring: Ring, _ data: ReminderData, now: Date, calendar: Calendar) -> [(Alarm.Schedule, String)] {
        func fixed(_ dates: [Date]) -> [(Alarm.Schedule, String)] { dates.map { (.fixed($0), "\(Int($0.timeIntervalSince1970))") } }
        switch ring {
        case .fixed(let dates): return fixed(dates)
        case .repeating(let rule, let start):
            let parts = calendar.dateComponents([.hour, .minute, .weekday], from: start)
            let week: [Locale.Weekday] = [.sunday, .monday, .tuesday, .wednesday, .thursday, .friday, .saturday]
            let days: [Locale.Weekday]
            switch rule {
            case .daily: days = week
            case .weekly: days = [week[(parts.weekday ?? 1) - 1]]
            default: return fixed(data.times(after: now, count: rule == .yearly ? 2 : 6, calendar: calendar))
            }
            let (hour, minute) = (parts.hour ?? 0, parts.minute ?? 0)
            return [(.relative(.init(time: .init(hour: hour, minute: minute), repeats: .weekly(days))), "\(rule.rawValue)-\(days.map(\.rawValue).joined())-\(hour)-\(minute)")]
        }
    }

    private static func stableID(_ text: String) -> UUID {
        let bytes = Array(SHA256.hash(data: Data(text.utf8)).prefix(16))
        return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }

    /// Whether the user refused alarms; they then arrive as notifications.
    static var isDenied: Bool { AlarmManager.shared.authorizationState == .denied }

    /// Sets what is wanted, removes what isn't, and returns the records whose alarms are all set.
    /// The rest is left to a notification, so nothing is silently missed.
    static func sync(_ entries: [RecordEntry], hidesText: Bool) async -> Set<String> {
        let manager = AlarmManager.shared
        let wanted = plans(for: entries, hidesText: hidesText)
        let existing = (try? manager.alarms) ?? []
        let wantedIDs = Set(wanted.map(\.id))
        // One that is ringing right now is the user's to stop.
        for alarm in existing where !wantedIDs.contains(alarm.id) && alarm.state != .alerting { try? manager.cancel(id: alarm.id) }
        guard !wanted.isEmpty, (try? await manager.requestAuthorization()) == .authorized else { return [] }
        let present = Set(existing.map(\.id))
        var failed: Set<String> = []
        for plan in wanted where !present.contains(plan.id) {
            do {
                _ = try await manager.schedule(id: plan.id, configuration: .alarm(schedule: plan.schedule, attributes: attributes(plan.title)))
            } catch {
                failed.insert(plan.entryID)
            }
        }
        return Set(wanted.map(\.entryID)).subtracting(failed)
    }

    private static func attributes(_ title: String) -> AlarmAttributes<Metadata> {
        let title = LocalizedStringResource(stringLiteral: title)
        let alert: AlarmPresentation.Alert
        if #available(iOS 26.1, *) {
            alert = .init(title: title)
        } else {
            alert = .init(title: title, stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.fill"))
        }
        return AlarmAttributes(presentation: AlarmPresentation(alert: alert), metadata: Metadata(), tintColor: RecordCategory.todo.tint)
    }
}
