import GRDB
import XCTest
@testable import MirrorSoul

final class TagTests: XCTestCase {
    func testOldCategoriesBecomeTagsAndNothingIsLost() throws {
        let queue = try DatabaseQueue()
        try AppDatabase.migrator.migrate(queue, upTo: "v5-had-photo")
        try queue.write { db in
            for key in RecordCategory.retired.keys {
                try db.execute(sql: "INSERT OR IGNORE INTO categories (id, key, name, icon, origin, sort, created_at) VALUES (?, ?, ?, 'x', 'builtin', 0, 0)", arguments: [key, key, key])
            }
            for (index, key) in (["journal", "reminders"] + RecordCategory.retired.keys.sorted()).enumerated() {
                try db.execute(sql: """
                    INSERT INTO entries (id, category_id, body, occurred_at, tz_offset_min, source, created_at, updated_at) VALUES (?, ?, ?, ?, 0, 'manual', 0, 0)
                    """, arguments: ["\(index)", key, key, index])
            }
        }
        let database = try AppDatabase(queue)
        let entries = Dictionary(uniqueKeysWithValues: try database.entries().map { ($0.body, $0) })
        XCTAssertEqual(entries.count, 7)
        XCTAssertEqual(entries["journal"]?.tags, [])
        XCTAssertEqual(entries["reminders"]?.category, .todo)
        for (key, target) in RecordCategory.retired {
            XCTAssertEqual(entries[key]?.category, target.category, key)
            XCTAssertEqual(entries[key]?.tags, [target.tag], key)
        }
    }

    func testABackupFromBeforeTagsIsConvertedToo() throws {
        let source = try AppDatabase.inMemory()
        try source.add([RecordDraft(category: .notes, body: "Dune")], source: .manual)
        var content = try source.backupContent()
        content.entries[0].category = "books"
        content.entries[0].tags = nil
        let target = try AppDatabase.inMemory()
        try target.replaceAll(with: content)
        let entry = try XCTUnwrap(try target.entries().first)
        XCTAssertEqual(entry.category, .notes)
        XCTAssertEqual(entry.tags, ["Books"])
    }

    func testTagsAreTidiedEditedAndTravelInABackup() throws {
        XCTAssertEqual(Tags.clean([" #Music ", "music", "", "Work"]), ["Music", "Work"])
        XCTAssertEqual(Tags.clean((0..<20).map(String.init)).count, Tags.maxPerRecord)
        let database = try AppDatabase.inMemory()
        let entry = try XCTUnwrap(try database.add([RecordDraft(category: .notes, body: "Blue Train", tags: ["Music"])], source: .manual).first)
        XCTAssertEqual(try database.entry(id: entry.id)?.tags, ["Music"])
        try database.updateEntry(id: entry.id, body: "Blue Train", category: .notes)
        XCTAssertEqual(try database.entry(id: entry.id)?.tags, ["Music"], "not mentioned = not changed")
        let copy = try AppDatabase.inMemory()
        try copy.replaceAll(with: try database.backupContent())
        XCTAssertEqual(try copy.entries(), try database.entries())
        try database.updateEntry(id: entry.id, body: "Blue Train", category: .notes, tags: [])
        XCTAssertEqual(try database.entry(id: entry.id)?.tags, [])
    }

    func testAShelfGathersItsTagsFromEveryCategory() throws {
        let database = try AppDatabase.inMemory()
        try database.add([RecordDraft(category: .notes, body: "a", tags: ["Movies"]), RecordDraft(category: .journal, body: "b", tags: ["shows"]),
                          RecordDraft(category: .notes, body: "c", tags: ["Books"])], source: .manual)
        let scope = RecordScope.shelf(Shelf(name: "Watching", tags: ["Movies", "Shows"]))
        XCTAssertEqual(Set(try scope.entries(in: database).map(\.body)), ["a", "b"])
        XCTAssertEqual(scope.addsTags, ["Movies"])
        XCTAssertEqual(try RecordScope.tag("books").entries(in: database).map(\.body), ["c"])
        XCTAssertEqual(try RecordScope.everything.entries(in: database).count, 3)
    }

    func testAPlaceIsSuggestedOnceForAnOftenUsedTag() throws {
        let database = try AppDatabase.inMemory()
        var list = ShelfList()
        func add(_ count: Int) throws { try database.add((0..<count).map { RecordDraft(category: .notes, body: "\($0)", tags: ["Music"]) }, source: .manual) }
        try add(ShelfList.suggestAt - 1)
        XCTAssertNil(list.suggestion(in: try database.entries()))
        try add(1)
        XCTAssertEqual(list.suggestion(in: try database.entries()), "Music")
        list.declined = ["music"]
        XCTAssertNil(list.suggestion(in: try database.entries()))
        list = ShelfList(shelves: [Shelf(name: "Songs", tags: ["Music"])])
        XCTAssertNil(list.suggestion(in: try database.entries()))
        XCTAssertEqual(ShelfList.decode(list.json), list)
    }
}
