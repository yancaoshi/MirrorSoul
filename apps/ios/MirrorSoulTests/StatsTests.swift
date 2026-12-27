import XCTest
@testable import MirrorSoul

final class StatsTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }
    private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }
    private func ledger(_ amount: Decimal, _ spend: SpendCategory = .food, income: Bool = false, account: String? = nil) -> RecordDraft {
        RecordDraft(category: .ledger, body: "x", data: LedgerData(amount: amount, income: income, spend: spend, account: account).json)
    }
    private func health(_ measures: Measure...) -> RecordDraft {
        RecordDraft(category: .health, body: "x", data: RecordData(measures: measures).json)
    }

    // MARK: Reading

    func testMeasuresDatesAndAccountsAreRead() throws {
        let now = day(2026, 12, 26, 10)
        let drafts = try LLMRecordClassifier.parse(#"""
        {"records":[
         {"category":"ledger","text":"Lunch 35","amount":35,"type":"expense","spend":"food","account":" Visa ","date":"2026-12-25"},
         {"category":"ledger","text":"Ramen","amount":1200,"type":"expense","spend":"food","date":"2026-12-26"},
         {"category":"health","text":"Blood pressure 128/82","measures":[{"name":"Systolic pressure","value":128,"unit":"mmHg","kind":"level"},{"name":"Diastolic pressure","value":82.5,"unit":"mmHg","kind":"level"},{"value":3},{"name":"bad","value":"many"}],"date":"2027-01-03"}]}
        """#, now: now)
        XCTAssertEqual(LedgerData.decode(drafts[0].data), LedgerData(amount: 35, spend: .food, account: "Visa"))
        XCTAssertEqual(drafts[0].occurredAt, day(2026, 12, 25, 10), "yesterday, at the same time of day")
        XCTAssertNil(drafts[1].occurredAt, "today is simply now")
        XCTAssertEqual(RecordData.decode(drafts[2].data)?.measures.map(\.value), [128, Decimal(string: "82.5")!], "unreadable measures are left out")
        XCTAssertNil(drafts[2].occurredAt, "never in the future")
    }

    func testNonsenseDatesAreIgnored() throws {
        for date in ["2026-02-30", "yesterday", "", "0001-01-01"] {
            let draft = try XCTUnwrap(LLMRecordClassifier.parse(#"{"records":[{"category":"ledger","text":"a","amount":1,"date":"\#(date)"}]}"#).first)
            XCTAssertNil(draft.occurredAt, date)
        }
    }

    func testAFixedCategoryWinsOverTheModels() throws {
        let drafts = try LLMRecordClassifier.parse(#"{"records":[{"category":"journal","text":"Lunch 35","amount":35}]}"#, into: .ledger)
        XCTAssertEqual(drafts.first?.category, .ledger)
        XCTAssertEqual(LedgerData.decode(drafts.first?.data)?.amount, 35)
    }

    func testThePromptIsFilledIn() {
        let known = KnownNames(entries: [])
        XCTAssertEqual(known.promptText, "")
        let prompt = LLMRecordClassifier.systemPrompt(category: .health, now: day(2026, 12, 26, 10))
        XCTAssertTrue(prompt.contains("2026-12-26 (Saturday), 10:00"))
        XCTAssertTrue(prompt.contains("in their health list"))
        XCTAssertFalse(prompt.contains("{{"))
    }

    func testWithoutTheModelTheWordsAreRead() async throws {
        let database = try AppDatabase.inMemory()
        let service = CaptureService(database: database, classifier: StubClassifier(result: .success([])))
        let saved = try await service.save("Lunch 35 with Visa", category: .ledger, source: .categoryInput)
        XCTAssertEqual(saved.first?.ledger, LedgerData(amount: 35, spend: .food, account: "Visa"))
    }

    func testARecordReadWithoutNumbersIsNotOfferedAgain() async throws {
        let database = try AppDatabase.inMemory()
        let service = CaptureService(database: database, classifier: StubClassifier(result: .success([RecordDraft(category: .health, body: "Headache at 3 pm")])))
        let saved = try await service.save("Headache at 3 pm")
        XCTAssertEqual(saved.first?.mayHoldUnreadNumbers, false)
    }

    func testADraftsOwnDayIsKept() throws {
        let database = try AppDatabase.inMemory()
        var draft = ledger(35)
        draft.occurredAt = day(2026, 12, 25)
        try database.add([draft, ledger(20)], source: .voice, now: day(2026, 12, 26))
        XCTAssertEqual(try database.entries().map(\.occurredAt), [day(2026, 12, 26), day(2026, 12, 25)])
    }

    func testKnownNamesAndUnreadNumbers() throws {
        let database = try AppDatabase.inMemory()
        try database.add([ledger(1, account: "Cash"), ledger(1, account: "Visa"), ledger(1, account: "Visa"),
                          health(Measure(name: "Weight", value: 68, unit: "kg", kind: .level))], source: .manual)
        let known = KnownNames(entries: try database.entries())
        XCTAssertEqual(known.accounts, ["Visa", "Cash"])
        XCTAssertEqual(known.measures, ["Weight (kg)"])
        for (text, holds) in [("Ran three kilometers", true), ("Weight 68", true), ("One of those tired days", false), ("Slept seven and a half hours", true)] {
            let entry = try XCTUnwrap(try database.add([RecordDraft(category: .health, body: text)], source: .manual).first)
            XCTAssertEqual(entry.mayHoldUnreadNumbers, holds, text)
        }
    }

    // MARK: Statistics

    func testSharesByUseAndAccount() throws {
        let database = try AppDatabase.inMemory()
        try database.add([ledger(30, account: "Visa"), ledger(50, .transport, account: "Visa"), ledger(5), ledger(100, income: true, account: "Checking")], source: .manual)
        let entries = try database.entries()
        XCTAssertEqual(Stats.bySpend(entries),
                       [StatShare(key: "transport", spent: 50), StatShare(key: "food", spent: 35)])
        XCTAssertEqual(Stats.byAccount(entries),
                       [StatShare(key: "Checking", spent: 0, earned: 100), StatShare(key: "Visa", spent: 80), StatShare(key: "", spent: 5)])
    }

    func testBloodPressureSharesAChartAndWeightDoesNot() throws {
        let database = try AppDatabase.inMemory()
        for d in 1...3 {
            try database.add([health(Measure(name: "Diastolic pressure", value: 80, unit: "mmHg", kind: .level), Measure(name: "Systolic pressure", value: 120, unit: "mmHg", kind: .level)),
                              health(Measure(name: "Weight", value: 68, unit: "kg", kind: .level)),
                              health(Measure(name: "Running distance", value: 5, unit: "km", kind: .sum))], source: .manual, occurredAt: day(2026, 12, d))
        }
        let groups = Stats.grouped(Stats.series(in: try database.entries()))
        XCTAssertEqual(groups.count, 3)
        XCTAssertEqual(groups.first { $0.count == 2 }?.map(\.name), ["Systolic pressure", "Diastolic pressure"])
        XCTAssertEqual(groups.first { $0[0].name == "Weight" }?[0].points.map(\.date), [day(2026, 12, 1), day(2026, 12, 2), day(2026, 12, 3)])
    }

    func testBucketsAreDaysOrMonths() {
        let values: [(date: Date, value: Decimal)] = [(day(2026, 12, 1, 8), 1), (day(2026, 12, 1, 20), 2), (day(2026, 12, 3), 4)]
        XCTAssertEqual(Stats.buckets(values, period: .month).map(\.total), [3, 4])
        XCTAssertEqual(Stats.buckets(values, period: .year).map(\.total), [7])
    }

    func testAMonthInProgressIsComparedWithTheSameDays() {
        let december = RecordPeriod.month.interval(containing: day(2026, 12, 5), calendar: calendar)
        let running = Stats.previous(of: december, period: .month, now: day(2026, 12, 5), calendar: calendar)
        XCTAssertEqual(running.interval, DateInterval(start: day(2026, 11, 1, 0), end: day(2026, 11, 6, 0)))
        XCTAssertTrue(running.isPartial)
        let last = Stats.previous(of: december, period: .month, now: day(2026, 12, 31), calendar: calendar)
        XCTAssertEqual(last.interval.end, day(2026, 12, 1, 0), "a shorter month ends where it ends")
        XCTAssertFalse(Stats.previous(of: december, period: .month, now: day(2027, 1, 5), calendar: calendar).isPartial)
    }
}
