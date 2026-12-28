import Foundation

/// "Move the 6:50 alarm to 7", "the rent is paid", "forget the dentist": something said about a to-do that is
/// already there (PRD C10). Shown on the review sheet like any record; nothing happens until it is saved.
struct TodoChange: Hashable, Sendable {
    enum Kind: String, Sendable { case edit, done, cancel }

    var kind: Kind
    /// The ones it could be about, likeliest first. With more than one, the sheet lets the user pick.
    var candidates: [RecordEntry]
    var due: Date?
    var repeats: ReminderData.Repeat?
    var alarm: Bool?
    var text: String?

    /// `entry` as it will be once saved, carrying the change along.
    func applied(to entry: RecordEntry, now: Date = Date()) -> RecordEntry {
        var result = entry
        var reminder = entry.reminder
        switch kind {
        case .cancel: break
        case .done: reminder.tick(now: now)
        case .edit:
            if let due { reminder.due = Self.moved(due, from: candidates.first?.reminder.due, to: entry.id == candidates.first?.id ? nil : reminder.due) }
            if let repeats { reminder.repeats = repeats }
            if let alarm { reminder.alarm = alarm }
            if let text { result.body = text }
        }
        result.data = reminder.json
        result.change = self
        return result
    }

    /// The new time was worked out for the likeliest one. For another, a new time of day keeps that one's day,
    /// and a new day keeps its time.
    private static func moved(_ due: Date, from first: Date?, to other: Date?, calendar: Calendar = .current) -> Date {
        guard let first, let other else { return due }
        let sameDay = calendar.isDate(due, inSameDayAs: first)
        let sameTime = calendar.dateComponents([.hour, .minute], from: due) == calendar.dateComponents([.hour, .minute], from: first)
        guard sameDay || sameTime else { return due }
        var parts = calendar.dateComponents([.year, .month, .day], from: sameDay ? other : due)
        let time = calendar.dateComponents([.hour, .minute], from: sameDay ? due : other)
        (parts.hour, parts.minute) = (time.hour, time.minute)
        return calendar.date(from: parts) ?? due
    }

    /// How the one it changes looks now.
    func before(_ entry: RecordEntry) -> RecordEntry? { candidates.first { $0.id == entry.id } }
}

/// The to-dos a request can be about: open ones, soonest first, numbered for the model.
struct OpenTodos: Equatable, Sendable {
    static let limit = 40
    var entries: [RecordEntry] = []

    init(_ all: [RecordEntry] = [], now: Date = Date()) {
        entries = Array(all.filter { $0.category == .todo && !$0.reminder.done }
            .sorted { ($0.reminder.shownDate(now: now) ?? .distantFuture) < ($1.reminder.shownDate(now: now) ?? .distantFuture) }
            .prefix(Self.limit))
    }

    func at(_ number: Int) -> RecordEntry? { entries.indices.contains(number - 1) ? entries[number - 1] : nil }

    var promptText: String {
        guard !entries.isEmpty else { return "" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        let lines = entries.enumerated().map { index, entry -> String in
            let data = entry.reminder
            var facts = [data.shownDate().map(formatter.string) ?? "no time"]
            if data.repeats != .none { facts.append(data.repeats.rawValue) }
            if data.alarm { facts.append("alarm") }
            return "\(index + 1). \(entry.body.prefix(80).replacingOccurrences(of: "\n", with: " ")) | \(facts.joined(separator: ", "))"
        }
        return "\nTheir open to-dos, by number:\n" + lines.joined(separator: "\n") + "\n"
    }
}
