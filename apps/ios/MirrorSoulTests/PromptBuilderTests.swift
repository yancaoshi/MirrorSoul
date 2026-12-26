import XCTest
@testable import MirrorSoul

final class PromptBuilderTests: XCTestCase {
    func testFaceDirectiveAndPersonaAreIncluded() {
        let prompt = PromptBuilder.systemPrompt(persona: "PERSONA", face: .gentle)
        XCTAssertTrue(prompt.hasPrefix("PERSONA"))
        XCTAssertTrue(prompt.contains("Mode: GENTLE"))
        XCTAssertFalse(prompt.contains("Long-term memory"))
    }

    func testMemoryOnlyWhenPresent() {
        let prompt = PromptBuilder.systemPrompt(persona: "P", face: .honest, memory: "Sleeps late on Sundays.")
        XCTAssertTrue(prompt.contains("Long-term memory"))
        XCTAssertTrue(prompt.contains("Sleeps late on Sundays."))
    }

    func testHistoryDropsEventsAndFailuresAndKeepsWindow() {
        var history: [StoredMessage] = []
        for index in 0..<30 {
            history.append(StoredMessage(id: "\(index)", role: index % 2 == 0 ? .user : .assistant, content: "t\(index)", face: nil, status: .ok, createdAt: Date()))
        }
        history.append(StoredMessage(id: "e", role: .event, content: "Challenge from here", face: .challenge, status: .ok, createdAt: Date()))
        history.append(StoredMessage(id: "f", role: .user, content: "failed", face: nil, status: .failed, createdAt: Date()))
        let messages = PromptBuilder.chatMessages(system: "S", history: history, window: 20)
        XCTAssertEqual(messages.first, LLMMessage(role: "system", content: "S"))
        XCTAssertEqual(messages.count, 21)
        XCTAssertEqual(messages.last?.content, "t29")
        XCTAssertFalse(messages.contains { $0.content == "failed" || $0.role == "event" })
    }

    func testBundledPersonaHasLanguageRule() {
        let persona = PromptBuilder.bundledPersona()
        XCTAssertTrue(persona.contains("language the user is writing in"))
    }
}
