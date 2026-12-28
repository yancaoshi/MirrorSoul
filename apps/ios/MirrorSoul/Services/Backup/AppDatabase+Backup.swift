import Foundation
import GRDB

/// Which part of the data goes into a pack.
struct PackSelection: Equatable, Sendable {
    var categories: Set<RecordCategory> = Set(RecordCategory.allCases)
    var includesConversation = true
    /// Whole range when nil.
    var dates: Range<Date>?

    var isEmpty: Bool { categories.isEmpty && !includesConversation }
}

struct MergeResult: Equatable, Sendable {
    var added = 0
    var updated = 0
    var unchanged = 0
}

/// How much space things take, for the Manage screen.
struct StorageSummary: Equatable, Sendable {
    var recordCount = 0
    var messageCount = 0
    var totalBytes: Int64 = 0
}

extension AppDatabase {
    /// A consistent snapshot (one read transaction). `selection == nil` takes everything; the user may leave the
    /// conversation out. Its photos are never in it.
    func backupContent(_ selection: PackSelection? = nil, settings: BackupContent.Settings? = nil,
                       withConversation: Bool = true, now: Date = Date()) throws -> BackupContent {
        try dbQueue.read { db in
            var content = BackupContent(kind: selection == nil ? .full : .partial, createdAt: Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down)))
            let from = selection?.dates?.lowerBound.unixMillis ?? .min
            let to = selection?.dates?.upperBound.unixMillis ?? .max

            let keys = (selection?.categories).map { Set($0.map(\.rawValue)) }
            content.entries = try Row.fetchAll(db, sql: "SELECT * FROM entries WHERE occurred_at >= ? AND occurred_at < ? ORDER BY occurred_at, id", arguments: [from, to])
                .map(Self.backupEntry)
                .filter { keys?.contains($0.category) ?? true }

            if selection?.includesConversation ?? withConversation {
                content.conversations = try Row.fetchAll(db, sql: "SELECT * FROM conversations ORDER BY id").map {
                    .init(id: $0["id"], title: $0["title"], createdAt: $0["created_at"], updatedAt: $0["updated_at"])
                }
                content.messages = try Row.fetchAll(db, sql: "SELECT * FROM messages WHERE created_at >= ? AND created_at < ? ORDER BY created_at, id", arguments: [from, to]).map {
                    .init(id: $0["id"], conversationId: $0["conversation_id"], role: $0["role"], content: $0["content"],
                          face: $0["face"], status: $0["status"], createdAt: $0["created_at"], hadPhoto: ($0["had_photo"] as Bool) ? true : nil)
                }
            }
            if selection == nil {
                content.documents = try Row.fetchAll(db, sql: "SELECT * FROM documents ORDER BY key").map {
                    .init(key: $0["key"], content: $0["content"], origin: $0["origin"], updatedAt: $0["updated_at"])
                }
                content.feedback = try Row.fetchAll(db, sql: "SELECT * FROM feedback ORDER BY created_at, id").map {
                    .init(id: $0["id"], messageId: $0["message_id"], kind: $0["kind"], rating: $0["rating"], reasons: $0["reasons"],
                          face: $0["face"], createdAt: $0["created_at"])
                }
            }
            content.settings = selection == nil ? settings : nil
            return content
        }
    }

    /// Full restore: everything on the device is replaced, in one transaction. On any error nothing changes.
    /// A file made without the conversation leaves the one on this phone alone.
    func replaceAll(with content: BackupContent) throws {
        try dbQueue.write { db in
            try db.execute(sql: "DELETE FROM documents; DELETE FROM feedback; DELETE FROM entries;")
            if !content.conversations.isEmpty { try db.execute(sql: "DELETE FROM messages") }
            for row in content.documents {
                try db.execute(sql: "INSERT OR REPLACE INTO documents (key, content, origin, updated_at) VALUES (?, ?, ?, ?)",
                               arguments: [row.key, row.content, row.origin, row.updatedAt])
            }
            _ = try Self.insert(content, into: db)
            for row in content.feedback {
                let link = try row.messageId.flatMap { try String.fetchOne(db, sql: "SELECT id FROM messages WHERE id = ?", arguments: [$0]) }
                try db.execute(sql: "INSERT OR IGNORE INTO feedback (id, message_id, kind, rating, reasons, face, created_at) VALUES (?, ?, ?, ?, ?, ?, ?)",
                               arguments: [row.id, link, row.kind, row.rating, row.reasons, row.face, row.createdAt])
            }
        }
    }

    /// Opening a pack: new rows are added, a newer copy of a record wins, nothing is ever removed.
    @discardableResult
    func merge(_ content: BackupContent) throws -> MergeResult {
        try dbQueue.write { db in try Self.insert(content, into: db) }
    }

    private static func insert(_ content: BackupContent, into db: Database) throws -> MergeResult {
        var result = MergeResult()
        for row in content.conversations {
            try db.execute(sql: "INSERT OR IGNORE INTO conversations (id, title, created_at, updated_at) VALUES (?, ?, ?, ?)",
                           arguments: [row.id, row.title, row.createdAt, row.updatedAt])
        }
        for row in content.messages {
            let exists = try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM messages WHERE id = ?)", arguments: [row.id]) ?? false
            guard !exists else { result.unchanged += 1; continue }
            try db.execute(sql: "INSERT INTO messages (id, conversation_id, role, content, face, status, created_at, had_photo) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                           arguments: [row.id, row.conversationId, row.role, row.content, row.face, row.status, row.createdAt, row.hadPhoto ?? false])
            result.added += 1
        }
        for row in content.entries {
            let current = try Int64.fetchOne(db, sql: "SELECT updated_at FROM entries WHERE id = ?", arguments: [row.id])
            if let current, current >= row.updatedAt { result.unchanged += 1; continue }
            // A pack without the conversation still opens: the link is dropped, the record stays.
            let source = try row.sourceMessageId.flatMap { try String.fetchOne(db, sql: "SELECT id FROM messages WHERE id = ?", arguments: [$0]) }
            try db.execute(sql: """
                INSERT INTO entries (id, category_id, title, body, data, occurred_at, tz_offset_min, source, source_message_id, capture_id, created_at, updated_at, tags)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET category_id = excluded.category_id, title = excluded.title, body = excluded.body,
                    data = excluded.data, tags = excluded.tags, occurred_at = excluded.occurred_at, tz_offset_min = excluded.tz_offset_min,
                    source_message_id = COALESCE(excluded.source_message_id, source_message_id), updated_at = excluded.updated_at
                """, arguments: [row.id, RecordCategory.from(key: row.category).rawValue, row.title, row.body, row.data, row.occurredAt,
                                 row.tzOffsetMin, row.source, source, row.captureId, row.createdAt, row.updatedAt,
                                 // Files from before tags: the old category becomes one.
                                 Tags.json(Tags.clean((row.tags ?? []) + [RecordCategory.retired[row.category]?.tag].compactMap { $0 }))])
            if current == nil { result.added += 1 } else { result.updated += 1 }
        }
        return result
    }

    private static func backupEntry(_ row: Row) -> BackupContent.Entry {
        .init(id: row["id"], category: row["category_id"], title: row["title"], body: row["body"], data: row["data"],
              occurredAt: row["occurred_at"], tzOffsetMin: row["tz_offset_min"], source: row["source"],
              sourceMessageId: row["source_message_id"], captureId: row["capture_id"],
              createdAt: row["created_at"], updatedAt: row["updated_at"],
              tags: (row["tags"] as String?).map { Tags.decode($0) })
    }

    // MARK: Managing data

    func storageSummary() throws -> StorageSummary {
        try dbQueue.read { db in
            StorageSummary(
                recordCount: try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM entries") ?? 0,
                messageCount: try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM messages WHERE role != 'event'") ?? 0,
                totalBytes: try Int64.fetchOne(db, sql: "SELECT page_count * page_size FROM pragma_page_count(), pragma_page_size()") ?? 0
            )
        }
    }

    func deleteMessages(ids: [String]) throws {
        try dbQueue.write { db in
            for id in ids { try db.execute(sql: "DELETE FROM messages WHERE id = ?", arguments: [id]) }
        }
    }

    /// Rewrites the file so deleted words are gone from disk, not just unlinked.
    func compact() throws { try dbQueue.vacuum() }
}
