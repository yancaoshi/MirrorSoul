import XCTest
@testable import MirrorSoul

final class PromptBuilderTests: XCTestCase {
    func testFaceDirectiveAndPersonaAreIncluded() {
        let prompt = PromptBuilder.systemPrompt(persona: "PERSONA", face: .gentle)
        XCTAssertTrue(prompt.hasPrefix("PERSONA"))
        XCTAssertTrue(prompt.contains("Mode: GENTLE"))
    }

    /// With no memory the prompt says so, so the model never fills the gap with invented history.
    func testMissingMemoryIsStatedNotLeftOut() {
        let prompt = PromptBuilder.systemPrompt(persona: "P", face: .honest, memory: "  ")
        XCTAssertTrue(prompt.contains("## Memory\nNone yet."))
        let remembered = PromptBuilder.systemPrompt(persona: "P", face: .honest, memory: "Sleeps late on Sundays.")
        XCTAssertTrue(remembered.contains("## Memory (the user's own words, summarized)\nSleeps late on Sundays."))
        XCTAssertFalse(remembered.contains("None yet"))
    }

    func testContextCarriesWeekdayAndPartOfDayNotAClockTime() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let date = Date(timeIntervalSince1970: 1_798_213_200) // 2026-12-25 15:40 UTC = 23:40 in Shanghai
        let prompt = PromptBuilder.systemPrompt(persona: "P", face: .gentle, now: date, timeZone: zone)
        XCTAssertTrue(prompt.contains("For the user it is Friday, late night."), prompt)
        XCTAssertFalse(prompt.contains("23:40"))
        let small = PromptBuilder.timeOfDay(date.addingTimeInterval(4 * 3600), timeZone: zone)
        XCTAssertEqual(small, "Saturday, the small hours of the night")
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

    /// The rules the product stands on must survive any persona edit.
    func testBundledPersonaKeepsItsHardRules() {
        let persona = PromptBuilder.bundledPersona()
        XCTAssertTrue(persona.contains("reply in the language the user writes in"))
        XCTAssertTrue(persona.contains("Never invent past events"))
        XCTAssertTrue(persona.contains("Empty pep talk"))
        XCTAssertTrue(persona.contains("never guess a number"), "records it can't see must not be guessed")
        XCTAssertTrue(persona.contains("never make up numbers, names, dates"))
        XCTAssertTrue(persona.contains("comfort comes first"))
    }
}
