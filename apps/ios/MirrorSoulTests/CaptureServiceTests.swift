import XCTest
@testable import MirrorSoul

final class CaptureServiceTests: XCTestCase {
    func testClassifiedDraftsAreSavedWithOneCaptureID() async throws {
        let database = try AppDatabase.inMemory()
        let service = CaptureService(database: database, classifier: StubClassifier(result: .success([
            RecordDraft(category: .ledger, body: "Lunch 35"),
            RecordDraft(category: .health, body: "A bit left behind")
        ])))
        let saved = try await service.save("Lunch 35, felt a bit left behind")
        XCTAssertEqual(saved.map(\.category), [.ledger, .health])
        XCTAssertEqual(Set(saved.compactMap(\.captureID)).count, 1)
        XCTAssertEqual(try database.counts()[.ledger], 1)
        XCTAssertEqual(try database.counts()[.health], 1)
    }

    func testClassifierFailureKeepsTextInJournal() async throws {
        let database = try AppDatabase.inMemory()
        let service = CaptureService(database: database, classifier: StubClassifier(result: .failure(StubError())))
        let saved = try await service.save("  Slept badly again  ")
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved.first?.category, .journal)
        XCTAssertEqual(saved.first?.body, "Slept badly again")
    }

    func testSlowClassifierTimesOutToJournal() async throws {
        let database = try AppDatabase.inMemory()
        let service = CaptureService(database: database,
                                     classifier: StubClassifier(result: .success([RecordDraft(category: .ledger, body: "x")]), delay: 2),
                                     timeout: 0.2)
        let saved = try await service.save("Metro 4")
        XCTAssertEqual(saved.first?.category, .journal)
    }

    func testExplicitCategoryKeepsTheWordsWhenTheModelFails() async throws {
        let database = try AppDatabase.inMemory()
        let service = CaptureService(database: database, classifier: StubClassifier(result: .failure(StubError())))
        let saved = try await service.save("Groceries 128", category: .ledger, source: .categoryInput)
        XCTAssertEqual(saved.first?.category, .ledger)
        XCTAssertEqual(saved.first?.source, .categoryInput)
    }

    func testReadingSavesNothingUntilKept() async throws {
        let database = try AppDatabase.inMemory()
        let service = CaptureService(database: database, classifier: StubClassifier(result: .success([
            RecordDraft(category: .ledger, body: "Lunch 35"), RecordDraft(category: .journal, body: "Noodles with Sam")
        ])))
        let drafts = await service.read("Lunch 35, noodles with Sam")
        XCTAssertEqual(drafts.count, 2)
        XCTAssertEqual(try database.entries().count, 0)
        try service.keep([drafts[0]], source: .voice)
        XCTAssertEqual(try database.entries().map(\.body), ["Lunch 35"])
    }

    func testOnlyWhatCanBeReadWronglyIsReviewed() {
        let note = RecordDraft(category: .journal, body: "Long day", data: RecordData().json)
        XCTAssertFalse(CaptureService.needsReview([note]))
        XCTAssertTrue(CaptureService.needsReview([note, note]))
        XCTAssertTrue(CaptureService.needsReview([RecordDraft(category: .ledger, body: "Lunch 35")]))
        XCTAssertTrue(CaptureService.needsReview([RecordDraft(category: .health, body: "68 kg", data: RecordData(measures: [
            Measure(name: "Weight", value: 68, unit: "kg", kind: .level)]).json)]))
        var earlier = note
        earlier.occurredAt = Date(timeIntervalSince1970: 0)
        XCTAssertTrue(CaptureService.needsReview([earlier]))
    }

    func testEmptyTextSavesNothing() async throws {
        let database = try AppDatabase.inMemory()
        let service = CaptureService(database: database, classifier: StubClassifier(result: .success([])))
        let saved = try await service.save("   ")
        XCTAssertTrue(saved.isEmpty)
        XCTAssertEqual(try database.entries().count, 0)
    }
}
