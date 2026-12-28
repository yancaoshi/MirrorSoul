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
            try database.add([RecordDraft(category: .todo, body: words, data: data.json)], source: .manual)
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
        let ringing = Set(try database.entries().filter { $0.body == "rent" }.map(\.id))
        XCTAssertEqual(ReminderScheduler.requests(for: try database.entries(), hidesText: false, alarms: ringing, now: now).map(\.content.body), ["call mom"],
                       "what rings as an alarm doesn't come as a notification too")
        for index in 0..<80 { try add("\(index)", ReminderData(due: date(12, 28))) }
        XCTAssertEqual(ReminderScheduler.requests(for: try database.entries(), hidesText: false, now: now).count, 64)
    }

    func testTickingMovesARepeatingOneAndEndsAOneOff() {
        let now = date(12, 26, 10)
        var once = ReminderData(due: date(12, 26))
        once.tick(now: now)
        XCTAssertTrue(once.done)
        once.tick(now: now)
        XCTAssertFalse(once.done)
        var weekly = ReminderData(due: date(12, 5), repeats: .weekly)
        weekly.tick(now: now)
        XCTAssertEqual(weekly.due, date(1, 2, year: 2027))
        XCTAssertFalse(weekly.done)
        var early = ReminderData(due: date(12, 27), repeats: .daily)
        early.tick(now: now)
        XCTAssertEqual(early.due, date(12, 28))
    }

    func testOneTickedEarlyStaysSilentUntilItsNextTime() {
        let now = date(12, 26, 10)
        XCTAssertEqual(Ring.of(ReminderData(due: date(12, 27), repeats: .daily), now: now), .repeating(.daily, from: date(12, 27)))
        XCTAssertEqual(Ring.of(ReminderData(due: date(12, 1), repeats: .daily), now: now), .repeating(.daily, from: date(12, 1)))
        guard case .fixed(let dates)? = Ring.of(ReminderData(due: date(12, 28), repeats: .daily), now: now) else { return XCTFail("must not ring on the 27th") }
        XCTAssertEqual(dates.first, date(12, 28))
        XCTAssertEqual(dates.count, Ring.ahead)
        XCTAssertNil(Ring.of(ReminderData(), now: now))
        XCTAssertNil(Ring.of(ReminderData(due: date(12, 1)), now: now))
    }

    func testAlarmPlansRepeatByWeekdayOrAreSetAhead() throws {
        let database = try AppDatabase.inMemory()
        let now = date(12, 26, 10)
        func plans(_ data: ReminderData, hidesText: Bool = false) throws -> [AlarmScheduler.Plan] {
            try database.deleteEverything()
            try database.add([RecordDraft(category: .todo, body: "wake up", data: data.json)], source: .manual)
            return AlarmScheduler.plans(for: try database.entries(), hidesText: hidesText, now: now)
        }
        XCTAssertEqual(try plans(ReminderData(due: date(12, 27), alarm: true)).map(\.schedule), [.fixed(date(12, 27))])
        // Dec 28, 2026 is a Monday.
        XCTAssertEqual(try plans(ReminderData(due: date(12, 28), repeats: .weekly, alarm: true)).map(\.schedule),
                       [.relative(.init(time: .init(hour: 9, minute: 0), repeats: .weekly([.monday])))])
        let monthly = try plans(ReminderData(due: date(12, 1), repeats: .monthly, alarm: true))
        XCTAssertEqual(monthly.count, 6)
        XCTAssertEqual(monthly.first?.schedule, .fixed(date(1, 1, year: 2027)))
        XCTAssertTrue(try plans(ReminderData(due: date(12, 27))).isEmpty, "a plain one is a notification")
        XCTAssertTrue(try plans(ReminderData(due: date(12, 27), done: true, alarm: true)).isEmpty)
        XCTAssertNotEqual(try plans(ReminderData(due: date(12, 27), alarm: true), hidesText: true).first?.title, "wake up")
        let entries = try database.entries()
        XCTAssertEqual(AlarmScheduler.plans(for: entries, hidesText: false, now: now), AlarmScheduler.plans(for: entries, hidesText: false, now: now))
    }

    func testSectionsKeepOverdueUnderTodayAndTimelessApart() throws {
        let database = try AppDatabase.inMemory()
        let now = date(12, 26, 10)
        for (words, data) in [("late", ReminderData(due: date(12, 20))), ("tonight", ReminderData(due: date(12, 26, 20))),
                              ("tomorrow", ReminderData(due: date(12, 27))), ("someday", ReminderData()), ("done", ReminderData(done: true))] {
            try database.add([RecordDraft(category: .todo, body: words, data: data.json)], source: .manual)
        }
        let sections = TodoView.Sections(try database.entries(), now: now)
        XCTAssertEqual(sections.today.map(\.body), ["late", "tonight"])
        XCTAssertEqual(sections.upcoming.map(\.body), ["tomorrow"])
        XCTAssertEqual(sections.anytime.map(\.body), ["someday"])
        XCTAssertEqual(sections.done.map(\.body), ["done"])
        XCTAssertEqual(ReminderData(due: date(12, 1), repeats: .daily).shownDate(now: now), date(12, 26), "its latest time, not the first")
    }

    func testAnOlderRecordWithoutTheNewFieldsIsStillRead() {
        XCTAssertEqual(ReminderData.decode(#"{"due":0,"repeats":"daily","done":false}"#),
                       ReminderData(due: Date(timeIntervalSinceReferenceDate: 0), repeats: .daily))
    }
}
