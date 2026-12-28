import XCTest
@testable import MirrorSoul

@MainActor
final class ImportTests: XCTestCase {
    private let fileDate = Date(timeIntervalSince1970: 1_000_000)
    private func read(_ text: String, _ name: String) throws -> [ImportedRecord] {
        try JournalImport.read(Data(text.utf8), name: name, fileDate: fileDate)
    }
    private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0) -> Date {
        Calendar.current.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    func testADiaryIsSplitAtItsDates() throws {
        let records = try read("# My diary\n\n## 2024-05-01\nWalked.\n\nThen slept.\n\n**2024-05-02 21:30**\nRain.", "diary.md")
        XCTAssertEqual(records, [ImportedRecord(body: "Walked.\n\nThen slept.", date: day(2024, 5, 1)),
                                 ImportedRecord(body: "Rain.", date: day(2024, 5, 2, 21, 30))])
    }

    func testASingleNoteTakesItsDateFromTheNameOrTheFile() throws {
        XCTAssertEqual(try read("It rained in 2020.", "2023-11-02 Rain.txt").first?.date, day(2023, 11, 2))
        XCTAssertEqual(try read("---\ndate: 2022-02-03 08:15\n---\nHello", "x.md"), [ImportedRecord(body: "Hello", date: day(2022, 2, 3, 8, 15))])
        XCTAssertEqual(try read("Call me in May.", "note.txt"), [ImportedRecord(body: "Call me in May.", date: fileDate, hasDate: false)])
    }

    func testDayOne() throws {
        let json = #"{"entries":[{"creationDate":"2020-06-01T20:15:00Z","text":"![](dayone-moment:\/\/AB)\n\nGreat day\\. Really\\!"},{"creationDate":"bad","text":"x"}]}"#
        XCTAssertEqual(try read(json, "Journal.json"), [ImportedRecord(body: "Great day. Really!", date: Date(timeIntervalSince1970: 1_591_042_500))])
        XCTAssertThrowsError(try read(#"{"hello":1}"#, "x.json"))
    }

    func testSpendingTables() throws {
        let records = try read("Date;Description;Category;Amount;Account\n04/03/2024;Salary;;3.800,00;Bank\n25/03/2024;\"Lunch; big\";Food;-35,50;Visa\n", "m.csv")
        XCTAssertEqual(records.map(\.date), [day(2024, 3, 4), day(2024, 3, 25)], "25/03 shows that the day comes first")
        XCTAssertEqual(records.map(\.ledger), [LedgerData(amount: 3800, income: true, account: "Bank"),
                                               LedgerData(amount: Decimal(string: "35.5"), spend: .food, account: "Visa")])
        XCTAssertEqual(records.last?.body, "Lunch; big")
        XCTAssertThrowsError(try read("a,b\n1,2\n", "x.csv")) { XCTAssertEqual($0 as? JournalImport.Failure, .missingColumns) }
    }

    func testNumbers() {
        for (text, value) in [("1,280.50", "1280.5"), ("1.280,50", "1280.5"), ("$12", "12"), ("(35)", "-35"), ("-3,800", "-3800"), ("12,5", "12.5")] {
            XCTAssertEqual(JournalImport.number(text), Decimal(string: value), text)
        }
        XCTAssertNil(JournalImport.number("n/a"))
    }

    func testZipFilesAndDamagedOnes() throws {
        // zip of "a.md"
        let zip = Data(base64Encoded: "UEsDBAoAAAAAAJJam12ZN4ynFQAAABUAAAAEABwAYS5tZFVUCQAD0zoxa9M6MWt1eAsAAQT1AQAABAAAAAAjIDIwMjQtMDEtMDEKSW4gYSB6aXBQSwECHgMKAAAAAACSWptdmTeMpxUAAAAVAAAABAAYAAAAAAABAAAApIEAAAAAYS5tZFVUBQAD0zoxa3V4CwABBPUBAAAEAAAAAFBLBQYAAAAAAQABAEoAAABTAAAAAAA=")!
        XCTAssertEqual(try JournalImport.read(zip, name: "x.zip", fileDate: fileDate), [ImportedRecord(body: "In a zip", date: day(2024, 1, 1))])
        XCTAssertThrowsError(try JournalImport.read(zip.prefix(60), name: "x.zip", fileDate: fileDate))
        XCTAssertThrowsError(try JournalImport.read(Data([0x50, 0x4B, 3, 4]) + Data(repeating: 0xFF, count: 400), name: "x.zip", fileDate: fileDate))
    }

    func testImportingTwiceAddsNothingAndUndoRemovesOnlyTheImport() throws {
        let name = "import-" + UUID().uuidString
        let model = AppModel(database: try AppDatabase.inMemory(), defaults: UserDefaults(suiteName: name)!, keychain: KeychainStore(service: name))
        try model.database.add([RecordDraft(category: .journal, body: "mine")], source: .manual)
        let records = try read("2024-05-01\nWalked.\n2024-05-02\nRain.", "d.txt")
        let first = try model.importRecords(records, into: .journal)
        XCTAssertEqual(first.added, 2)
        XCTAssertEqual(try model.importRecords(records, into: .journal), AppModel.ImportResult(ids: [], alreadyHere: 2))
        XCTAssertEqual(try model.database.entries().last?.occurredAt, day(2024, 5, 1))
        model.undoImport(first)
        XCTAssertEqual(try model.database.entries().map(\.body), ["mine"])
    }
}
