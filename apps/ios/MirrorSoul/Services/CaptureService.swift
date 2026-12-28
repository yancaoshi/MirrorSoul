import Foundation

/// Turns captured text into saved records (PRD B9). Nothing is ever lost:
/// no model, no network, a slow or unusable answer → the text is saved unchanged in the journal.
struct CaptureService: Sendable {
    var database: AppDatabase
    var classifier: RecordClassifier
    var timeout: TimeInterval = AppConfig.BYOK.classifyTimeout

    /// Reads the words into records without saving them. With a `category` they stay there, and the model only
    /// reads them; otherwise it files them too.
    func read(_ text: String, category: RecordCategory? = nil) async -> [RecordDraft] {
        let original = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !original.isEmpty else { return [] }
        var drafts = (try? await withTimeout(seconds: timeout) { try await classifier.classify(original, into: category) }) ?? []
        // Read by the model: no numbers means none were said, so it isn't offered for reading again.
        drafts = drafts.map { draft in
            var draft = draft
            if draft.change != nil { return draft }
            if draft.category == .todo { draft.data = draft.data ?? ReminderData().json }
            if draft.category != .ledger { draft.data = draft.data ?? RecordData().json }
            return draft
        }
        if drafts.isEmpty {
            drafts = [RecordDraft(category: category ?? .journal, body: original)]
        }
        return drafts
    }

    /// Saves records, all or none. Those of one capture share an id.
    @discardableResult
    func keep(_ drafts: [RecordDraft], source: EntrySource, messageID: String? = nil) throws -> [RecordEntry] {
        guard !drafts.isEmpty else { return [] }
        let changed = try drafts.filter { $0.change != nil }.compactMap { try apply($0, messageID: messageID) }
        return try changed + database.add(drafts.filter { $0.change == nil }, source: source, captureID: UUIDv7.make(), sourceMessageID: messageID)
    }

    /// Changes the to-do a draft is about; nil when that removed it.
    private func apply(_ draft: RecordDraft, messageID: String?) throws -> RecordEntry? {
        guard let id = draft.changedID, let change = draft.change else { return nil }
        if change.kind == .cancel {
            try database.deleteEntries(ids: [id])
            return nil
        }
        try database.updateEntry(id: id, body: draft.body, category: draft.category, data: draft.data, tags: draft.tags)
        if let messageID { try database.link(entryID: id, toMessage: messageID) }
        return try database.entry(id: id)
    }

    /// Reads and saves in one step, for what needs no checking.
    func save(_ text: String, category: RecordCategory? = nil, source: EntrySource = .voice) async throws -> [RecordEntry] {
        try keep(await read(text, category: category), source: source)
    }

    /// Anything that could be read wrongly is shown before it is saved: money, numbers, another day, or a
    /// split into several records. A plain note goes straight in.
    static func needsReview(_ drafts: [RecordDraft]) -> Bool {
        drafts.count > 1 || drafts.contains { draft in
            draft.category == .ledger || draft.category == .todo || draft.occurredAt != nil || (RecordData.decode(draft.data)?.measures ?? []).contains { $0.value != nil }
        }
    }
}

struct TimeoutError: Error {}

/// Runs `operation`, throwing `TimeoutError` if it takes longer than `seconds`.
func withTimeout<T: Sendable>(seconds: TimeInterval, _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await operation() }
        group.addTask {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            throw TimeoutError()
        }
        defer { group.cancelAll() }
        guard let result = try await group.next() else { throw TimeoutError() }
        return result
    }
}
