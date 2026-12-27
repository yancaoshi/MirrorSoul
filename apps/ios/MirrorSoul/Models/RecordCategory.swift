import Foundation

/// Built-in record categories in Library order. `rawValue` is the stable key
/// stored in `categories.key` / `entries.category_id` (SCHEMA §3.3b) — never rename without a migration.
enum RecordCategory: String, CaseIterable, Identifiable, Sendable, Codable {
    case journal, ledger, mood, books, sleep, health, people, ideas, reminders

    var id: String { rawValue }

    /// Unknown or missing keys belong to the journal, so nothing is ever hidden.
    static func from(key: String?) -> RecordCategory {
        guard let key, let value = RecordCategory(rawValue: key) else { return .journal }
        return value
    }

    /// SF Symbol, per the semantic icon table in DesignSystem_Conventions §0.1.
    var symbol: String {
        switch self {
        case .journal: return "book.closed"
        case .ledger: return "creditcard"
        case .mood: return "face.smiling"
        case .books: return "books.vertical"
        case .sleep: return "moon"
        case .health: return "heart"
        case .people: return "person.2"
        case .ideas: return "lightbulb"
        case .reminders: return "bell"
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .journal: return "Journal"
        case .ledger: return "Ledger"
        case .mood: return "Mood"
        case .books: return "Books"
        case .sleep: return "Sleep"
        case .health: return "Health"
        case .people: return "People"
        case .ideas: return "Ideas"
        case .reminders: return "Reminders"
        }
    }

    /// One-line meaning used in the classifier prompt.
    var classifierHint: String {
        switch self {
        case .journal: return "diary, events, reflections, and anything that fits nowhere else"
        case .ledger: return "money spent, earned, lent or owed"
        case .mood: return "how the user feels"
        case .books: return "books, reading"
        case .sleep: return "sleep, naps, bedtime, dreams"
        case .health: return "body, symptoms, medicine, exercise, food intake"
        case .people: return "facts about other people, such as birthdays or preferences"
        case .ideas: return "ideas, plans, inspirations"
        case .reminders: return "something to be reminded of at a coming time, once or repeating"
        }
    }
}
