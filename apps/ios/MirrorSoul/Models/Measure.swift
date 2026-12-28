import Foundation

/// One thing worth following over time: a number (weight, distance run) or a word for a state (a mild headache,
/// medicine taken). The name comes from the user's own words, so new kinds of data need no new code (PRD C4).
struct Measure: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        /// Adds up over days: distance, pages, minutes of exercise.
        case sum
        /// A state that goes up and down: weight, blood pressure, hours slept.
        case level
        /// A word, not a number: "mild", "negative", "yes".
        case label
    }

    var name: String
    /// Set for `sum` and `level`.
    var value: Decimal?
    /// Set for `label`.
    var text: String?
    var unit: String?
    var kind: Kind

    /// "68.5 kg" or "mild"
    var valueText: String { value.map { [$0.money, unit].compactMap { $0 }.joined(separator: " ") } ?? text ?? "" }
}

/// `entries.data` for every category except the ledger (SCHEMA §4). An empty list means
/// "read already, nothing to follow in it".
struct RecordData: Codable, Equatable, Sendable {
    var measures: [Measure] = []

    var json: String? {
        (try? JSONEncoder().encode(self)).map { String(decoding: $0, as: UTF8.self) }
    }

    static func decode(_ json: String?) -> RecordData? {
        json.flatMap { try? JSONDecoder().decode(RecordData.self, from: Data($0.utf8)) }
    }
}

extension RecordEntry {
    var measures: [Measure] {
        category == .ledger ? [] : RecordData.decode(data)?.measures ?? []
    }

    /// Saved before numbers were read, and its words seem to hold one.
    var mayHoldUnreadNumbers: Bool {
        data == nil && Self.numberPattern.firstMatch(in: body, range: NSRange(body.startIndex..., in: body)) != nil
    }

    /// Digits, or a spelled-out number followed by a unit ("seven and a half hours").
    private static let numberPattern = try! NSRegularExpression(
        pattern: #"\d|\b(?:one|two|three|four|five|six|seven|eight|nine|ten|twenty|thirty|forty|fifty|half)\b[\w\s-]{0,16}\b(?:hours?|minutes?|miles?|kilometers?|km|pages?|pounds?|kilos?|dollars|bucks)\b"#,
        options: .caseInsensitive)

    /// What was read from the words, in one line: "35 · Food · Visa" or "Weight 68.5 kg".
    var facts: String {
        if category == .todo { return reminder.due == nil ? "" : reminder.summary }
        if category == .ledger {
            let data = ledger
            guard data.amount != nil else { return "" }
            return [data.amountText,
                    data.income ? String(localized: "Income") : String(localized: data.spend.title),
                    data.account].compactMap { $0 }.joined(separator: " · ")
        }
        return measures.map { "\($0.name) \($0.valueText)" }.joined(separator: " · ")
    }
}

/// Names already used, so the model writes "Visa" again instead of "my Visa card".
struct KnownNames: Equatable, Sendable {
    var accounts: [String] = []
    var measures: [String] = []
    var tags: [String] = []
    /// Tags the user gave a shelf of their own.
    var shelved: [String] = []
    /// To-dos the user may want to change by saying so.
    var todos = OpenTodos()

    /// Most used first, a short list: it goes into every request.
    init(entries: [RecordEntry] = [], catalog: MeasureCatalog = MeasureCatalog(), shelves: [Shelf] = [], limit: Int = 30) {
        func ranked(_ names: [String]) -> [String] {
            let counts = names.reduce(into: [:]) { $0[$1, default: 0] += 1 }
            return counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(limit).map(\.key)
        }
        todos = OpenTodos(entries)
        shelved = Array(Set(shelves.flatMap(\.tags))).sorted()
        tags = shelved + Tags.counted(entries).prefix(limit).map(\.tag).filter { !Tags.contains(shelved, $0) }
        accounts = ranked(entries.filter { $0.category == .ledger && $0.data != nil }.compactMap(\.ledger.account))
        measures = ranked(entries.flatMap(\.measures).map { measure in
            let name = catalog.resolve(measure.name)
            return measure.unit.map { "\(name) (\($0))" } ?? name
        })
    }

    var shelvesText: String {
        shelved.isEmpty ? "" : "- The user keeps these tags on shelves of their own; use one whenever a record belongs there: \(shelved.joined(separator: ", ")).\n"
    }

    var promptText: String {
        var lines: [String] = []
        if !accounts.isEmpty { lines.append("- accounts: " + accounts.joined(separator: ", ")) }
        if !tags.isEmpty { lines.append("- tags: " + tags.joined(separator: ", ")) }
        if !measures.isEmpty { lines.append("- measures: " + measures.joined(separator: ", ")) }
        guard !lines.isEmpty else { return "" }
        return "\nNames already in use. Reuse one exactly when it means the same thing:\n" + lines.joined(separator: "\n") + "\n"
    }
}
