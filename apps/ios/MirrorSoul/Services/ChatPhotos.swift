import Foundation

/// The photos of the conversation, small copies kept only as long as their message is (PRD C7).
/// Never in the database, a record, or a backup of any kind.
struct ChatPhotos: Sendable {
    let folder: URL

    static let standard = ChatPhotos(folder: URL.applicationSupportDirectory.appending(path: "MirrorSoul/ChatPhotos", directoryHint: .isDirectory))

    func url(_ messageID: String) -> URL { folder.appending(path: messageID + ".jpg") }

    func save(_ jpeg: Data, for messageID: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var folder = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        try jpeg.write(to: url(messageID), options: [.atomic, .completeFileProtection])
    }

    func load(_ messageID: String) -> Data? { try? Data(contentsOf: url(messageID)) }

    /// Removes every photo whose message is gone, however it went.
    func prune(keeping messageIDs: Set<String>) {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where !messageIDs.contains(file.deletingPathExtension().lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    var totalBytes: Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
    }
}
