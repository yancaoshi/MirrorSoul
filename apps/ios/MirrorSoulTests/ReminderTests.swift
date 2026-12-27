import UserNotifications
import XCTest
@testable import MirrorSoul

final class ReminderTests: XCTestCase {
    private func date(_ m: Int, _ d: Int, _ h: Int = 9, year: Int = 2026) -> Date {
        Calendar.current.date(from: DateComponents(year: year, month: m, day: d, hour: h))!
    }

    func testTheModelsTimeIsReadAndNeverGuessed() throws {
        let now = date(12, 26, 10)
        func read(_ remind: String) throws -> ReminderData {
            let reply = #"{"records":[{"category":"reminders","text":"x","date":"2026-12-25"\#(remind)}]}"#
            let draft = try XCTUnwrap(LLMRecordClassifier.parse(reply, now: now).first)
            XCTAssertNil(draft.occurredAt)
            return try XCTUnwrap(ReminderData.decode(draft.data))
        }
        XCTAssertEqual(try read(#","remind":{"at":"2027-01-01 09:00","repeat":"monthly"}"#),
                       ReminderData(due: date(1, 1, year: 2027), repeats: .monthly))
        XCTAssertNil(try read("").due)
        XCTAssertNil(try read(#","remind":{"at":"2026-12-01 09:00","repeat":"none"}"#).due, "a one-off in the past")
        XCTAssertNil(try read(#","remind":{"at":"tomorrow","repeat":"hourly"}"#).due)
        XCTAssertNotNil(try read(#","remind":{"at":"2026-12-01 09:00","repeat":"weekly"}"#).due)
    }

    func testNextTime() {
        let now = date(12, 26, 10)
        XCTAssertEqual(ReminderData(due: date(12, 27)).next(after: now), date(12, 27))
        XCTAssertNil(ReminderData(due: date(12, 25)).next(after: now))
        XCTAssertNil(ReminderData(due: date(12, 27), done: true).next(after: now))
        XCTAssertEqual(ReminderData(due: date(12, 1), repeats: .monthly).next(after: now), date(1, 1, year: 2027))
        XCTAssertEqual(ReminderData(due: date(12, 25), repeats: .daily).next(after: now), date(12, 27))
    }

    func testOnlyOpenRemindersRingAndLockHidesTheWords() throws {
        let database = try AppDatabase.inMemory()
        let now = date(12, 26, 10)
        func add(_ words: String, _ data: ReminderData) throws {
            try database.add([RecordDraft(category: .reminders, body: words, data: data.json)], source: .manual)
        }
        try add("rent", ReminderData(due: date(1, 1, year: 2027), repeats: .monthly))
        try add("call mom", ReminderData(due: date(12, 27)))
        try add("done", ReminderData(due: date(12, 28), done: true))
        try add("no time", ReminderData())
        let requests = ReminderScheduler.requests(for: try database.entries(), hidesText: false, now: now)
        XCTAssertEqual(requests.map(\.content.body), ["call mom", "rent"])
        let monthly = try XCTUnwrap(requests.last?.trigger as? UNCalendarNotificationTrigger)
        XCTAssertTrue(monthly.repeats)
        XCTAssertEqual(monthly.dateComponents.day, 1)
        XCTAssertNil(monthly.dateComponents.month)
        let hidden = ReminderScheduler.requests(for: try database.entries(), hidesText: true, now: now)
        XCTAssertFalse(hidden.contains { $0.content.body.contains("rent") })
        for index in 0..<80 { try add("\(index)", ReminderData(due: date(12, 28))) }
        XCTAssertEqual(ReminderScheduler.requests(for: try database.entries(), hidesText: false, now: now).count, 64)
    }
}
