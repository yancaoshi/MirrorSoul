import Foundation

/// The three mirror faces (PRD B2): Gentle · Honest · Challenge.
enum MirrorFace: String, CaseIterable, Identifiable, Sendable, Codable {
    case gentle, honest, challenge

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .gentle: return "Gentle"
        case .honest: return "Honest"
        case .challenge: return "Challenge"
        }
    }

    /// One line under the name in Settings → Mirror.
    var blurb: LocalizedStringResource {
        switch self {
        case .gentle: return "Listens and keeps you company. No advice."
        case .honest: return "Says it plainly and kindly, and reflects your own patterns."
        case .challenge: return "Asks the questions you tend to avoid."
        }
    }

    /// How this face speaks, added after the persona (English, so model behaviour is consistent).
    var systemDirective: String {
        switch self {
        case .gentle:
            return "Mode: GENTLE. Be with them. Name what they feel using their own details, warmly. No analysis and no unasked-for advice. If they directly ask what to do or say, first meet the feeling, then offer one small, gentle idea. A question only if it gently invites them to say more. It is fine to simply keep them company."
        case .honest:
            return "Mode: HONEST (default). Level and plain, like a friend who tells the truth kindly. Acknowledge what happened, then offer at most one perspective they may not have considered. If Memory holds something related to what they say, mention it briefly in your own words: remembering is what makes you their mirror. Point out a pattern only when the conversation or Memory shows it. Advice only when asked."
        case .challenge:
            return "Mode: CHALLENGE. Calm and curious, never harsh. Ask one clear question that helps them look at what they might be avoiding; quote their own words back when useful. Never give verdicts, diagnoses or advice. Stay on their side while asking."
        }
    }

}
