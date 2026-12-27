import XCTest
@testable import MirrorSoul

final class FeedbackTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 2_000_000_000)
    private let day: TimeInterval = 24 * 3600

    private func item(_ reasons: [FeedbackReason], rating: FeedbackRating = .bad, daysAgo: Double = 1) -> Feedback {
        Feedback(id: UUID().uuidString, messageID: nil, kind: .reply, rating: rating, reasons: reasons, face: .honest,
                 createdAt: now.addingTimeInterval(-daysAgo * day))
    }

    func testAReasonBecomesAHabitOnlyAfterItWasGivenTwice() {
        XCTAssertEqual(StyleLearner.learned(from: [item([.tooMuch])], now: now), [])
        XCTAssertEqual(StyleLearner.learned(from: [item([.tooMuch]), item([.tooMuch, .tooGeneric])], now: now), [.tooMuch])
        // A good rating teaches nothing, even with a reason attached by mistake.
        XCTAssertEqual(StyleLearner.learned(from: [item([.tooMuch], rating: .good), item([.tooMuch])], now: now), [])
    }

    func testOldFeedbackFadesAndVeryOldIsForgotten() {
        XCTAssertEqual(StyleLearner.learned(from: [item([.tooMuch], daysAgo: 20), item([.tooMuch], daysAgo: 25)], now: now), [.tooMuch])
        XCTAssertEqual(StyleLearner.learned(from: [item([.tooMuch], daysAgo: 70), item([.tooMuch], daysAgo: 75)], now: now), [])
        XCTAssertEqual(StyleLearner.learned(from: [item([.tooMuch], daysAgo: 100), item([.tooMuch], daysAgo: 100), item([.tooMuch], daysAgo: 100)], now: now), [])
    }

    func testOppositeWishesNeverBothApply() {
        let soft = [item([.tooPolite]), item([.tooPolite]), item([.tooPolite])]
        let blunt = [item([.tooBlunt]), item([.tooBlunt])]
        XCTAssertEqual(StyleLearner.learned(from: soft + blunt, now: now), [.tooPolite])
        XCTAssertEqual(StyleLearner.learned(from: [item([.tooPolite]), item([.tooPolite]), item([.tooBlunt]), item([.tooBlunt])], now: now), [])
    }

    private func message(_ role: ChatRole, minutesAgo: Double, id: String = UUID().uuidString) -> StoredMessage {
        StoredMessage(id: id, role: role, content: "x", face: .honest, status: .ok, createdAt: now.addingTimeInterval(-minutesAgo * 60))
    }

    func testCheckInAsksAboutARealConversationAfterAPauseAndRarely() {
        let talk = [message(.user, minutesAgo: 40), message(.assistant, minutesAgo: 39), message(.user, minutesAgo: 38),
                    message(.assistant, minutesAgo: 37), message(.user, minutesAgo: 36), message(.assistant, minutesAgo: 35, id: "last")]
        XCTAssertEqual(CheckIn.target(messages: talk, lastAsked: nil, rated: [], now: now)?.id, "last")
        XCTAssertNil(CheckIn.target(messages: talk, lastAsked: now.addingTimeInterval(-day), rated: [], now: now), "asked yesterday")
        XCTAssertNil(CheckIn.target(messages: talk, lastAsked: nil, rated: ["last"], now: now), "already answered")
        XCTAssertNil(CheckIn.target(messages: talk, lastAsked: nil, rated: [], now: now.addingTimeInterval(-30 * 60)), "still talking")
        // Two replies today after a long break: too little to ask about.
        let short = [message(.assistant, minutesAgo: 600), message(.assistant, minutesAgo: 599),
                     message(.user, minutesAgo: 40), message(.assistant, minutesAgo: 39), message(.assistant, minutesAgo: 38)]
        XCTAssertNil(CheckIn.target(messages: short, lastAsked: nil, rated: [], now: now))
    }

    func testFeedbackIsStoredReplacedAndOutlivesItsMessage() throws {
        let database = try AppDatabase.inMemory()
        let reply = try database.addMessage(role: .assistant, content: "Mm.", face: .gentle)
        // Distinct times: rows written in the same millisecond have no defined order.
        try database.addFeedback(messageID: reply.id, kind: .reply, rating: .bad, reasons: [.tooMuch, .tooGeneric], face: .gentle, now: now)
        try database.addFeedback(messageID: reply.id, kind: .reply, rating: .good, reasons: [], face: .gentle, now: now.addingTimeInterval(1))
        try database.addFeedback(messageID: reply.id, kind: .session, rating: .okay, reasons: [], face: .gentle, now: now.addingTimeInterval(2))
        XCTAssertEqual(try database.feedback().map(\.rating), [.good, .okay])
        try database.deleteMessage(id: reply.id)
        XCTAssertEqual(try database.feedback().map(\.messageID), [nil, nil], "what was learned stays after the message goes")
        try database.deleteFeedback()
        XCTAssertTrue(try database.feedback().isEmpty)
    }

    func testFeedbackTravelsInFullBackupsOnly() throws {
        let source = try AppDatabase.inMemory()
        let reply = try source.addMessage(role: .assistant, content: "Here.", face: .honest)
        try source.addFeedback(messageID: reply.id, kind: .reply, rating: .bad, reasons: [.notSincere], face: .honest)
        let full = try BackupArchive.decode(try BackupArchive.encode(try source.backupContent()))
        XCTAssertEqual(full.feedback.count, 1)
        XCTAssertTrue(try source.backupContent(PackSelection()).feedback.isEmpty)
        let target = try AppDatabase.inMemory()
        try target.replaceAll(with: full)
        XCTAssertEqual(try target.feedback().first?.reasons, [.notSincere])
        XCTAssertEqual(try target.feedback().first?.messageID, reply.id)
    }

    func testLearnedStyleBecomesItsOwnPromptLayer() {
        let prompt = PromptBuilder.systemPrompt(persona: "P", face: .honest, style: [.tooMuch, .notSincere])
        XCTAssertTrue(prompt.hasSuffix("From their ratings:\n- \(FeedbackReason.tooMuch.promptNote)\n- \(FeedbackReason.notSincere.promptNote)"),
                      "preferences must come last, or the model ignores them")
        XCTAssertLessThan(prompt.range(of: "## Memory")!.lowerBound, prompt.range(of: "## This user's preferences")!.lowerBound)
        XCTAssertFalse(PromptBuilder.systemPrompt(persona: "P", face: .honest).contains("preferences"))
    }
}
