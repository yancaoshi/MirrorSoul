import Foundation
import GRDB

/// A text that shapes the mirror, kept in `documents` (SCHEMA §3.6).
struct MirrorDocument: Equatable, Sendable {
    enum Key: String, CaseIterable, Sendable {
        /// What the user tells their mirror, in their own words. Always wins.
        case userNote = "user_note"
        /// How to talk with this person, written by the model from their feedback; shown and editable.
        case understanding
        /// The note before the last update, so it can be undone.
        case understandingPrevious = "understanding_previous"
        /// Which measure names mean the same thing (`MeasureCatalog`, JSON). Never sent as such.
        case measureCatalog = "measure_catalog"
        /// The user's own shelves (`ShelfList`, JSON).
        case shelves
    }
    enum Origin: String, Sendable { case user, model }

    var key: Key
    var content: String
    var origin: Origin
    var updatedAt: Date
}

extension AppDatabase {
    func document(_ key: MirrorDocument.Key) throws -> MirrorDocument? {
        try dbQueue.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM documents WHERE key = ?", arguments: [key.rawValue]).map {
                let origin: String = $0["origin"], updated: Int64 = $0["updated_at"]
                return MirrorDocument(key: key, content: $0["content"], origin: MirrorDocument.Origin(rawValue: origin) ?? .user,
                                      updatedAt: Date(unixMillis: updated))
            }
        }
    }

    /// Empty text removes the document.
    func setDocument(_ key: MirrorDocument.Key, _ content: String, origin: MirrorDocument.Origin, now: Date = Date()) throws {
        let text = content.trimmingCharacters(in: .whitespacesAndNewlines)
        try dbQueue.write { db in
            if text.isEmpty {
                try db.execute(sql: "DELETE FROM documents WHERE key = ?", arguments: [key.rawValue])
            } else {
                try db.execute(sql: "INSERT OR REPLACE INTO documents (key, content, origin, updated_at) VALUES (?, ?, ?, ?)",
                               arguments: [key.rawValue, text, origin.rawValue, now.unixMillis])
            }
        }
    }

    /// The model's new note replaces the current one, which is kept as the previous version.
    func replaceUnderstanding(with note: String, now: Date = Date()) throws {
        try dbQueue.write { db in
            try db.execute(sql: "DELETE FROM documents WHERE key = ?", arguments: [MirrorDocument.Key.understandingPrevious.rawValue])
            try db.execute(sql: "UPDATE documents SET key = ? WHERE key = ?",
                           arguments: [MirrorDocument.Key.understandingPrevious.rawValue, MirrorDocument.Key.understanding.rawValue])
            try db.execute(sql: "INSERT INTO documents (key, content, origin, updated_at) VALUES (?, ?, 'model', ?)",
                           arguments: [MirrorDocument.Key.understanding.rawValue, note, now.unixMillis])
        }
    }

    func undoUnderstanding() throws {
        try dbQueue.write { db in
            try db.execute(sql: "DELETE FROM documents WHERE key = ?", arguments: [MirrorDocument.Key.understanding.rawValue])
            try db.execute(sql: "UPDATE documents SET key = ? WHERE key = ?",
                           arguments: [MirrorDocument.Key.understanding.rawValue, MirrorDocument.Key.understandingPrevious.rawValue])
        }
    }

    /// Start over: forget the ratings and everything learned from them. The user's own note stays.
    func forgetLearned() throws {
        try dbQueue.write { db in
            try db.execute(sql: "DELETE FROM feedback; DELETE FROM documents WHERE key IN (?, ?)",
                           arguments: [MirrorDocument.Key.understanding.rawValue, MirrorDocument.Key.understandingPrevious.rawValue])
        }
    }
}

/// Writes "how to talk with this person" from their own feedback, now and then (PRD B13, option C).
/// The instructions live in Resources/Persona/understanding_prompt.md, shared with hosted/prompt-lab.
enum Understanding {
    static let maxLines = 6
    static let maxLineLength = 160
    static let firstAfter = 4
    static let batch = 8
    static let staleAfter: TimeInterval = 7 * 24 * 3600

    /// Due when enough new feedback arrived since the last note: 4 for the first note, then 8,
    /// or 3 after a week.
    static func isDue(feedback: [Feedback], lastUpdate: Date?, now: Date = Date()) -> Bool {
        guard let lastUpdate else { return feedback.count >= firstAfter }
        let fresh = feedback.filter { $0.createdAt > lastUpdate }.count
        return fresh >= batch || (fresh >= 3 && now.timeIntervalSince(lastUpdate) >= staleAfter)
    }

    static func instructions(bundle: Bundle = .main) -> String {
        bundle.url(forResource: "understanding_prompt", withExtension: "md", subdirectory: "Persona")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }

    /// Words that, said right after a reply, mean it missed. Read by the model as evidence, never acted on alone.
    static let correctionCues = ["没懂", "不是这个意思", "不是这样", "别说教", "你根本", "听不进去", "答非所问", "太假",
                                 "not what i meant", "you don't get", "you don't understand", "stop lecturing", "that's not it"]

    /// The evidence, as plain text: their own words, the previous note, rated exchanges, corrections.
    static func evidence(feedback: [Feedback], messages: [StoredMessage], userNote: String?, previous: String?,
                         limit: Int = 30) -> String {
        let byID = Dictionary(messages.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let index = Dictionary(messages.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        func clip(_ text: String, _ n: Int = 300) -> String {
            let flat = text.replacingOccurrences(of: "\n", with: " ")
            return flat.count > n ? String(flat.prefix(n)) + "…" : flat
        }
        func said(before id: String) -> String? {
            guard let i = index[id] else { return nil }
            return messages[..<i].last { $0.role == .user }.map { clip($0.content) }
        }
        var parts: [String] = []
        if let userNote, !userNote.isEmpty { parts.append("Their own words to you (they come first):\n\(userNote)") }
        if let previous, !previous.isEmpty { parts.append("Your previous note:\n\(previous)") }

        var rated: [String] = []
        for item in feedback.suffix(limit) {
            let verdict: String
            switch (item.kind, item.rating) {
            case (.reply, .good): verdict = "Felt right"
            case (.reply, _): verdict = "Not quite"
            case (.session, .good): verdict = "Conversation helped"
            case (.session, .okay): verdict = "Conversation was okay"
            case (.session, .bad): verdict = "Conversation didn't really help"
            }
            let reasons = item.reasons.isEmpty ? "" : " (" + item.reasons.map(\.promptReason).joined(separator: ", ") + ")"
            var line = "[\(verdict)\(reasons)]"
            if let id = item.messageID, let reply = byID[id] {
                if let user = said(before: id) { line += " They said: \"\(user)\"." }
                line += " You replied: \"\(clip(reply.content))\"."
            }
            rated.append(line)
        }
        if !rated.isEmpty { parts.append("How they rated your replies (oldest first):\n" + rated.joined(separator: "\n")) }

        var corrections: [String] = []
        for (i, message) in messages.enumerated() where message.role == .user && i > 0 && messages[i - 1].role == .assistant {
            let lower = message.content.lowercased()
            if correctionCues.contains(where: { lower.contains($0) }) { corrections.append("- \"\(clip(message.content, 200))\"") }
        }
        if !corrections.isEmpty { parts.append("What they said right after some of your replies:\n" + corrections.suffix(10).joined(separator: "\n")) }
        return parts.joined(separator: "\n\n")
    }

    /// The model's note: up to six "- " lines, each kept short. Nil when it found nothing clear.
    static func parse(_ reply: String) -> String? {
        let lines = reply.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("- ") && $0.count > 3 }
            .prefix(maxLines)
            .map { $0.count > maxLineLength ? String($0.prefix(maxLineLength)) + "…" : $0 }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }
}

extension FeedbackReason {
    /// How the reason reads in the evidence for the model.
    var promptReason: String {
        switch self {
        case .tooGeneric: "too generic"
        case .missedPoint: "missed the point"
        case .notSincere: "not sincere"
        case .tooPolite: "too polite"
        case .tooBlunt: "too blunt"
        case .tooMuch: "said too much"
        }
    }
}
