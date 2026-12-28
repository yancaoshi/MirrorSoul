import Foundation

/// Splits free speech or text into categorized records (PRD B9).
protocol RecordClassifier: Sendable {
    /// Throws, or returns an empty list, when the text could not be classified.
    /// With a `category` every record goes there; the text is still split and read for numbers and dates.
    func classify(_ text: String, into category: RecordCategory?) async throws -> [RecordDraft]
}

enum ClassifierError: Error, Equatable {
    case noJSON
    case noRecords
    case unreadableRecord
}

/// Classifies with the user's own model.
struct LLMRecordClassifier: RecordClassifier {
    var client: ChatCompletionsClient
    /// Current BYOK settings; nil when no model is connected.
    var config: @Sendable () async -> LLMConfig?
    var known = KnownNames()
    /// The moment the note was written; "yesterday" counts from here.
    var now: @Sendable () -> Date = { Date() }

    /// The prompt lives in Resources/Persona/record_prompt.md, where `hosted/prompt-lab` can test it too.
    static func systemPrompt(known: KnownNames = KnownNames(), category: RecordCategory? = nil,
                             now: Date = Date(), bundle: Bundle = .main) -> String {
        let template = bundle.url(forResource: "record_prompt", withExtension: "md", subdirectory: "Persona")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd (EEEE), HH:mm"
        let values = [
            "categories": RecordCategory.allCases.map { "- \($0.promptKey): \($0.classifierHint)" }.joined(separator: "\n"),
            "spends": SpendCategory.allCases.map(\.rawValue).joined(separator: ", "),
            "now": formatter.string(from: now),
            "known": known.promptText,
            "shelves": known.shelvesText,
            "todos": known.todos.promptText,
            "scope": category.map { "- The user wrote this in their \($0.promptKey) list: every record has the category \($0.promptKey), however short the note is.\n" } ?? ""
        ]
        return values.reduce(template) { $0.replacingOccurrences(of: "{{\($1.key)}}", with: $1.value) }
    }

    func classify(_ text: String, into category: RecordCategory? = nil) async throws -> [RecordDraft] {
        guard let config = await config() else { return [] }
        let now = now()
        let prompt = Self.systemPrompt(known: known, category: category, now: now)
        let reply = try await client.complete(
            [LLMMessage(role: "system", content: prompt), LLMMessage(role: "user", content: text)],
            config: config,
            temperature: 0
        )
        return try Self.parse(reply, into: category, todos: known.todos, now: now)
    }

    /// Reads the model's answer, tolerating code fences and text around the JSON.
    /// One unreadable record rejects the whole reply, so the caller keeps the original text.
    static func parse(_ reply: String, into fixed: RecordCategory? = nil, todos: OpenTodos = OpenTodos(), now: Date = Date()) throws -> [RecordDraft] {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end else {
            throw ClassifierError.noJSON
        }
        let json = String(reply[start...end])
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw ClassifierError.noJSON }
        guard let records = object["records"] as? [Any] else { throw ClassifierError.noRecords }
        return try records.map { record in
            if let dict = record as? [String: Any], let change = change(dict, todos: todos, now: now) {
                return RecordDraft(category: .todo, body: change.candidates[0].body, change: change, changedID: change.candidates[0].id)
            }
            guard let dict = record as? [String: Any], let text = trimmed(dict["text"])
            else { throw ClassifierError.unreadableRecord }
            let category = fixed ?? RecordCategory.from(promptKey: dict["category"] as? String)
            let data: String? = switch category {
            case .ledger: ledger(dict, text: text)
            case .todo: reminder(dict, now: now)
            default: measures(dict)
            }
            // A reminder's time is when it rings, not when it was written.
            return RecordDraft(category: category, body: text, data: data,
                               occurredAt: category == .todo ? nil : day(dict["date"], now: now),
                               tags: [.journal, .notes].contains(category) ? Tags.clean(dict["tags"] as? [String] ?? []) : [])
        }
    }

    /// A strange field is left out; it never costs the user the record.
    private static func ledger(_ dict: [String: Any], text: String) -> String? {
        guard let amount = decimal(dict["amount"]), amount > 0 else { return nil }
        let income = (dict["type"] as? String) == "income"
        let spend = (dict["spend"] as? String).flatMap(SpendCategory.init(rawValue:)) ?? LedgerData.parse(text).spend
        return LedgerData(amount: amount, income: income, spend: income ? .other : spend, account: trimmed(dict["account"])).json
    }

    private static func measures(_ dict: [String: Any]) -> String? {
        let measures = (dict["measures"] as? [[String: Any]] ?? []).compactMap { item -> Measure? in
            guard var name = trimmed(item["name"]), name.count <= 60 else { return nil }
            name = name.prefix(1).uppercased() + name.dropFirst()
            if let value = decimal(item["value"]) {
                return Measure(name: name, value: value, unit: trimmed(item["unit"]), kind: (item["kind"] as? String) == "sum" ? .sum : .level)
            }
            guard let text = trimmed(item["text"]), text.count <= 40 else { return nil }
            return Measure(name: name, text: text, kind: .label)
        }
        return measures.isEmpty ? nil : RecordData(measures: measures).json
    }

    /// Something about to-dos that exist. Without a known number it is no change.
    private static func change(_ dict: [String: Any], todos: OpenTodos, now: Date) -> TodoChange? {
        guard let kind = (dict["change"] as? String).flatMap(TodoChange.Kind.init(rawValue:)) else { return nil }
        let numbers = dict["todo"] as? [Int] ?? (dict["todo"] as? Int).map { [$0] } ?? []
        let candidates = numbers.compactMap(todos.at)
        guard !candidates.isEmpty else { return nil }
        var change = TodoChange(kind: kind, candidates: candidates)
        guard kind == .edit else { return change }
        let remind = dict["remind"] as? [String: Any]
        change.repeats = (remind?["repeat"] as? String).flatMap(ReminderData.Repeat.init(rawValue:))
        change.alarm = remind?["alarm"] as? Bool
        change.text = trimmed(dict["text"])
        let repeats = change.repeats ?? candidates[0].reminder.repeats
        change.due = reminder(["remind": ["at": remind?["at"] ?? "", "repeat": repeats.rawValue]], now: now)
            .flatMap(ReminderData.decode)?.due
        return change
    }

    /// A time that can't be read, or a one-off in the past, is left empty for the user to set: never guessed.
    private static func reminder(_ dict: [String: Any], now: Date) -> String? {
        let remind = dict["remind"] as? [String: Any]
        var result = ReminderData(repeats: (remind?["repeat"] as? String).flatMap(ReminderData.Repeat.init(rawValue:)) ?? .none,
                                  alarm: remind?["alarm"] as? Bool ?? false)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        formatter.isLenient = false
        if let text = remind?["at"] as? String, let due = formatter.date(from: text), due > now || result.repeats != .none {
            result.due = due
        }
        return result.json
    }

    /// Another, earlier day at the current time of day. Today, the future and nonsense all mean "now".
    static func day(_ value: Any?, now: Date, calendar: Calendar = .current) -> Date? {
        guard let parts = (value as? String)?.prefix(10).split(separator: "-").compactMap({ Int($0) }), parts.count == 3 else { return nil }
        var wanted = DateComponents(year: parts[0], month: parts[1], day: parts[2])
        guard parts[0] > 1900, wanted.isValidDate(in: calendar) else { return nil }
        let time = calendar.dateComponents([.hour, .minute, .second], from: now)
        (wanted.hour, wanted.minute, wanted.second) = (time.hour, time.minute, time.second)
        guard let date = calendar.date(from: wanted), date < now, !calendar.isDate(date, inSameDayAs: now) else { return nil }
        return date
    }

    private static func decimal(_ value: Any?) -> Decimal? {
        guard let number = value as? NSNumber, number.doubleValue.isFinite else { return nil }
        return Decimal(string: number.stringValue, locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func trimmed(_ value: Any?) -> String? {
        let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return text?.isEmpty == false ? text : nil
    }
}
