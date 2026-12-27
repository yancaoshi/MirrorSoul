import Foundation

/// `entries.data` of a reminder (SCHEMA §4): when to nudge, and how often.
struct ReminderData: Codable, Equatable, Sendable {
    enum Repeat: String, Codable, CaseIterable, Identifiable, Sendable {
        case none, daily, weekly, monthly, yearly
        var id: String { rawValue }

        var title: LocalizedStringResource {
            switch self {
            case .none: "Once"
            case .daily: "Every day"
            case .weekly: "Every week"
            case .monthly: "Every month"
            case .yearly: "Every year"
            }
        }

        /// The parts of the date a repeating notification matches on.
        var components: Set<Calendar.Component> {
            switch self {
            case .none: [.year, .month, .day, .hour, .minute]
            case .daily: [.hour, .minute]
            case .weekly: [.weekday, .hour, .minute]
            case .monthly: [.day, .hour, .minute]
            case .yearly: [.month, .day, .hour, .minute]
            }
        }
    }

    /// First time it happens. Nil = none was said; it is listed but never rings.
    var due: Date?
    var repeats: Repeat = .none
    var done = false

    /// The next time it rings after `now`, or nil.
    func next(after now: Date, calendar: Calendar = .current) -> Date? {
        guard !done, let due else { return nil }
        if due > now { return due }
        guard repeats != .none else { return nil }
        return calendar.nextDate(after: now, matching: calendar.dateComponents(repeats.components, from: due),
                                 matchingPolicy: .nextTime)
    }

    var json: String? {
        (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) }
    }

    static func decode(_ json: String?) -> ReminderData? {
        json.flatMap { try? JSONDecoder().decode(ReminderData.self, from: Data($0.utf8)) }
    }

    /// "Dec 27, 9:00 AM · Every month"
    var summary: String {
        guard let due else { return String(localized: "No time set") }
        let time = due.formatted(.dateTime.month().day().weekday().hour().minute())
        return repeats == .none ? time : "\(time) · \(String(localized: repeats.title))"
    }
}

extension RecordEntry {
    var reminder: ReminderData { ReminderData.decode(data) ?? ReminderData() }
}
