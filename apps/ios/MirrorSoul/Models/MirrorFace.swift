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

    /// Shown once, the first time the user switches to this face.
    var blurb: LocalizedStringResource {
        switch self {
        case .gentle: return "Gentle listens and doesn't advise."
        case .honest: return "Honest reflects your own patterns back, plainly."
        case .challenge: return "Challenge asks the questions you avoid."
        }
    }

    /// English-first system directive (persona prompts stay English, PRD §7).
    var systemDirective: String {
        switch self {
        case .gentle:
            return "Mode: GENTLE. Empathize first. Short sentences. No advice, no pep talk. Mirror concrete feelings until the user feels seen."
        case .honest:
            return "Mode: HONEST (default). Level and gently sharp. Prefer recalling the user's own past notes. No empty encouragement."
        case .challenge:
            return "Mode: CHALLENGE. Calm, sparse, Socratic. Strip emotional varnish and surface contradictions. Never use hollow pep-talk clichés."
        }
    }
}
