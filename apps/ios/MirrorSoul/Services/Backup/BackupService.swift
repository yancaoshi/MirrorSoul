import Foundation

/// Creates and opens backup files. Pure work on values and files, run off the main actor.
enum BackupService {
    static let fileExtension = "mirrorsoul-backup"

    /// Encodes, encrypts, then proves the file opens again before handing it over (BACKUP.md §6.5).
    static func makeFile(_ content: BackupContent, passphrase: String) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            let sealed = try BackupCrypto.seal(try BackupArchive.encode(content), passphrase: passphrase, createdAt: content.createdAt)
            let url = try temporaryURL(name(for: content.kind, date: content.createdAt), extension: fileExtension)
            try sealed.write(to: url, options: [.atomic, .completeFileProtection])
            do {
                let check = try BackupArchive.decode(try BackupCrypto.open(try Data(contentsOf: url), passphrase: passphrase))
                guard check == content else { throw BackupError.failed }
            } catch {
                try? FileManager.default.removeItem(at: url)
                throw BackupError.failed
            }
            return url
        }.value
    }

    static func open(_ file: Data, passphrase: String) async throws -> BackupContent {
        try await Task.detached(priority: .userInitiated) {
            try BackupArchive.decode(try BackupCrypto.open(file, passphrase: passphrase))
        }.value
    }

    static func makeReadableFile(_ content: BackupContent) throws -> URL {
        let url = try temporaryURL("MirrorSoul-\(stamp(content.createdAt))", extension: "md")
        try Data(ReadableExport.markdown(content).utf8).write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    /// Files wait here only until the share sheet closes. Cleared at launch too.
    static var temporaryFolder: URL { FileManager.default.temporaryDirectory.appendingPathComponent("Outgoing", isDirectory: true) }

    static func clearTemporaryFiles() { try? FileManager.default.removeItem(at: temporaryFolder) }

    private static func temporaryURL(_ name: String, extension ext: String) throws -> URL {
        try FileManager.default.createDirectory(at: temporaryFolder, withIntermediateDirectories: true)
        return temporaryFolder.appendingPathComponent(name).appendingPathExtension(ext)
    }

    private static func name(for kind: BackupContent.Kind, date: Date) -> String {
        "MirrorSoul-\(kind == .full ? "" : "pack-")\(stamp(date))"
    }

    private static func stamp(_ date: Date) -> String {
        let day = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
    }
}

/// The state just before a restore, kept privately for a week so it can be undone.
struct SafetySnapshot: Sendable {
    static let lifetime: TimeInterval = 7 * 24 * 3600
    let url: URL

    init(folder: URL? = nil) {
        let base = folder ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MirrorSoul", isDirectory: true)
        url = base.appendingPathComponent("before-restore.tar")
    }

    func save(_ content: BackupContent) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try BackupArchive.encode(content).write(to: url, options: [.atomic, .completeFileProtection])
    }

    func load() -> BackupContent? { (try? Data(contentsOf: url)).flatMap { try? BackupArchive.decode($0) } }

    var exists: Bool { FileManager.default.fileExists(atPath: url.path) }

    func delete() { try? FileManager.default.removeItem(at: url) }

    func deleteIfExpired(now: Date = Date()) {
        guard let saved = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date,
              now.timeIntervalSince(saved) > Self.lifetime else { return }
        delete()
    }
}

/// Diary-like Markdown (PRD E3). For people to read; it can't be opened by the app again.
enum ReadableExport {
    static func markdown(_ content: BackupContent, calendar: Calendar = .current, locale: Locale = .current) -> String {
        struct Line { var time: Int64; var text: String }
        let timeStyle = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        let dayStyle = Date.FormatStyle(date: .complete, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone)

        let records = content.entries.map { entry in
            let title = String(localized: RecordCategory.from(key: entry.category).title)
            return Line(time: entry.occurredAt, text: "**\(Date(unixMillis: entry.occurredAt).formatted(timeStyle)) · \(title)**\n\n\(entry.body)")
        }
        let talk = content.messages.filter { $0.role != ChatRole.event.rawValue }.map { message in
            let who = message.role == ChatRole.user.rawValue ? String(localized: "Me") : String(localized: "Mirror")
            let words = (message.hadPhoto == true ? "[\(String(localized: "Photo"))] " : "") + message.content
            let quoted = words.split(separator: "\n", omittingEmptySubsequences: false).map { "> \($0)" }.joined(separator: "\n")
            return Line(time: message.createdAt, text: "> **\(Date(unixMillis: message.createdAt).formatted(timeStyle)) · \(who)**\n>\n\(quoted)")
        }
        let days = Dictionary(grouping: records + talk) { calendar.startOfDay(for: Date(unixMillis: $0.time)) }
        let body = days.keys.sorted().map { day in
            "## \(day.formatted(dayStyle))\n\n" + (days[day] ?? []).sorted { $0.time < $1.time }.map(\.text).joined(separator: "\n\n")
        }
        return (["# MirrorSoul"] + body).joined(separator: "\n\n") + "\n"
    }
}
