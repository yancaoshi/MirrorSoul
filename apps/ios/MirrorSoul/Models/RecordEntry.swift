import Foundation

/// Where a record came from (SCHEMA §3.4 `source`).
enum EntrySource: String, Sendable, Codable {
    case manual
    case chat
    case voice
    case categoryInput = "category_input"
    /// From another app's export.
    case imported
}

/// A saved record of any category.
struct RecordEntry: Identifiable, Hashable, Sendable {
    var id: String
    var category: RecordCategory
    var title: String?
    var body: String
    /// What was read from the words, as JSON: `LedgerData` for the ledger, `RecordData` for the rest.
    var data: String? = nil
    var occurredAt: Date
    var tzOffsetMinutes: Int
    var source: EntrySource
    var sourceMessageID: String?
    var captureID: String?
    var createdAt: Date
    var updatedAt: Date
    /// What it is about, in the user's language: "Music", "Work".
    var tags: [String] = []
    /// Only while being checked: what was said about this existing to-do. Never stored.
    var change: TodoChange? = nil

    /// First line of the body, used as a title when none is stored.
    var displayTitle: String {
        if let title, !title.isEmpty { return title }
        let firstLine = body.split(whereSeparator: \.isNewline).first.map(String.init) ?? body
        return firstLine
    }
}

extension RecordDraft {
    /// The record as it would look once saved, so it can be shown and edited before that.
    func preview(now: Date = Date()) -> RecordEntry {
        if let change, let target = change.candidates.first { return change.applied(to: target, now: now) }
        return RecordEntry(id: UUIDv7.make(), category: category, title: nil, body: body, data: data,
                    occurredAt: occurredAt ?? now, tzOffsetMinutes: 0, source: .manual, sourceMessageID: nil,
                    captureID: nil, createdAt: now, updatedAt: now, tags: tags)
    }
}

/// A record that is not saved yet.
struct RecordDraft: Hashable, Sendable {
    var category: RecordCategory
    var body: String
    var data: String? = nil
    /// When it happened, if the words said another day. Nil = now (or the day being written for).
    var occurredAt: Date? = nil
    var tags: [String] = []
    /// Set when this is no new record but a change to a to-do.
    var change: TodoChange? = nil
    /// The to-do it changes.
    var changedID: String? = nil
}
