import XCTest
@testable import MirrorSoul

final class TodoChangeTests: XCTestCase {
    private let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 10))!
    private func date(_ d: Int, _ h: Int, _ m: Int = 0) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: m))!
    }

    private func setUpTodos() throws -> (AppDatabase, OpenTodos) {
        let database = try AppDatabase.inMemory()
        for (words, data) in [("Wake up", ReminderData(due: date(27, 6, 50), alarm: true)), ("Call mom", ReminderData(due: date(28, 19))),
                              ("Buy batteries", ReminderData()), ("Old one", ReminderData(done: true))] {
            try database.add([RecordDraft(category: .todo, body: words, data: data.json)], source: .manual)
        }
        return (database, OpenTodos(try database.entries(), now: now))
    }

    private func read(_ record: String, _ todos: OpenTodos) throws -> RecordDraft {
        try XCTUnwrap(LLMRecordClassifier.parse(#"{"records":[\#(record)]}"#, todos: todos, now: now).first)
    }

    func testOnlyOpenOnesAreNumberedSoonestFirst() throws {
        let (_, todos) = try setUpTodos()
        XCTAssertEqual(todos.entries.map(\.body), ["Wake up", "Call mom", "Buy batteries"])
        XCTAssertTrue(todos.promptText.contains("1. Wake up | 2026-12-27 06:50, alarm"))
        XCTAssertNil(todos.at(0)); XCTAssertNil(todos.at(4))
        XCTAssertEqual(OpenTodos().promptText, "")
    }

    func testMovingFinishingAndCancelling() throws {
        let (database, todos) = try setUpTodos()
        let service = CaptureService(database: database, classifier: LLMRecordClassifier(client: StubClient(reply: .success("")), config: { nil }))
        func save(_ record: String) throws -> [RecordEntry] {
            let shown = try read(record, todos).preview(now: now)
            return try service.keep([RecordDraft(category: shown.category, body: shown.body, data: shown.data, tags: shown.tags,
                                                 change: shown.change, changedID: shown.id)], source: .voice)
        }
        let moved = try XCTUnwrap(save(#"{"category":"todo","change":"edit","todo":[1],"remind":{"at":"2026-12-27 07:00"}}"#).first)
        XCTAssertEqual(moved.reminder, ReminderData(due: date(27, 7), alarm: true), "still an alarm")
        XCTAssertEqual(moved.body, "Wake up")
        XCTAssertEqual(try database.entries(in: .todo).count, 4, "changed, not added")
        XCTAssertTrue(try XCTUnwrap(save(#"{"category":"todo","change":"done","todo":[3]}"#).first).reminder.done)
        XCTAssertTrue(try save(#"{"category":"todo","change":"cancel","todo":[2]}"#).isEmpty)
        XCTAssertEqual(Set(try database.entries(in: .todo).map(\.body)), ["Wake up", "Buy batteries", "Old one"])
    }

    func testAnUnknownNumberIsNeverGuessed() throws {
        let (_, todos) = try setUpTodos()
        XCTAssertThrowsError(try LLMRecordClassifier.parse(#"{"records":[{"category":"todo","change":"cancel","todo":[9]}]}"#, todos: todos, now: now))
        XCTAssertNil(try read(#"{"category":"todo","change":"edit","todo":[],"text":"x"}"#, todos).change)
    }

    func testPickingAnotherOneKeepsItsDay() throws {
        let (_, todos) = try setUpTodos()
        let change = try XCTUnwrap(read(#"{"category":"todo","change":"edit","todo":[1,2],"remind":{"at":"2026-12-27 08:00"}}"#, todos).change)
        XCTAssertEqual(change.applied(to: todos.entries[0]).reminder.due, date(27, 8))
        XCTAssertEqual(change.applied(to: todos.entries[1]).reminder.due, date(28, 8))
    }
}
