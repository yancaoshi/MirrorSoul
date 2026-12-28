import Foundation
import NaturalLanguage

/// Pure system-prompt assembly (PRD G3, §6.4) — no UI dependency, contract-tested.
enum PromptBuilder {
    /// Bundled persona Markdown (hard rules). Falls back to a minimal line.
    static func bundledPersona(bundle: Bundle = .main) -> String {
        if let url = bundle.url(forResource: AppConfig.Storage.personaResource, withExtension: "md", subdirectory: "Persona"),
           let text = try? String(contentsOf: url, encoding: .utf8) {
            return text
        }
        return "You are the user's inner mirror. Never use empty pep talk. Always reply in the language the user is writing in."
    }

    /// Layers of the prompt stack: persona, face, context (time, memory), then the user's learned preferences.
    /// Memory is always stated, even when empty, so the model never fills the gap with invented history.
    static func systemPrompt(persona: String, face: MirrorFace, style: [FeedbackReason] = [], userNote: String? = nil,
                             understanding: String? = nil, memory: String? = nil, language: String? = nil,
                             now: Date = Date(), timeZone: TimeZone = .current) -> String {
        var context = "## Context\nFor the user it is \(timeOfDay(now, timeZone: timeZone))."
        // Said outright: some models drift into their own main language, most of all in saved notes.
        if let language { context += "\nThey are writing in \(language). Reply in \(language), and write any note to save in \(language)." }
        if let memory, !memory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            context += "\n\n## Memory (the user's own words, summarized)\n\(memory.trimmingCharacters(in: .whitespacesAndNewlines))"
        } else {
            context += "\n\n## Memory\nNone yet. You know nothing about the user beyond this conversation."
        }
        // Last, and saying it wins: tested in hosted/prompt-lab, a preference placed mid-prompt was ignored
        // (replies got longer), placed last with this heading it took effect.
        return [persona.trimmingCharacters(in: .whitespacesAndNewlines), face.systemDirective, context,
                preferences(style: style, userNote: userNote, understanding: understanding)]
            .filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// What this user wants, strongest first: their own words, what was learned from their feedback, the
    /// rules from their ratings. Empty when there is nothing yet.
    static func preferences(style: [FeedbackReason], userNote: String?, understanding: String?) -> String {
        var parts: [String] = []
        if let note = userNote?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            parts.append("In their own words (this comes first):\n\(note)")
        }
        if let note = understanding?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            parts.append("What you have learned about talking with them (ways to talk, not things they said):\n\(note)")
        }
        if !style.isEmpty {
            parts.append("From their ratings:\n" + style.map { "- \($0.promptNote)" }.joined(separator: "\n"))
        }
        guard !parts.isEmpty else { return "" }
        return "## This user's preferences (they override the general style above)\n" + parts.joined(separator: "\n\n")
    }

    /// The language of the latest messages, in English ("Spanish"), worked out on the device. Nil when unsure.
    static func language(of history: [StoredMessage]) -> String? {
        let recent = history.filter { $0.role == .user }.suffix(3).map(\.content).joined(separator: "\n")
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(recent)
        guard let best = recognizer.languageHypotheses(withMaximum: 1).first, best.value > 0.6 else { return nil }
        return Locale(identifier: "en").localizedString(forLanguageCode: best.key.rawValue)
    }

    /// "Friday, late night": a part of the day, not a clock time. An exact time tempts the model to quote it.
    static func timeOfDay(_ date: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.hour, .weekday], from: date)
        let weekday = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"][(parts.weekday ?? 1) - 1]
        let period: String
        switch parts.hour ?? 12 {
        case 5..<9: period = "early morning"
        case 9..<12: period = "morning"
        case 12..<14: period = "midday"
        case 14..<18: period = "afternoon"
        case 18..<22: period = "evening"
        case 22..<24, 0..<2: period = "late night"
        default: period = "the small hours of the night"
        }
        return "\(weekday), \(period)"
    }

    /// How many messages after a photo it is still sent along, so "which was the most expensive?" can be answered.
    static let photoFollowUps = 6

    /// The latest photo of the conversation, if it is recent enough to still be talked about.
    static func recentPhoto(in history: [StoredMessage], load: (String) -> Data?) -> (messageID: String, jpeg: Data)? {
        let turns = history.filter { ($0.role == .user || $0.role == .assistant) && $0.status == .ok }
        guard let message = turns.suffix(photoFollowUps + 1).last(where: \.hadPhoto), let jpeg = load(message.id) else { return nil }
        return (message.id, jpeg)
    }

    /// Full request: system + recent user/assistant turns (events and failed sends excluded).
    static func chatMessages(system: String, history: [StoredMessage], window: Int = AppConfig.BYOK.historyWindow,
                             photo: (messageID: String, jpeg: Data)? = nil) -> [LLMMessage] {
        let turns = history.filter { ($0.role == .user || $0.role == .assistant) && $0.status == .ok }
        let recent = turns.suffix(window)
        return [LLMMessage(role: "system", content: system)] + recent.map { message in
            if let photo, photo.messageID == message.id {
                return LLMMessage(role: message.role.rawValue, content: message.content, image: photo.jpeg)
            }
            // Said plainly, so the mirror doesn't invent what it saw.
            let gone = message.hadPhoto ? "(Sent a photo here, which you can no longer see.)\n" : ""
            return LLMMessage(role: message.role.rawValue, content: gone + message.content)
        }
    }
}
