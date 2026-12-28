import XCTest
@testable import MirrorSoul

final class BackupTests: XCTestCase {
    private let passphrase = "夜里的灯-correct horse"

    private func sampleDatabase() throws -> AppDatabase {
        let database = try AppDatabase.inMemory()
        let message = try database.addMessage(role: .user, content: "I'm so tired\nreally, très", face: .gentle, now: Date(timeIntervalSince1970: 1_000))
        try database.addMessage(role: .assistant, content: "**Here**.", face: .gentle, now: Date(timeIntervalSince1970: 1_001))
        try database.add([RecordDraft(category: .journal, body: "line one\nline two 🌙")], source: .chat, sourceMessageID: message.id, now: Date(timeIntervalSince1970: 2_000))
        try database.add([RecordDraft(category: .ledger, body: "Lunch 35")], source: .manual, now: Date(timeIntervalSince1970: 900_000))
        return database
    }

    private let settings = BackupContent.Settings(hue: 0.3, brightness: "dark", face: "gentle", providerId: "p", baseUrl: "https://x", model: "m")

    func testFullRoundTripIntoAnEmptyDatabase() async throws {
        let source = try sampleDatabase()
        let content = try source.backupContent(settings: settings)
        let url = try await BackupService.makeFile(content, passphrase: passphrase)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(url.pathExtension, "mirrorsoul-backup")

        let opened = try await BackupService.open(try Data(contentsOf: url), passphrase: passphrase)
        XCTAssertEqual(opened, content)
        let target = try AppDatabase.inMemory()
        try target.add([RecordDraft(category: .health, body: "will be replaced")], source: .manual)
        try target.replaceAll(with: opened)
        XCTAssertEqual(try target.entries(), try source.entries())
        XCTAssertEqual(try target.messages(), try source.messages())
    }

    func testFileRevealsNothingAndHasFreshRandomness() throws {
        let plain = try BackupArchive.encode(try sampleDatabase().backupContent(settings: settings))
        let first = try BackupCrypto.seal(plain, passphrase: passphrase, createdAt: Date())
        let second = try BackupCrypto.seal(plain, passphrase: passphrase, createdAt: Date())
        XCTAssertNil(first.range(of: Data("Lunch".utf8)))
        XCTAssertNil(first.range(of: Data("entries".utf8)))
        XCTAssertNotEqual(first.suffix(64), second.suffix(64))
    }

    func testWrongPassphraseIsRejected() throws {
        let file = try BackupCrypto.seal(Data("hello".utf8), passphrase: passphrase, createdAt: Date())
        XCTAssertThrowsError(try BackupCrypto.open(file, passphrase: "nope")) { XCTAssertEqual($0 as? BackupError, .wrongPassphraseOrDamaged) }
    }

    func testAnyFlippedByteOrTruncationIsRejected() throws {
        // Three chunks: enough to test a middle one and a cut at an exact chunk boundary.
        let plain = Data((0..<(BackupCrypto.chunkBytes * 2 + 100)).map { UInt8(truncatingIfNeeded: $0) })
        let file = try BackupCrypto.seal(plain, passphrase: passphrase, createdAt: Date())
        XCTAssertEqual(try BackupCrypto.open(file, passphrase: passphrase), plain)

        let sealedChunk = BackupCrypto.chunkBytes + 17
        let firstChunk = file.count - (100 + 17) - sealedChunk * 2
        for index in [20, firstChunk + 5, firstChunk + sealedChunk + 5, file.count - 1] {
            var broken = file
            broken[index] ^= 1
            XCTAssertThrowsError(try BackupCrypto.open(broken, passphrase: passphrase), "byte \(index)")
        }
        for length in [file.count - 1, firstChunk + sealedChunk * 2, firstChunk + sealedChunk, firstChunk, 30] {
            XCTAssertThrowsError(try BackupCrypto.open(file.prefix(length), passphrase: passphrase), "cut at \(length)")
        }
        XCTAssertThrowsError(try BackupCrypto.open(file + Data([0]), passphrase: passphrase))
    }

    func testForeignNewerAndHostileHeaders() throws {
        XCTAssertThrowsError(try BackupCrypto.validateHeader(Data("just a photo, honestly".utf8))) { XCTAssertEqual($0 as? BackupError, .notABackup) }
        func file(_ json: String) -> Data {
            var data = Data("MSBACKUP".utf8)
            withUnsafeBytes(of: UInt32(json.utf8.count).littleEndian) { data.append(contentsOf: $0) }
            return data + Data(json.utf8)
        }
        XCTAssertThrowsError(try BackupCrypto.validateHeader(file(#"{"format":2}"#))) { XCTAssertEqual($0 as? BackupError, .tooNew) }
        let greedy = #"{"format":1,"kdf":{"alg":"argon2id13","opsLimit":3,"memLimitBytes":999999999999,"salt":"AAAAAAAAAAAAAAAAAAAAAA=="},"cipher":"x","chunkBytes":65536,"createdAt":"2026-12-13T05:00:00Z","appVersion":"1"}"#
        XCTAssertThrowsError(try BackupCrypto.validateHeader(file(greedy))) { XCTAssertEqual($0 as? BackupError, .wrongPassphraseOrDamaged) }
    }

    func testPackHoldsOnlyWhatWasChosen() throws {
        let database = try sampleDatabase()
        let ledger = try database.backupContent(PackSelection(categories: [.ledger], includesConversation: false), settings: settings)
        XCTAssertEqual(ledger.kind, .partial)
        XCTAssertEqual(ledger.entries.map(\.body), ["Lunch 35"])
        XCTAssertTrue(ledger.messages.isEmpty)
        XCTAssertNil(ledger.settings)

        let early = Date(timeIntervalSince1970: 0)..<Date(timeIntervalSince1970: 3_000)
        let dated = try database.backupContent(PackSelection(dates: early))
        XCTAssertEqual(dated.entries.map(\.category), ["journal"])
        XCTAssertEqual(dated.messages.count, 2)
    }

    func testMergeAddsKeepsAndTakesTheNewerCopy() throws {
        let source = try sampleDatabase()
        let target = try AppDatabase.inMemory()
        let own = try XCTUnwrap(try target.add([RecordDraft(category: .health, body: "mine")], source: .manual).first)
        // Without the conversation the record's link to its message must not block the merge.
        let pack = try source.backupContent(PackSelection(includesConversation: false))
        XCTAssertEqual(try target.merge(pack), MergeResult(added: 2, updated: 0, unchanged: 0))
        XCTAssertEqual(try target.merge(pack), MergeResult(added: 0, updated: 0, unchanged: 2))
        XCTAssertNotNil(try target.entry(id: own.id))

        let lunch = try XCTUnwrap(pack.entries.last)
        try target.updateEntry(id: lunch.id, body: "edited here", category: .ledger, now: Date(timeIntervalSince1970: 950_000))
        try target.merge(pack)
        XCTAssertEqual(try target.entry(id: lunch.id)?.body, "edited here")

        try source.updateEntry(id: lunch.id, body: "newer there", category: .ledger, now: Date(timeIntervalSince1970: 990_000))
        XCTAssertEqual(try target.merge(try source.backupContent(PackSelection(includesConversation: false))).updated, 1)
        XCTAssertEqual(try target.entry(id: lunch.id)?.body, "newer there")
    }

    func testFailedRestoreLeavesDataUntouched() throws {
        let database = try sampleDatabase()
        var broken = try database.backupContent(settings: settings)
        broken.messages.append(.init(id: "x", conversationId: "missing", role: "user", content: "", face: nil, status: "ok", createdAt: 1))
        let before = try database.entries()
        XCTAssertThrowsError(try database.replaceAll(with: broken))
        XCTAssertEqual(try database.entries(), before)
    }

    @MainActor
    func testRestoreCanBeUndoneAndDeleteAllLeavesNoCopy() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: folder.lastPathComponent))
        let keychain = KeychainStore(service: folder.lastPathComponent)
        let model = AppModel(database: try AppDatabase.inMemory(), defaults: defaults, keychain: keychain,
                             lock: AppLock(defaults: defaults, keychain: keychain), safetySnapshot: SafetySnapshot(folder: folder))
        try model.database.add([RecordDraft(category: .journal, body: "before")], source: .manual)
        model.settings.hue = 0.9
        model.settings.aiConsent = ["p"]

        try model.restore(try sampleDatabase().backupContent(settings: settings))
        XCTAssertEqual(try model.database.entries().count, 2)
        XCTAssertEqual(model.settings.hue, 0.3)
        XCTAssertTrue(model.settings.aiConsent.isEmpty, "a restored provider must ask again")

        try model.undoRestore()
        XCTAssertEqual(try model.database.entries().map(\.body), ["before"])
        XCTAssertEqual(model.settings.hue, 0.9)

        try model.restore(try sampleDatabase().backupContent(settings: settings))
        model.deleteAllData()
        XCTAssertFalse(model.safetySnapshot.exists)
    }

    func testReadableExportGroupsByDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let text = ReadableExport.markdown(try sampleDatabase().backupContent(), calendar: calendar, locale: Locale(identifier: "en_US"))
        XCTAssertEqual(text.components(separatedBy: "\n## ").count, 3)
        XCTAssertTrue(text.contains("line one\nline two 🌙"))
        XCTAssertTrue(text.contains("> I'm so tired\n> really, très"))
    }

    func testRestoringAFileWithoutTheConversationKeepsTheOneHere() throws {
        let target = try AppDatabase.inMemory()
        try target.addMessage(role: .user, content: "still here", face: nil)
        try target.replaceAll(with: try sampleDatabase().backupContent(settings: settings, withConversation: false))
        XCTAssertEqual(try target.messages().map(\.content), ["still here"])
        XCTAssertEqual(try target.entries().count, 2)
    }

    func testPassphraseStrength() {
        for weak in ["", "123456789012", "aaaaaaaaaaaaaaaa", "password", "abcdefghijkl"] {
            XCTAssertEqual(PassphraseStrength.of(weak), .weak, weak)
        }
        XCTAssertGreaterThan(PassphraseStrength.of("我家楼下的猫叫豆包"), .weak)
        let made = PassphraseStrength.generate()
        XCTAssertEqual(PassphraseStrength.of(made), .strong)
        XCTAssertNotEqual(made, PassphraseStrength.generate())
    }
}
