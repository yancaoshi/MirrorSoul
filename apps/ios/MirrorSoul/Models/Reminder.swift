import Foundation

/// `entries.data` of a to-do (SCHEMA §4): when it is due, how often, and how it rings. Without a time it just waits.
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

    /// The time still to come, or missed and not ticked yet. Nil = any time; it never rings.
    var due: Date?
    var repeats: Repeat = .none
    var done = false
    /// Rings like an alarm clock, through silent mode, instead of a notification.
    var alarm = false

    init(due: Date? = nil, repeats: Repeat = .none, done: Bool = false, alarm: Bool = false) {
        (self.due, self.repeats, self.done, self.alarm) = (due, repeats, done, alarm)
    }

    /// Fields added later are missing in older records.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        due = try values.decodeIfPresent(Date.self, forKey: .due)
        repeats = (try? values.decodeIfPresent(Repeat.self, forKey: .repeats)) ?? .none
        done = try values.decodeIfPresent(Bool.self, forKey: .done) ?? false
        alarm = try values.decodeIfPresent(Bool.self, forKey: .alarm) ?? false
    }

    /// Ticking: a one-off is done (or not after all), a repeating one moves to its next time.
    mutating func tick(now: Date = Date(), calendar: Calendar = .current) {
        guard repeats != .none, let due else { done.toggle(); return }
        self.due = calendar.nextDate(after: max(now, due), matching: calendar.dateComponents(repeats.components, from: due),
                                     matchingPolicy: .nextTime) ?? due
    }

    /// The next `count` times after `now`.
    func times(after now: Date, count: Int, calendar: Calendar = .current) -> [Date] {
        guard var time = next(after: now, calendar: calendar) else { return [] }
        var result = [time]
        while repeats != .none, result.count < count, let due,
              let following = calendar.nextDate(after: time, matching: calendar.dateComponents(repeats.components, from: due), matchingPolicy: .nextTime) {
            result.append(following)
            time = following
        }
        return result
    }

    /// The next time it rings after `now`, or nil.
    func next(after now: Date, calendar: Calendar = .current) -> Date? {
        guard !done, let due else { return nil }
        if due > now { return due }
        guard repeats != .none else { return nil }
        return calendar.nextDate(after: now, matching: calendar.dateComponents(repeats.components, from: due),
                                 matchingPolicy: .nextTime)
    }

    /// The time to show: a repeating one that was missed for weeks shows its latest time, not the first.
    func shownDate(now: Date = Date(), calendar: Calendar = .current) -> Date? {
        guard let due, repeats != .none, due <= now else { return due }
        return calendar.nextDate(after: now, matching: calendar.dateComponents(repeats.components, from: due),
                                 matchingPolicy: .nextTime, direction: .backward).map { max($0, due) } ?? due
    }

    var json: String? {
        (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) }
    }

    static func decode(_ json: String?) -> ReminderData? {
        json.flatMap { try? JSONDecoder().decode(ReminderData.self, from: Data($0.utf8)) }
    }

    /// "Dec 27, 9:00 AM · Every month"
    var summary: String {
        guard let due = shownDate() else { return String(localized: "Any time") }
        let time = due.formatted(.dateTime.month().day().weekday().hour().minute())
        return repeats == .none ? time : "\(time) · \(String(localized: repeats.title))"
    }
}

extension RecordEntry {
    var reminder: ReminderData { ReminderData.decode(data) ?? ReminderData() }
}
