import CoreLocation
import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import MirrorSoul

final class TalkPhotoTests: XCTestCase {
    /// A 3000 x 2000 JPEG that says where it was taken.
    private func original() throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 3000, height: 2000), format: format).image { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 3000, height: 2000))
        }
        let data = NSMutableData()
        let target = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        let details: [CFString: Any] = [
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 48.85, kCGImagePropertyGPSLatitudeRef: "N"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "secret"]
        ]
        CGImageDestinationAddImage(target, try XCTUnwrap(image.cgImage), details as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(target))
        return data as Data
    }

    private func properties(_ data: Data) throws -> [CFString: Any] {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        return try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    }

    func testAPhotoIsMadeSmallAndForgetsWhereItWasTaken() throws {
        let before = try original()
        XCTAssertNotNil(try properties(before)[kCGImagePropertyGPSDictionary])
        let after = try properties(try XCTUnwrap(TalkPhoto(before)).jpeg)
        XCTAssertNil(after[kCGImagePropertyGPSDictionary])
        XCTAssertNil((after[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifUserComment])
        XCTAssertEqual(after[kCGImagePropertyPixelWidth] as? Int, 1280)
        XCTAssertNil(TalkPhoto(Data("not a photo".utf8)))
    }

    func testOnlyTheMessageBeingSentCarriesThePhoto() throws {
        let database = try AppDatabase.inMemory()
        let old = try database.addMessage(role: .user, content: "look", face: nil, hadPhoto: true, now: Date(timeIntervalSince1970: 1))
        try database.addMessage(role: .assistant, content: "Nice.", face: nil, now: Date(timeIntervalSince1970: 2))
        let now = try database.addMessage(role: .user, content: "", face: nil, hadPhoto: true, now: Date(timeIntervalSince1970: 3))
        let request = PromptBuilder.chatMessages(system: "S", history: try database.messages(), photo: (now.id, Data([1, 2])))
        XCTAssertEqual(request.map(\.image), [nil, nil, nil, Data([1, 2])])
        XCTAssertTrue(request[1].content.contains("can no longer see"))
        XCTAssertNotEqual(old.id, now.id)

        let wire = String(decoding: try JSONEncoder().encode(request[3]), as: UTF8.self)
        XCTAssertTrue(wire.contains("image_url"))
        XCTAssertFalse(wire.contains("\"text\""), "no empty text part")
        XCTAssertTrue(String(decoding: try JSONEncoder().encode(request[2]), as: UTF8.self).contains("\"content\":\"Nice.\""))
    }

    func testAPhotoIsStillSeenForTheNextFewMessages() throws {
        let database = try AppDatabase.inMemory()
        let shown = try database.addMessage(role: .user, content: "look", face: nil, hadPhoto: true, now: Date(timeIntervalSince1970: 0))
        func recent() throws -> String? { PromptBuilder.recentPhoto(in: try database.messages()) { _ in Data([1]) }?.messageID }
        for index in 1...PromptBuilder.photoFollowUps {
            try database.addMessage(role: index % 2 == 1 ? .assistant : .user, content: "\(index)", face: nil, now: Date(timeIntervalSince1970: Double(index)))
            XCTAssertEqual(try recent(), shown.id)
        }
        XCTAssertNil(PromptBuilder.recentPhoto(in: try database.messages()) { _ in nil }, "the file is gone")
        try database.addMessage(role: .assistant, content: "later", face: nil, now: Date(timeIntervalSince1970: 99))
        XCTAssertNil(try recent())
    }

    func testBackupsSayThereWasAPhotoAndNothingMore() throws {
        let database = try AppDatabase.inMemory()
        try database.addMessage(role: .user, content: "look", face: nil, hadPhoto: true, now: Date(timeIntervalSince1970: 1))
        try database.addMessage(role: .user, content: "plain", face: nil, now: Date(timeIntervalSince1970: 2))
        let content = try BackupArchive.decode(try BackupArchive.encode(try database.backupContent()))
        let target = try AppDatabase.inMemory()
        try target.replaceAll(with: content)
        XCTAssertEqual(try target.messages().map(\.hadPhoto), [true, false])
    }

    @MainActor
    func testPhotosAndMessagesAreClearedTogetherByAge() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: folder.lastPathComponent))
        let model = AppModel(database: try AppDatabase.inMemory(), defaults: defaults, keychain: KeychainStore(service: folder.lastPathComponent),
                             safetySnapshot: SafetySnapshot(folder: folder), chatPhotos: ChatPhotos(folder: folder.appendingPathComponent("photos")))
        defer { try? FileManager.default.removeItem(at: folder) }
        let now = Date()
        func send(_ words: String, daysAgo: Double) throws -> String {
            let id = try model.database.addMessage(role: .user, content: words, face: nil, hadPhoto: true, now: now.addingTimeInterval(-daysAgo * 86_400)).id
            try model.chatPhotos.save(Data(words.utf8), for: id)
            return id
        }
        let (old, middle, new) = (try send("old", daysAgo: 40), try send("middle", daysAgo: 10), try send("new", daysAgo: 1))
        try model.database.add([RecordDraft(category: .journal, body: "kept")], source: .chat, sourceMessageID: old)
        model.clearOldChat(now: now)
        XCTAssertEqual(try model.database.messages().count, 3, "never by itself unless asked")
        model.settings.chatKeeping = .month
        model.clearOldChat(now: now)
        XCTAssertEqual(try model.database.messages().map(\.content), ["middle", "new"])
        XCTAssertNil(model.chatPhotos.load(old))
        XCTAssertNotNil(model.chatPhotos.load(middle))
        try model.database.deleteMessages(ids: [middle]) // from Manage
        model.didChangeData()
        XCTAssertNil(model.chatPhotos.load(middle))
        model.clearChat(before: nil)
        XCTAssertTrue(try model.database.messages().isEmpty)
        XCTAssertNil(model.chatPhotos.load(new))
        XCTAssertEqual(try model.database.entries().map(\.body), ["kept"])
    }
}
