import XCTest
@testable import MirrorSoul

final class AppDatabaseTests: XCTestCase {
    func testEntriesFilterByCategoryNewestFirst() throws {
        let database = try AppDatabase.inMemory()
        try database.add([RecordDraft(category: .journal, body: "first")], source: .manual, now: Date(timeIntervalSince1970: 100))
        try database.add([RecordDraft(category: .journal, body: "second")], source: .manual, now: Date(timeIntervalSince1970: 200))
        try database.add([RecordDraft(category: .ledger, body: "35")], source: .voice, now: Date(timeIntervalSince1970: 300))

        XCTAssertEqual(try database.entries(in: .journal).map(\.body), ["second", "first"])
        XCTAssertEqual(try database.entries().count, 3)
        let counts = try database.counts()
        XCTAssertEqual(counts[.journal], 2)
        XCTAssertEqual(counts[.ledger], 1)
        XCTAssertEqual(counts[.health], 0)
    }

    func testUpdateMovesEntryToAnotherCategory() throws {
        let database = try AppDatabase.inMemory()
        let entry = try XCTUnwrap(try database.add([RecordDraft(category: .journal, body: "Read a book")], source: .manual).first)
        try database.updateEntry(id: entry.id, body: "Finished the book", category: .notes)
        let updated = try XCTUnwrap(try database.entry(id: entry.id))
        XCTAssertEqual(updated.category, .notes)
        XCTAssertEqual(updated.body, "Finished the book")
    }

    func testMessagesPersistInOrderAndLimitKeepsNewest() throws {
        let database = try AppDatabase.inMemory()
        for index in 0..<5 {
            try database.addMessage(role: .user, content: "m\(index)", face: .honest, now: Date(timeIntervalSince1970: TimeInterval(index)))
        }
        XCTAssertEqual(try database.messages().map(\.content), ["m0", "m1", "m2", "m3", "m4"])
        XCTAssertEqual(try database.messages(limit: 2).map(\.content), ["m3", "m4"])
    }

    func testDeleteEverythingKeepsCategories() throws {
        let database = try AppDatabase.inMemory()
        try database.add([RecordDraft(category: .health, body: "ok")], source: .manual)
        try database.addMessage(role: .user, content: "hi", face: nil)
        try database.deleteEverything()
        XCTAssertTrue(try database.entries().isEmpty)
        XCTAssertTrue(try database.messages().isEmpty)
        try database.add([RecordDraft(category: .health, body: "again")], source: .manual)
        XCTAssertEqual(try database.counts()[.health], 1)
    }

    func testRecordCanBeWrittenForAnEarlierDay() throws {
        let database = try AppDatabase.inMemory()
        let lastWeek = Date(timeIntervalSince1970: 1_000_000)
        let now = Date(timeIntervalSince1970: 2_000_000)
        let entry = try XCTUnwrap(try database.add([RecordDraft(category: .journal, body: "late note")], source: .manual,
                                                   occurredAt: lastWeek, now: now).first)
        XCTAssertEqual(entry.occurredAt, lastWeek)
        XCTAssertEqual(entry.createdAt, now)
        XCTAssertEqual(try database.entries(in: .journal).first?.occurredAt.dayKey, lastWeek.dayKey)
    }

    func testUUIDv7IsTimeOrdered() {
        let earlier = UUIDv7.make(date: Date(timeIntervalSince1970: 1_000))
        let later = UUIDv7.make(date: Date(timeIntervalSince1970: 2_000))
        XCTAssertLessThan(earlier, later)
        XCTAssertEqual(earlier.count, 36)
        XCTAssertEqual(Array(earlier)[14], "7")
    }
}
