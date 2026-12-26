import Foundation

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

    /// Layers of the prompt stack: persona, face, long-term memory.
    static func systemPrompt(persona: String, face: MirrorFace, memory: String? = nil) -> String {
        var parts = [persona.trimmingCharacters(in: .whitespacesAndNewlines), face.systemDirective]
        if let memory, !memory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append("Long-term memory about the user (their own words, summarized):\n\(memory)")
        }
        return parts.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// Full request: system + recent user/assistant turns (events and failed sends excluded).
    static func chatMessages(system: String, history: [StoredMessage], window: Int = AppConfig.BYOK.historyWindow) -> [LLMMessage] {
        let turns = history.filter { ($0.role == .user || $0.role == .assistant) && $0.status == .ok }
        let recent = turns.suffix(window)
        return [LLMMessage(role: "system", content: system)] + recent.map { LLMMessage(role: $0.role.rawValue, content: $0.content) }
    }
}
