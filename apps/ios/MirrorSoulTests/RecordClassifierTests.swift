import XCTest
@testable import MirrorSoul

final class RecordClassifierTests: XCTestCase {
    func testParsesFencedJSONWithSeveralRecords() throws {
        let reply = """
        Here you go:
        ```json
        {"records":[{"category":"ledger","text":"Lunch 35"},{"category":"journal","text":"Noodles with Sam, who has a new job"}]}
        ```
        """
        let drafts = try LLMRecordClassifier.parse(reply)
        XCTAssertEqual(drafts, [
            RecordDraft(category: .ledger, body: "Lunch 35"),
            RecordDraft(category: .journal, body: "Noodles with Sam, who has a new job")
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
            XCTAssertTrue(LLMRecordClassifier.systemPrompt().contains("- \(category.promptKey):"))
        }
    }

    func testNoConfigReturnsNoDrafts() async throws {
        let classifier = LLMRecordClassifier(client: StubClient(reply: .success("{}")), config: { nil })
        let drafts = try await classifier.classify("anything")
        XCTAssertTrue(drafts.isEmpty)
    }
}
