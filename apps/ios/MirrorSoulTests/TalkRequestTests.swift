import XCTest
@testable import MirrorSoul

@MainActor
final class TalkRequestTests: XCTestCase {
    func testTheMarkIsTakenOutAndTheNoteKept() {
        let (text, request) = TalkRequest.split("Here it is for you to check.\n[[remind: call mom tomorrow at 7 pm]]")
        XCTAssertEqual(text, "Here it is for you to check.")
        XCTAssertEqual(request, TalkRequest(note: "call mom tomorrow at 7 pm", category: .todo))
        XCTAssertEqual(TalkRequest.split("Sure. [[Save : an idea\nin two lines ]]").request, TalkRequest(note: "an idea\nin two lines", category: nil))
    }

    func testOrdinaryRepliesAndEmptyMarks() {
        XCTAssertNil(TalkRequest.split("I'd save that for later [really].").request)
        XCTAssertEqual(TalkRequest.split("Hm. [[save: ]]").text, "Hm.")
        XCTAssertNil(TalkRequest.split("Hm. [[save: ]]").request)
        let both = TalkRequest.split("Ok [[save: Sam likes tea]] [[remind: buy tea on Friday]]")
        XCTAssertEqual(both.text, "Ok")
        XCTAssertEqual(both.request, TalkRequest(note: "Sam likes tea\nbuy tea on Friday", category: nil))
    }

    func testSavingLeavesALineThatLeadsToTheRecords() throws {
        let name = "talk-" + UUID().uuidString
        let model = AppModel(database: try AppDatabase.inMemory(), defaults: UserDefaults(suiteName: name)!, keychain: KeychainStore(service: name))
        let saved = try model.keepFromTalk([RecordDraft(category: .ledger, body: "Lunch 35"), RecordDraft(category: .journal, body: "x")])
        let line = try XCTUnwrap(try model.database.messages().first)
        XCTAssertEqual(line.role, .event)
        XCTAssertEqual(try model.database.entries(savedWith: line.id).map(\.id), saved.map(\.id))
        XCTAssertTrue(saved.allSatisfy { $0.source == .chat })
        XCTAssertTrue(PromptBuilder.chatMessages(system: "s", history: [line]).count == 1, "the line is not part of what the model reads")
    }
}

final class TalkLanguageTests: XCTestCase {
    private func language(_ texts: [String]) -> String? {
        PromptBuilder.language(of: texts.map { StoredMessage(id: $0, role: .user, content: $0, face: nil, status: .ok, createdAt: Date()) })
    }

    func testTheLanguageIsNamedWhenItIsClear() {
        XCTAssertEqual(language(["I finally told my sister the truth today. We both cried."]), "English")
        XCTAssertEqual(language(["Mañana tengo que llevar el coche al taller a las nueve."]), "Spanish")
        XCTAssertNil(language([]))
        XCTAssertTrue(PromptBuilder.systemPrompt(persona: "P", face: .honest, language: "English").contains("write any note to save in English"))
        XCTAssertFalse(PromptBuilder.systemPrompt(persona: "P", face: .honest).contains("They are writing in"))
    }
}
