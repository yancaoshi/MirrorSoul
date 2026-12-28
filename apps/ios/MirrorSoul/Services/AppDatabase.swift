import Foundation
import GRDB

/// Local SQLite store (SCHEMA.md). Phase 1 subset: categories, entries, conversations, messages.
/// All access is synchronous and small; callers stay on the main actor.
final class AppDatabase: @unchecked Sendable {
    let dbQueue: DatabaseQueue
    static let mainConversationID = "main"

    init(_ dbQueue: DatabaseQueue) throws {
        self.dbQueue = dbQueue
        try Self.migrator.migrate(dbQueue)
    }

    /// The on-device database in Application Support.
    static func openDefault() throws -> AppDatabase {
        let fileManager = FileManager.default
        let support = try fileManager.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let folder = support.appendingPathComponent("MirrorSoul", isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = folder.appendingPathComponent(AppConfig.Storage.databaseFileName).path
        return try AppDatabase(try DatabaseQueue(path: path))
    }

    /// Empty in-memory database, for tests and previews.
    static func inMemory() throws -> AppDatabase {
        try AppDatabase(try DatabaseQueue())
    }

    // MARK: - Schema

    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.execute(sql: """
                CREATE TABLE categories (
                    id TEXT PRIMARY KEY NOT NULL,
                    key TEXT NOT NULL UNIQUE,
                    name TEXT NOT NULL,
                    icon TEXT NOT NULL,
                    origin TEXT NOT NULL,
                    sort INTEGER NOT NULL,
                    data_schema TEXT,
                    created_at INTEGER NOT NULL
                );
                CREATE TABLE conversations (
                    id TEXT PRIMARY KEY NOT NULL,
                    title TEXT,
                    created_at INTEGER NOT NULL,
                    updated_at INTEGER NOT NULL
                );
                CREATE TABLE messages (
                    id TEXT PRIMARY KEY NOT NULL,
                    conversation_id TEXT NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
                    role TEXT NOT NULL,
                    content TEXT NOT NULL,
                    face TEXT,
                    status TEXT NOT NULL,
                    created_at INTEGER NOT NULL
                );
                CREATE INDEX idx_messages_conversation ON messages(conversation_id, created_at);
                CREATE TABLE entries (
                    id TEXT PRIMARY KEY NOT NULL,
                    category_id TEXT NOT NULL REFERENCES categories(id),
                    title TEXT,
                    body TEXT NOT NULL,
                    data TEXT,
                    occurred_at INTEGER NOT NULL,
                    tz_offset_min INTEGER NOT NULL,
                    source TEXT NOT NULL,
                    source_message_id TEXT REFERENCES messages(id) ON DELETE SET NULL,
                    capture_id TEXT,
                    created_at INTEGER NOT NULL,
                    updated_at INTEGER NOT NULL
                );
                CREATE INDEX idx_entries_category ON entries(category_id, occurred_at);
                """)
            try seed(db)
        }
        // How replies felt to the user (Talk feedback). Local only; included in full backups.
        migrator.registerMigration("v2-feedback") { db in
            try db.execute(sql: """
                CREATE TABLE feedback (
                    id TEXT PRIMARY KEY NOT NULL,
                    message_id TEXT REFERENCES messages(id) ON DELETE SET NULL,
                    kind TEXT NOT NULL,
                    rating TEXT NOT NULL,
                    reasons TEXT NOT NULL DEFAULT '',
                    face TEXT,
                    created_at INTEGER NOT NULL
                );
                CREATE INDEX idx_feedback_created ON feedback(created_at);
                """)
        }
        // Texts that shape the mirror (SCHEMA §3.6): what the user tells it, what it learned. Full backups only.
        migrator.registerMigration("v3-documents") { db in
            try db.execute(sql: """
                CREATE TABLE documents (
                    key TEXT PRIMARY KEY NOT NULL,
                    content TEXT NOT NULL,
                    origin TEXT NOT NULL,
                    updated_at INTEGER NOT NULL
                );
                """)
        }
        migrator.registerMigration("v4-reminders") { db in
            try db.execute(sql: """
                INSERT OR IGNORE INTO categories (id, key, name, icon, origin, sort, created_at)
                VALUES ('reminders', 'reminders', 'reminders', 'bell', 'builtin', 8, ?)
                """, arguments: [Date().unixMillis])
        }
        // That a message had a photo, never the photo.
        migrator.registerMigration("v5-had-photo") { db in
            try db.execute(sql: "ALTER TABLE messages ADD COLUMN had_photo INTEGER NOT NULL DEFAULT 0")
        }
        // Five categories; what a record is about became tags (PRD C2). Nothing is deleted.
        migrator.registerMigration("v6-tags") { db in
            try db.execute(sql: "ALTER TABLE entries ADD COLUMN tags TEXT")
            try db.execute(sql: """
                INSERT OR IGNORE INTO categories (id, key, name, icon, origin, sort, created_at)
                VALUES ('notes', 'notes', 'notes', 'note.text', 'builtin', 9, ?)
                """, arguments: [Date().unixMillis])
            for (old, new) in RecordCategory.retired {
                try db.execute(sql: "UPDATE entries SET category_id = ?, tags = ? WHERE category_id = ?",
                               arguments: [new.category.rawValue, Tags.json([new.tag]), old])
                try db.execute(sql: "DELETE FROM categories WHERE id = ?", arguments: [old])
            }
        }
        return migrator
    }

    /// Built-in categories and the single conversation. Category id = key for built-ins.
    private static func seed(_ db: Database) throws {
        let now = Date().unixMillis
        for (index, category) in RecordCategory.allCases.enumerated() {
            try db.execute(
                sql: "INSERT OR IGNORE INTO categories (id, key, name, icon, origin, sort, created_at) VALUES (?, ?, ?, ?, 'builtin', ?, ?)",
                arguments: [category.rawValue, category.rawValue, category.rawValue, category.symbol, index, now]
            )
        }
        try db.execute(
            sql: "INSERT OR IGNORE INTO conversations (id, created_at, updated_at) VALUES (?, ?, ?)",
            arguments: [mainConversationID, now, now]
        )
    }

    // MARK: - Entries

    /// Records newest first; `nil` category = all records.
    func entries(in category: RecordCategory? = nil) throws -> [RecordEntry] {
        try dbQueue.read { db in
            let rows: [Row]
            if let category {
                rows = try Row.fetchAll(db, sql: "SELECT * FROM entries WHERE category_id = ? ORDER BY occurred_at DESC, id DESC", arguments: [category.rawValue])
            } else {
                rows = try Row.fetchAll(db, sql: "SELECT * FROM entries ORDER BY occurred_at DESC, id DESC")
            }
            return rows.map(Self.entry(from:))
        }
    }

    /// Records saved from Talk, by the "Saved to …" line they belong to.
    func entries(savedWith messageID: String) throws -> [RecordEntry] {
        try dbQueue.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM entries WHERE source_message_id = ? ORDER BY rowid", arguments: [messageID]).map(Self.entry(from:))
        }
    }

    func entry(id: String) throws -> RecordEntry? {
        try dbQueue.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM entries WHERE id = ?", arguments: [id]).map(Self.entry(from:))
        }
    }

    /// Number of records per category; every category is present.
    func counts() throws -> [RecordCategory: Int] {
        try dbQueue.read { db in
            var result = Dictionary(uniqueKeysWithValues: RecordCategory.allCases.map { ($0, 0) })
            let rows = try Row.fetchAll(db, sql: "SELECT category_id, COUNT(*) AS n FROM entries GROUP BY category_id")
            for row in rows {
                let key: String = row["category_id"]
                let n: Int = row["n"]
                result[RecordCategory.from(key: key), default: 0] += n
            }
            return result
        }
    }

    /// Saves all drafts or none.
    @discardableResult
    /// `occurredAt` lets a record be written for an earlier day (calendar view); it defaults to `now`.
    func add(_ drafts: [RecordDraft], source: EntrySource, captureID: String? = nil, sourceMessageID: String? = nil,
             occurredAt: Date? = nil, now: Date = Date()) throws -> [RecordEntry] {
        let entries = drafts.map { draft in
            let happened = draft.occurredAt ?? occurredAt ?? now
            return RecordEntry(
                id: UUIDv7.make(date: now),
                category: draft.category,
                title: nil,
                body: draft.body.trimmingCharacters(in: .whitespacesAndNewlines),
                data: draft.data,
                occurredAt: happened,
                tzOffsetMinutes: TimeZone.current.secondsFromGMT(for: happened) / 60,
                source: source,
                sourceMessageID: sourceMessageID,
                captureID: captureID,
                createdAt: now,
                updatedAt: now,
                tags: Tags.clean(draft.tags)
            )
        }
        try dbQueue.write { db in
            for entry in entries {
                try db.execute(
                    sql: """
                    INSERT INTO entries (id, category_id, title, body, data, occurred_at, tz_offset_min, source, source_message_id, capture_id, created_at, updated_at, tags)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [entry.id, entry.category.rawValue, entry.title, entry.body, entry.data,
                                entry.occurredAt.unixMillis, entry.tzOffsetMinutes, entry.source.rawValue,
                                entry.sourceMessageID, entry.captureID, entry.createdAt.unixMillis, entry.updatedAt.unixMillis,
                                Tags.json(entry.tags)]
                )
            }
        }
        return entries
    }

    /// Adds what was read from an earlier record's words; the words themselves don't change.
    func setData(id: String, data: String?, now: Date = Date()) throws {
        try dbQueue.write { db in
            try db.execute(sql: "UPDATE entries SET data = ?, updated_at = ? WHERE id = ?", arguments: [data, now.unixMillis, id])
        }
    }

    /// `data` nil means "read the columns from the text again".
    func updateEntry(id: String, body: String, category: RecordCategory, data: String? = nil, occurredAt: Date? = nil,
                     tags: [String]? = nil, now: Date = Date()) throws {
        try dbQueue.write { db in
            if let tags {
                try db.execute(sql: "UPDATE entries SET tags = ? WHERE id = ?", arguments: [Tags.json(Tags.clean(tags)), id])
            }
            if let occurredAt {
                try db.execute(sql: "UPDATE entries SET occurred_at = ?, tz_offset_min = ? WHERE id = ?",
                               arguments: [occurredAt.unixMillis, TimeZone.current.secondsFromGMT(for: occurredAt) / 60, id])
            }
            try db.execute(
                sql: "UPDATE entries SET body = ?, category_id = ?, data = ?, updated_at = ? WHERE id = ?",
                arguments: [body.trimmingCharacters(in: .whitespacesAndNewlines), category.rawValue, data, now.unixMillis, id]
            )
        }
    }

    /// The conversation line that leads to a record.
    func link(entryID: String, toMessage messageID: String) throws {
        try dbQueue.write { db in
            try db.execute(sql: "UPDATE entries SET source_message_id = ? WHERE id = ?", arguments: [messageID, entryID])
        }
    }

    func deleteEntries(ids: [String]) throws {
        guard !ids.isEmpty else { return }
        try dbQueue.write { db in
            for id in ids {
                try db.execute(sql: "DELETE FROM entries WHERE id = ?", arguments: [id])
            }
        }
    }

    private static func entry(from row: Row) -> RecordEntry {
        let categoryKey: String = row["category_id"]
        let sourceRaw: String = row["source"]
        let occurred: Int64 = row["occurred_at"]
        let created: Int64 = row["created_at"]
        let updated: Int64 = row["updated_at"]
        return RecordEntry(
            id: row["id"],
            category: RecordCategory.from(key: categoryKey),
            title: row["title"],
            body: row["body"],
            data: row["data"],
            occurredAt: Date(unixMillis: occurred),
            tzOffsetMinutes: row["tz_offset_min"],
            source: EntrySource(rawValue: sourceRaw) ?? .manual,
            sourceMessageID: row["source_message_id"],
            captureID: row["capture_id"],
            createdAt: Date(unixMillis: created),
            updatedAt: Date(unixMillis: updated),
            tags: Tags.decode(row["tags"])
        )
    }

    // MARK: - Messages (single conversation, PRD B5)

    func messages(limit: Int? = nil) throws -> [StoredMessage] {
        try dbQueue.read { db in
            let rows: [Row]
            if let limit {
                rows = try Row.fetchAll(db, sql: """
                    SELECT * FROM (SELECT * FROM messages WHERE conversation_id = ? ORDER BY created_at DESC, id DESC LIMIT ?)
                    ORDER BY created_at ASC, id ASC
                    """, arguments: [Self.mainConversationID, limit])
            } else {
                rows = try Row.fetchAll(db, sql: "SELECT * FROM messages WHERE conversation_id = ? ORDER BY created_at ASC, id ASC", arguments: [Self.mainConversationID])
            }
            return rows.map(Self.message(from:))
        }
    }

    @discardableResult
    func addMessage(role: ChatRole, content: String, face: MirrorFace?, status: MessageStatus = .ok, hadPhoto: Bool = false,
                    now: Date = Date()) throws -> StoredMessage {
        let message = StoredMessage(id: UUIDv7.make(date: now), role: role, content: content, face: face, status: status, createdAt: now, hadPhoto: hadPhoto)
        try dbQueue.write { db in
            try db.execute(
                sql: "INSERT INTO messages (id, conversation_id, role, content, face, status, created_at, had_photo) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                arguments: [message.id, Self.mainConversationID, role.rawValue, content, face?.rawValue, status.rawValue, now.unixMillis, hadPhoto]
            )
            try db.execute(sql: "UPDATE conversations SET updated_at = ? WHERE id = ?", arguments: [now.unixMillis, Self.mainConversationID])
        }
        return message
    }

    func setMessageStatus(id: String, status: MessageStatus) throws {
        try dbQueue.write { db in
            try db.execute(sql: "UPDATE messages SET status = ? WHERE id = ?", arguments: [status.rawValue, id])
        }
    }

    func deleteMessage(id: String) throws {
        try dbQueue.write { db in
            try db.execute(sql: "DELETE FROM messages WHERE id = ?", arguments: [id])
        }
    }

    /// Everything said before `limit`, or all of it. Records drawn from it stay.
    func clearMessages(before limit: Date?) throws -> Int {
        try dbQueue.write { db in
            try db.execute(sql: "DELETE FROM messages WHERE created_at < ?", arguments: [limit?.unixMillis ?? Int64.max])
            return db.changesCount
        }
    }

    private static func message(from row: Row) -> StoredMessage {
        let roleRaw: String = row["role"]
        let faceRaw: String? = row["face"]
        let statusRaw: String = row["status"]
        let created: Int64 = row["created_at"]
        return StoredMessage(
            id: row["id"],
            role: ChatRole(rawValue: roleRaw) ?? .user,
            content: row["content"],
            face: faceRaw.flatMap(MirrorFace.init(rawValue:)),
            status: MessageStatus(rawValue: statusRaw) ?? .ok,
            createdAt: Date(unixMillis: created),
            hadPhoto: row["had_photo"]
        )
    }

    // MARK: - Feedback (Talk)

    @discardableResult
    func addFeedback(messageID: String?, kind: FeedbackKind, rating: FeedbackRating, reasons: [FeedbackReason],
                     face: MirrorFace?, now: Date = Date()) throws -> Feedback {
        let item = Feedback(id: UUIDv7.make(date: now), messageID: messageID, kind: kind, rating: rating,
                            reasons: reasons, face: face, createdAt: now)
        try dbQueue.write { db in
            // One rating per reply and kind: a new one replaces the old.
            if let messageID {
                try db.execute(sql: "DELETE FROM feedback WHERE message_id = ? AND kind = ?", arguments: [messageID, kind.rawValue])
            }
            try db.execute(sql: "INSERT INTO feedback (id, message_id, kind, rating, reasons, face, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)",
                           arguments: [item.id, messageID, kind.rawValue, rating.rawValue, reasons.map(\.rawValue).joined(separator: ","),
                                       face?.rawValue, now.unixMillis])
        }
        return item
    }

    /// A second tap on the chosen thumb takes the rating back.
    func removeFeedback(messageID: String, kind: FeedbackKind) throws {
        try dbQueue.write { db in
            try db.execute(sql: "DELETE FROM feedback WHERE message_id = ? AND kind = ?", arguments: [messageID, kind.rawValue])
        }
    }

    func feedback() throws -> [Feedback] {
        try dbQueue.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM feedback ORDER BY created_at, id").map(Self.feedback(from:))
        }
    }

    /// Forget what the mirror learned: the feedback goes, the conversation stays.
    func deleteFeedback() throws {
        try dbQueue.write { db in try db.execute(sql: "DELETE FROM feedback") }
    }

    static func feedback(from row: Row) -> Feedback {
        let kind: String = row["kind"], rating: String = row["rating"], reasons: String = row["reasons"]
        let face: String? = row["face"], created: Int64 = row["created_at"]
        return Feedback(id: row["id"], messageID: row["message_id"], kind: FeedbackKind(rawValue: kind) ?? .reply,
                        rating: FeedbackRating(rawValue: rating) ?? .okay,
                        reasons: reasons.split(separator: ",").compactMap { FeedbackReason(stored: String($0)) },
                        face: face.flatMap(MirrorFace.init(rawValue:)), createdAt: Date(unixMillis: created))
    }

    // MARK: - Delete all data (PRD D9)

    func deleteEverything() throws {
        try dbQueue.write { db in
            try db.execute(sql: "DELETE FROM documents; DELETE FROM feedback; DELETE FROM entries; DELETE FROM messages;")
        }
    }
}
