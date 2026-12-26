import Foundation

/// Where a record came from (SCHEMA §3.4 `source`).
enum EntrySource: String, Sendable, Codable {
    case manual
    case chat
    case voice
    case categoryInput = "category_input"
}

/// A saved record of any category.
struct RecordEntry: Identifiable, Hashable, Sendable {
    var id: String
    var category: RecordCategory
    var title: String?
    var body: String
    /// Columns for categories that have them (ledger), as JSON.
    var data: String? = nil
    var occurredAt: Date
    var tzOffsetMinutes: Int
    var source: EntrySource
    var sourceMessageID: String?
    var captureID: String?
    var createdAt: Date
    var updatedAt: Date

    /// First line of the body, used as a title when none is stored.
    var displayTitle: String {
        if let title, !title.isEmpty { return title }
        let firstLine = body.split(whereSeparator: \.isNewline).first.map(String.init) ?? body
        return firstLine
    }
}

/// A record that is not saved yet.
struct RecordDraft: Hashable, Sendable {
    var category: RecordCategory
    var body: String
    var data: String? = nil
}
