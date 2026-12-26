import Foundation

/// Turns captured text into saved records (PRD B9). Nothing is ever lost:
/// no model, no network, a slow or unusable answer → the text is saved unchanged in the journal.
struct CaptureService: Sendable {
    var database: AppDatabase
    var classifier: RecordClassifier
    var timeout: TimeInterval = AppConfig.BYOK.classifyTimeout

    /// With a `category` the text goes straight there; otherwise the model files it.
    func save(_ text: String, category: RecordCategory? = nil, source: EntrySource = .voice) async throws -> [RecordEntry] {
        let original = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !original.isEmpty else { return [] }
        var drafts: [RecordDraft] = []
        if category == nil {
            drafts = (try? await withTimeout(seconds: timeout) { try await classifier.classify(original) }) ?? []
        }
        if drafts.isEmpty {
            drafts = [RecordDraft(category: category ?? .journal, body: original)]
        }
        return try database.add(drafts, source: source, captureID: UUIDv7.make())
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
