import XCTest
@testable import MirrorSoul

final class RecordClassifierTests: XCTestCase {
    func testParsesFencedJSONWithSeveralRecords() throws {
        let reply = """
        Here you go:
        ```json
        {"records":[{"category":"ledger","text":"午饭 35"},{"category":"journal","text":"和小林吃面，她换了新工作"}]}
        ```
        """
        let drafts = try LLMRecordClassifier.parse(reply)
        XCTAssertEqual(drafts, [
            RecordDraft(category: .ledger, body: "午饭 35"),
            RecordDraft(category: .journal, body: "和小林吃面，她换了新工作")
        ])
    }

    func testUnknownCategoryFallsBackToJournal() throws {
        let drafts = try LLMRecordClassifier.parse(#"{"records":[{"category":"weather","text":"Rainy"}]}"#)
        XCTAssertEqual(drafts.first?.category, .journal)
    }

    func testRecordWithoutTextRejectsWholeReply() {
        XCTAssertThrowsError(try LLMRecordClassifier.parse(#"{"records":[{"category":"mood","text":"tired"},{"category":"ledger"}]}"#))
    }

    func testNoJSONThrows() {
        XCTAssertThrowsError(try LLMRecordClassifier.parse("Sorry, I can't help with that."))
    }

    func testPromptListsEveryCategory() {
        for category in RecordCategory.allCases {
            XCTAssertTrue(LLMRecordClassifier.systemPrompt.contains("- \(category.rawValue):"))
        }
    }

    func testNoConfigReturnsNoDrafts() async throws {
        let classifier = LLMRecordClassifier(client: StubClient(reply: .success("{}")), config: { nil })
        let drafts = try await classifier.classify("anything")
        XCTAssertTrue(drafts.isEmpty)
    }
}
