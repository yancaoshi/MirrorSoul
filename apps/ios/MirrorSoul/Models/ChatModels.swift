import Foundation

enum ChatRole: String, Sendable, Codable {
    case user
    case assistant
    /// Centered event line: face switched, record saved (UI_SPEC §4.2).
    case event
}

enum MessageStatus: String, Sendable, Codable {
    case ok
    case failed
}

struct StoredMessage: Identifiable, Hashable, Sendable {
    var id: String
    var role: ChatRole
    var content: String
    var face: MirrorFace?
    var status: MessageStatus
    var createdAt: Date
    /// It came with a photo. The photo itself is never kept (PRD C7).
    var hadPhoto = false
}
