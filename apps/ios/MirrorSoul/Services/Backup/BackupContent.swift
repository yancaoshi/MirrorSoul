import CryptoKit
import Foundation

/// What a backup file holds, as plain values (docs/BACKUP.md §4.3). Field names are the logical
/// data schema: stable, independent of SQLite, shared with a future Android client.
struct BackupContent: Equatable, Sendable {
    /// `full` replaces everything on restore; `partial` (a pack) merges into what is there.
    enum Kind: String, Codable, Sendable { case full, partial }

    var kind: Kind
    var createdAt: Date
    var conversations: [Conversation] = []
    /// Empty, like `conversations`, when the user left the chat out.
    var messages: [Message] = []
    var entries: [Entry] = []
    /// How replies felt (Talk feedback). Only in full backups; packs never carry it.
    var feedback: [FeedbackRow] = []
    /// What the user told the mirror and what it learned (SCHEMA §3.6). Only in full backups.
    var documents: [DocumentRow] = []
    /// Only in full backups. Never contains the API key.
    var settings: Settings?

    struct Conversation: Codable, Equatable, Sendable {
        var id: String
        var title: String?
        var createdAt: Int64
        var updatedAt: Int64
    }

    struct Message: Codable, Equatable, Sendable {
        var id: String
        var conversationId: String
        var role: String
        var content: String
        var face: String?
        var status: String
        var createdAt: Int64
        /// Only that there was one; the photo is never in a file.
        var hadPhoto: Bool?
    }

    struct DocumentRow: Codable, Equatable, Sendable {
        var key: String
        var content: String
        var origin: String
        var updatedAt: Int64
    }

    struct FeedbackRow: Codable, Equatable, Sendable {
        var id: String
        var messageId: String?
        var kind: String
        var rating: String
        var reasons: String
        var face: String?
        var createdAt: Int64
    }

    struct Entry: Codable, Equatable, Sendable {
        var id: String
        var category: String
        var title: String?
        var body: String
        var data: String?
        var occurredAt: Int64
        var tzOffsetMin: Int
        var source: String
        var sourceMessageId: String?
        var captureId: String?
        var createdAt: Int64
        var updatedAt: Int64
        var tags: [String]?
    }

    struct Settings: Codable, Equatable, Sendable {
        var hue: Double
        var brightness: String
        var face: String
        var providerId: String
        var baseUrl: String
        var model: String
        var paper: String?
    }
}

enum BackupError: Error, Equatable {
    /// Not a MirrorSoul file at all.
    case notABackup
    /// Made by a newer app version.
    case tooNew
    /// Wrong passphrase or damaged: indistinguishable by design (BACKUP.md §4.2).
    case wrongPassphraseOrDamaged
    case failed
}

/// BackupContent ⇄ tar bytes, with a manifest that lists a SHA-256 for every file.
enum BackupArchive {
    static let schemaVersion = 1

    struct Manifest: Codable {
        var kind: BackupContent.Kind
        var schemaVersion: Int
        var appVersion: String
        var createdAt: Date
        var counts: [String: Int]
        var files: [String: String]
    }

    private enum Path {
        static let manifest = "manifest.json"
        static let conversations = "data/conversations.jsonl"
        static let messages = "data/messages.jsonl"
        static let entries = "data/entries.jsonl"
        static let feedback = "data/feedback.jsonl"
        static let documents = "data/documents.jsonl"
        static let settings = "settings.json"
    }

    static func encode(_ content: BackupContent) throws -> Data {
        var files: [(path: String, data: Data)] = [
            (Path.conversations, try lines(content.conversations)),
            (Path.messages, try lines(content.messages)),
            (Path.entries, try lines(content.entries))
        ]
        if !content.feedback.isEmpty {
            files.append((Path.feedback, try lines(content.feedback)))
        }
        if !content.documents.isEmpty {
            files.append((Path.documents, try lines(content.documents)))
        }
        if let settings = content.settings {
            files.append((Path.settings, try encoder.encode(settings)))
        }
        let manifest = Manifest(
            kind: content.kind,
            schemaVersion: schemaVersion,
            appVersion: AppConfig.fullVersionString,
            createdAt: content.createdAt,
            counts: ["entries": content.entries.count, "messages": content.messages.count, "feedback": content.feedback.count],
            files: Dictionary(uniqueKeysWithValues: files.map { ($0.path, digest($0.data)) })
        )
        return try Tar.archive([(Path.manifest, try encoder.encode(manifest))] + files)
    }

    static func decode(_ data: Data) throws -> BackupContent {
        let files = try Tar.extract(data)
        guard let manifestData = files[Path.manifest],
              let manifest = try? decoder.decode(Manifest.self, from: manifestData)
        else { throw BackupError.wrongPassphraseOrDamaged }
        guard manifest.schemaVersion <= schemaVersion else { throw BackupError.tooNew }
        for (path, expected) in manifest.files {
            guard let file = files[path], digest(file) == expected else { throw BackupError.wrongPassphraseOrDamaged }
        }
        do {
            return BackupContent(
                kind: manifest.kind,
                createdAt: manifest.createdAt,
                conversations: try rows(files[Path.conversations]),
                messages: try rows(files[Path.messages]),
                entries: try rows(files[Path.entries]),
                feedback: try rows(files[Path.feedback]),
                documents: try rows(files[Path.documents]),
                settings: try files[Path.settings].map { try decoder.decode(BackupContent.Settings.self, from: $0) }
            )
        } catch {
            throw BackupError.wrongPassphraseOrDamaged
        }
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private static func lines<T: Encodable>(_ values: [T]) throws -> Data {
        let encoder = encoder
        var data = Data()
        for value in values {
            data.append(try encoder.encode(value)) // JSON escapes newlines, so one row = one line
            data.append(0x0A)
        }
        return data
    }

    private static func rows<T: Decodable>(_ data: Data?) throws -> [T] {
        let decoder = decoder
        return try (data ?? Data()).split(separator: 0x0A).map { try decoder.decode(T.self, from: Data($0)) }
    }

    private static func digest(_ data: Data) -> String {
        "sha256:" + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

/// The small part of tar we need: regular files with short ASCII paths (ustar).
enum Tar {
    private static let block = 512

    static func archive(_ files: [(path: String, data: Data)]) throws -> Data {
        var out = Data()
        for file in files {
            out.append(try header(path: file.path, size: file.data.count))
            out.append(file.data)
            out.append(Data(count: padding(file.data.count)))
        }
        out.append(Data(count: block * 2))
        return out
    }

    static func extract(_ archive: Data) throws -> [String: Data] {
        let bytes = Data(archive) // zero-based indices
        var files: [String: Data] = [:]
        var offset = 0
        while offset + block <= bytes.count {
            let head = [UInt8](bytes[offset..<offset + block])
            if head.allSatisfy({ $0 == 0 }) { break }
            let name = String(decoding: head[0..<100].prefix { $0 != 0 }, as: UTF8.self)
            let sizeText = String(decoding: head[124..<136].prefix { $0 != 0 && $0 != 0x20 }, as: UTF8.self)
            guard !name.isEmpty, let size = Int(sizeText, radix: 8), size >= 0,
                  size <= bytes.count - offset - block
            else { throw BackupError.wrongPassphraseOrDamaged }
            let start = offset + block
            files[name] = Data(bytes[start..<start + size])
            offset = start + size + padding(size)
        }
        return files
    }

    private static func padding(_ size: Int) -> Int { (block - size % block) % block }

    private static func header(path: String, size: Int) throws -> Data {
        guard path.utf8.count < 100, size < 0o77777777777 else { throw BackupError.failed }
        var head = [UInt8](repeating: 0, count: block)
        func put(_ text: String, at index: Int) { for (i, byte) in text.utf8.enumerated() { head[index + i] = byte } }
        func octal(_ value: Int, _ width: Int) -> String {
            let text = String(value, radix: 8)
            return String(repeating: "0", count: width - text.count) + text
        }
        put(path, at: 0)
        put(octal(0o600, 7), at: 100)
        put(octal(0, 7), at: 108)
        put(octal(0, 7), at: 116)
        put(octal(size, 11), at: 124)
        put(octal(0, 11), at: 136)
        put("        ", at: 148) // checksum counts as spaces while summing
        put("0", at: 156)
        put("ustar", at: 257)
        put("00", at: 263)
        put(octal(head.reduce(0) { $0 + Int($1) }, 6), at: 148)
        head[154] = 0
        head[155] = 0x20
        return Data(head)
    }
}
