import Foundation

/// How a reply, or a whole conversation, felt to the user. Stays on the device.
enum FeedbackRating: String, Sendable, Codable, CaseIterable {
    case good, okay, bad
}

/// Why a reply didn't feel right. Each maps to one adjustment of how the mirror talks.
enum FeedbackReason: String, Sendable, Codable, CaseIterable, Identifiable {
    case tooGeneric, missedPoint, notSincere, tooPolite, tooBlunt, tooMuch

    var id: String { rawValue }

    /// Reads stored values, including reasons from the first version (Dec 2026).
    init?(stored: String) {
        switch stored {
        case "tooLong": self = .tooMuch
        case "tooSoft": self = .tooPolite
        default: self.init(rawValue: stored)
        }
    }

    /// The chip the user taps.
    var label: LocalizedStringResource {
        switch self {
        case .tooGeneric: "Too generic"
        case .missedPoint: "Missed the point"
        case .notSincere: "Not sincere"
        case .tooPolite: "Too polite"
        case .tooBlunt: "Too blunt"
        case .tooMuch: "Said too much"
        }
    }

    /// What the mirror has learned, as shown in Settings.
    var learned: LocalizedStringResource {
        switch self {
        case .tooGeneric: "More specific"
        case .missedPoint: "Stay on what you said"
        case .notSincere: "More sincere"
        case .tooPolite: "More direct"
        case .tooBlunt: "Gentler"
        case .tooMuch: "Says less"
        }
    }

    /// The same, as an instruction for the model (English, like the rest of the prompt).
    var promptNote: String {
        switch self {
        case .tooGeneric: "Be specific: use their exact words and details, never general statements."
        case .missedPoint: "Answer what they actually said or asked before anything else."
        case .notSincere: "Drop the polished, safe tone; say what you actually think, in plain words."
        case .tooPolite: "Be more direct; don't soften the honest thing until it says nothing."
        case .tooBlunt: "Be gentler; lead with warmth before any honest observation."
        case .tooMuch: "Say less: only what matters, and leave the rest unsaid."
        }
    }

    /// Reasons that pull in opposite directions; when both are learned, the stronger wins.
    var opposite: FeedbackReason? {
        switch self {
        case .tooPolite: .tooBlunt
        case .tooBlunt: .tooPolite
        default: nil
        }
    }
}

enum FeedbackKind: String, Sendable, Codable {
    /// One reply, rated from its menu.
    case reply
    /// A whole conversation, asked afterwards.
    case session
}

struct Feedback: Identifiable, Hashable, Sendable {
    var id: String
    var messageID: String?
    var kind: FeedbackKind
    var rating: FeedbackRating
    var reasons: [FeedbackReason]
    var face: MirrorFace?
    var createdAt: Date
}

/// Turns the user's own feedback into how the mirror talks to them. Deterministic and visible in Settings:
/// a reason becomes a habit after it was given twice, and recent feedback counts more.
enum StyleLearner {
    static let threshold = 2.0
    static let window: TimeInterval = 90 * 24 * 3600
    static let halfLife: TimeInterval = 30 * 24 * 3600

    static func learned(from feedback: [Feedback], now: Date = Date()) -> [FeedbackReason] {
        var weight: [FeedbackReason: Double] = [:]
        for item in feedback where item.rating != .good {
            let age = now.timeIntervalSince(item.createdAt)
            guard age >= 0, age <= window else { continue }
            // Within a month a reason counts fully; older ones fade.
            let factor = age <= halfLife ? 1 : pow(0.5, (age - halfLife) / halfLife)
            for reason in Set(item.reasons) { weight[reason, default: 0] += factor }
        }
        return FeedbackReason.allCases.filter { reason in
            let mine = weight[reason, default: 0]
            guard mine >= threshold - 0.0001 else { return false }
            guard let opposite = reason.opposite else { return true }
            return mine > weight[opposite, default: 0]
        }
    }
}

/// When to ask how the last conversation felt: after a pause, about a real conversation, rarely.
enum CheckIn {
    static let pause: TimeInterval = 20 * 60
    static let minimumReplies = 3
    static let spacing: TimeInterval = 3 * 24 * 3600

    /// The mirror's last reply of the previous conversation, if now is a good moment to ask about it.
    static func target(messages: [StoredMessage], lastAsked: Date?, rated: Set<String>, now: Date = Date()) -> StoredMessage? {
        if let lastAsked, now.timeIntervalSince(lastAsked) < spacing { return nil }
        let talk = messages.filter { ($0.role == .user || $0.role == .assistant) && $0.status == .ok }
        guard let last = talk.last, now.timeIntervalSince(last.createdAt) >= pause else { return nil }
        // The conversation = the messages since the previous pause.
        var session: [StoredMessage] = []
        for message in talk.reversed() {
            if let newer = session.first, newer.createdAt.timeIntervalSince(message.createdAt) >= pause { break }
            session.insert(message, at: 0)
        }
        let replies = session.filter { $0.role == .assistant }
        guard replies.count >= minimumReplies, let lastReply = replies.last, !rated.contains(lastReply.id) else { return nil }
        return lastReply
    }
}
