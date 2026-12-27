import XCTest
@testable import MirrorSoul

final class UnderstandingTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 2_000_000_000)

    private func feedback(_ count: Int, after: Date) -> [Feedback] {
        (0..<count).map { Feedback(id: "\($0)", messageID: nil, kind: .reply, rating: .bad, reasons: [], face: .honest,
                                   createdAt: after.addingTimeInterval(Double($0 + 1))) }
    }

    func testANewNoteIsWrittenOnlyWhenEnoughNewFeedbackArrived() {
        XCTAssertFalse(Understanding.isDue(feedback: feedback(3, after: now), lastUpdate: nil, now: now))
        XCTAssertTrue(Understanding.isDue(feedback: feedback(4, after: now), lastUpdate: nil, now: now))
        let last = now
        XCTAssertFalse(Understanding.isDue(feedback: feedback(7, after: last), lastUpdate: last, now: now.addingTimeInterval(3600)))
        XCTAssertTrue(Understanding.isDue(feedback: feedback(8, after: last), lastUpdate: last, now: now.addingTimeInterval(3600)))
        XCTAssertTrue(Understanding.isDue(feedback: feedback(3, after: last), lastUpdate: last, now: now.addingTimeInterval(8 * 24 * 3600)))
        XCTAssertFalse(Understanding.isDue(feedback: feedback(2, after: last), lastUpdate: last, now: now.addingTimeInterval(30 * 24 * 3600)))
    }

    func testEvidenceShowsWhatWasSaidRepliedAndRated() {
        let messages = [
            StoredMessage(id: "u1", role: .user, content: "I don't want to go to the interview", face: nil, status: .ok, createdAt: now),
            StoredMessage(id: "a1", role: .assistant, content: "Saving time, or afraid of a no?", face: .honest, status: .ok, createdAt: now),
            StoredMessage(id: "u2", role: .user, content: "That's not what I meant", face: nil, status: .ok, createdAt: now),
            StoredMessage(id: "a2", role: .assistant, content: "Tell me, then.", face: .honest, status: .ok, createdAt: now)
        ]
        let rated = [Feedback(id: "f1", messageID: "a1", kind: .reply, rating: .bad, reasons: [.tooBlunt, .missedPoint], face: .honest, createdAt: now),
                     Feedback(id: "f2", messageID: "a2", kind: .session, rating: .good, reasons: [], face: .honest, createdAt: now)]
        let text = Understanding.evidence(feedback: rated, messages: messages, userNote: "Don't sugarcoat it", previous: "- Comfort first.")
        XCTAssertTrue(text.contains("Their own words to you (they come first):\nDon't sugarcoat it"))
        XCTAssertTrue(text.contains("Your previous note:\n- Comfort first."))
        XCTAssertTrue(text.contains("[Not quite (too blunt, missed the point)] They said: \"I don't want to go to the interview\". You replied: \"Saving time, or afraid of a no?\"."))
        XCTAssertTrue(text.contains("[Conversation helped] They said: \"That's not what I meant\"."))
        XCTAssertTrue(text.contains("What they said right after some of your replies:\n- \"That's not what I meant\""))
    }

    func testOnlyAShortListOfLinesIsKept() {
        XCTAssertNil(Understanding.parse("NONE"))
        XCTAssertNil(Understanding.parse("Nothing clear yet."))
        let many = (1...9).map { "- line \($0)" }.joined(separator: "\n")
        XCTAssertEqual(Understanding.parse("Here is the note:\n" + many)?.split(separator: "\n").count, 6)
        let long = "- " + String(repeating: "x", count: 300)
        XCTAssertEqual(Understanding.parse(long)?.count, Understanding.maxLineLength + 1)
    }

    func testTheirOwnWordsComeFirstThenTheNoteThenTheRatings() throws {
        let prompt = PromptBuilder.systemPrompt(persona: "P", face: .honest, style: [.tooPolite], userNote: "Don't sugarcoat it",
                                                understanding: "- Be direct about work.")
        let own = try XCTUnwrap(prompt.range(of: "In their own words (this comes first):\nDon't sugarcoat it"))
        let note = try XCTUnwrap(prompt.range(of: "What you have learned about talking with them (ways to talk, not things they said):\n- Be direct about work."))
        let rules = try XCTUnwrap(prompt.range(of: "From their ratings:"))
        XCTAssertTrue(own.lowerBound < note.lowerBound && note.lowerBound < rules.lowerBound)
        XCTAssertEqual(PromptBuilder.preferences(style: [], userNote: " ", understanding: nil), "")
    }

    func testNotesCanBeUndoneAndStartingOverKeepsTheirOwnWords() throws {
        let database = try AppDatabase.inMemory()
        try database.setDocument(.userNote, "Don't sugarcoat it", origin: .user)
        try database.replaceUnderstanding(with: "- first", now: now)
        try database.replaceUnderstanding(with: "- second", now: now.addingTimeInterval(1))
        XCTAssertEqual(try database.document(.understanding)?.content, "- second")
        XCTAssertEqual(try database.document(.understandingPrevious)?.content, "- first")
        try database.undoUnderstanding()
        XCTAssertEqual(try database.document(.understanding)?.content, "- first")
        XCTAssertNil(try database.document(.understandingPrevious))
        try database.addFeedback(messageID: nil, kind: .reply, rating: .bad, reasons: [.tooMuch], face: .honest)
        try database.forgetLearned()
        XCTAssertNil(try database.document(.understanding))
        XCTAssertTrue(try database.feedback().isEmpty)
        XCTAssertEqual(try database.document(.userNote)?.content, "Don't sugarcoat it")
        try database.setDocument(.userNote, "  ", origin: .user)
        XCTAssertNil(try database.document(.userNote), "empty text removes the note")
    }

    func testOldReasonsStillReadAndNotesTravelInFullBackups() throws {
        XCTAssertEqual(FeedbackReason(stored: "tooLong"), .tooMuch)
        XCTAssertEqual(FeedbackReason(stored: "tooSoft"), .tooPolite)
        XCTAssertNil(FeedbackReason(stored: "tooManyQuestions"))
        let source = try AppDatabase.inMemory()
        try source.setDocument(.userNote, "Don't sugarcoat it", origin: .user)
        try source.replaceUnderstanding(with: "- Be direct", now: now)
        let full = try BackupArchive.decode(try BackupArchive.encode(try source.backupContent()))
        XCTAssertEqual(full.documents.map(\.key), ["understanding", "user_note"])
        XCTAssertTrue(try source.backupContent(PackSelection()).documents.isEmpty)
        let target = try AppDatabase.inMemory()
        try target.replaceAll(with: full)
        XCTAssertEqual(try target.document(.userNote)?.content, "Don't sugarcoat it")
        XCTAssertEqual(try target.document(.understanding)?.origin, .model)
        try target.deleteEverything()
        XCTAssertNil(try target.document(.userNote))
    }

    func testTheBundledInstructionsExist() {
        XCTAssertTrue(Understanding.instructions().contains("NONE"))
    }
}
