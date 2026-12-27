import XCTest
@testable import MirrorSoul

final class LedgerTests: XCTestCase {
    func testAmountIsTheMoneyNotTheDateOrTheCount() {
        XCTAssertEqual(LedgerData.amount(in: "Lunch 35, noodles with Sam"), 35)
        XCTAssertEqual(LedgerData.amount(in: "Coffee 28.5"), Decimal(string: "28.5"))
        XCTAssertEqual(LedgerData.amount(in: "Dinner on the 3rd with 2 friends, 120 dollars"), 120)
        XCTAssertEqual(LedgerData.amount(in: "€1,280 for a jacket"), 1280)
        XCTAssertEqual(LedgerData.amount(in: "paid $12 for coffee at 3pm"), 12)
        XCTAssertNil(LedgerData.amount(in: "Spent a lot today"))
        XCTAssertNil(LedgerData.amount(in: "Met 4 people at 3pm"))
    }

    func testCategoryAndIncomeAreReadFromTheWords() {
        XCTAssertEqual(LedgerData.parse("Taxi home 46").spend, .transport)
        XCTAssertEqual(LedgerData.parse("Rent 3200").spend, .home)
        XCTAssertEqual(LedgerData.parse("Movie 80").spend, .fun)
        XCTAssertEqual(LedgerData.parse("something 5").spend, .other)
        let pay = LedgerData.parse("Got paid 9000")
        XCTAssertTrue(pay.income)
        XCTAssertEqual(pay.amount, 9000)
    }

    func testTheModelsColumnsAreKeptAndEditsAreRead() throws {
        let drafts = try LLMRecordClassifier.parse(
            #"{"records":[{"category":"ledger","text":"Taxi 46","amount":46.5,"type":"expense","spend":"transport"},{"category":"mood","text":"Tired","amount":3}]}"#)
        XCTAssertEqual(LedgerData.decode(drafts[0].data), LedgerData(amount: Decimal(string: "46.5"), income: false, spend: .transport))
        XCTAssertNil(drafts[1].data, "only ledger records carry columns")

        let database = try AppDatabase.inMemory()
        let entry = try XCTUnwrap(try database.add([drafts[0]], source: .voice).first)
        XCTAssertEqual(try database.entry(id: entry.id)?.ledger.amount, Decimal(string: "46.5"))
        try database.updateEntry(id: entry.id, body: "Taxi 46", category: .ledger,
                                 data: LedgerData(amount: 50, spend: .fun).json)
        XCTAssertEqual(try database.entry(id: entry.id)?.ledger, LedgerData(amount: 50, spend: .fun))
        try database.updateEntry(id: entry.id, body: "Lunch 20", category: .ledger)
        XCTAssertEqual(try database.entry(id: entry.id)?.ledger, LedgerData(amount: 20, spend: .food), "no columns: read the words")
    }

    func testTotalsKeepSpendingAndIncomeApart() throws {
        let database = try AppDatabase.inMemory()
        try database.add(["Lunch 35", "Taxi 0.1", "Taxi 0.2", "Salary 100"].map { RecordDraft(category: .ledger, body: $0) }, source: .manual)
        let entries = try database.entries(in: .ledger)
        XCTAssertEqual(entries.spent, Decimal(string: "35.3"), "decimals add exactly")
        XCTAssertEqual(entries.earned, 100)
    }

    func testPeriodsCoverWholeWeeksMonthsAndYears() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        calendar.firstWeekday = 2
        let christmas = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 15)))
        func day(_ y: Int, _ m: Int, _ d: Int) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: d))! }
        let week = RecordPeriod.week.interval(containing: christmas, calendar: calendar)
        XCTAssertEqual(week.start, day(2026, 12, 21))
        XCTAssertEqual(week.end, day(2026, 12, 28))
        XCTAssertEqual(RecordPeriod.month.interval(containing: christmas, calendar: calendar).end, day(2027, 1, 1))
        XCTAssertEqual(RecordPeriod.year.interval(containing: christmas, calendar: calendar).start, day(2026, 1, 1))
    }
}
