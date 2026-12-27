import Foundation
@testable import MirrorSoul

struct StubClassifier: RecordClassifier {
    var result: Result<[RecordDraft], StubError>
    var delay: TimeInterval = 0

    func classify(_ text: String, into category: RecordCategory?) async throws -> [RecordDraft] {
        if delay > 0 { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
        return try result.get()
    }
}

struct StubClient: ChatCompletionsClient {
    var reply: Result<String, StubError>

    func complete(_ messages: [LLMMessage], config: LLMConfig, temperature: Double) async throws -> String {
        try reply.get()
    }
}

struct StubError: Error, Equatable {}
