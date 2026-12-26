import XCTest
@testable import MirrorSoul

final class CaptureServiceTests: XCTestCase {
    func testClassifiedDraftsAreSavedWithOneCaptureID() async throws {
        let database = try AppDatabase.inMemory()
        let service = CaptureService(database: database, classifier: StubClassifier(result: .success([
            RecordDraft(category: .ledger, body: "Lunch 35"),
            RecordDraft(category: .mood, body: "A bit left behind")
        ])))
        let saved = try await service.save("Lunch 35, felt a bit left behind")
        XCTAssertEqual(saved.map(\.category), [.ledger, .mood])
        XCTAssertEqual(Set(saved.compactMap(\.captureID)).count, 1)
        XCTAssertEqual(try database.counts()[.ledger], 1)
        XCTAssertEqual(try database.counts()[.mood], 1)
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

    func testExplicitCategorySkipsClassifier() async throws {
        let database = try AppDatabase.inMemory()
        let service = CaptureService(database: database, classifier: StubClassifier(result: .failure(StubError())))
        let saved = try await service.save("Groceries 128", category: .ledger, source: .categoryInput)
        XCTAssertEqual(saved.first?.category, .ledger)
        XCTAssertEqual(saved.first?.source, .categoryInput)
    }

    func testEmptyTextSavesNothing() async throws {
        let database = try AppDatabase.inMemory()
        let service = CaptureService(database: database, classifier: StubClassifier(result: .success([])))
        let saved = try await service.save("   ")
        XCTAssertTrue(saved.isEmpty)
        XCTAssertEqual(try database.entries().count, 0)
    }
}
