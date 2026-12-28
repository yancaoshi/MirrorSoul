import Foundation

/// Built-in categories in Library order: only what is handled differently gets one (PRD C2). What a record is
/// about is said by its tags, and a tag can get a shelf of its own. `rawValue` is the stable key stored in
/// `categories.key` / `entries.category_id` (SCHEMA §3.3b), never renamed without a migration.
enum RecordCategory: String, CaseIterable, Identifiable, Sendable, Codable {
    case journal, ledger, health
    /// Things to do, with or without a time. The key is from when only timed ones existed.
    case todo = "reminders"
    case notes

    var id: String { rawValue }

    /// Unknown or missing keys belong to the journal, so nothing is ever hidden.
    static func from(key: String?) -> RecordCategory {
        guard let key else { return .journal }
        return RecordCategory(rawValue: key) ?? retired[key]?.category ?? .journal
    }

    /// Categories of earlier versions: where their records live now, and the tag that says what they were.
    static let retired: [String: (category: RecordCategory, tag: String)] = [
        "mood": (.health, String(localized: "Mood")), "sleep": (.health, String(localized: "Sleep")),
        "books": (.notes, String(localized: "Books")), "people": (.notes, String(localized: "People")), "ideas": (.notes, String(localized: "Ideas"))
    ]

    /// The name the model uses.
    var promptKey: String { String(describing: self) }
    static func from(promptKey: String?) -> RecordCategory {
        allCases.first { $0.promptKey == promptKey?.lowercased() } ?? from(key: promptKey)
    }

    /// SF Symbol, per the semantic icon table in DesignSystem_Conventions §0.1.
    var symbol: String {
        switch self {
        case .journal: return "book.closed"
        case .ledger: return "creditcard"
        case .health: return "heart"
        case .todo: return "checklist"
        case .notes: return "note.text"
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .journal: return "Journal"
        case .ledger: return "Ledger"
        case .health: return "Health"
        case .todo: return "To-do"
        case .notes: return "Notes"
        }
    }

    /// One-line meaning used in the classifier prompt.
    var classifierHint: String {
        switch self {
        case .journal: return "the user's own life: what happened, how a day went, what they thought about it"
        case .ledger: return "money spent, earned, lent or owed"
        case .health: return "body, symptoms, medicine, exercise, food intake, sleep, and how they feel in a few words"
        case .todo: return "something the user has to do or be reminded of, with or without a time"
        case .notes: return "anything else worth keeping: books, films, music, travel, places, people, ideas, wishes, facts, things seen online"
        }
    }
}
