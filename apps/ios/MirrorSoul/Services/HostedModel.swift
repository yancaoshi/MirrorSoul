import Foundation
#if canImport(MirrorSoulHosted)
import MirrorSoulHosted
#endif

/// The official build's default model: a MirrorSoul relay, so people can start without a key of
/// their own (PRD decision 2026-12-25). It lives in a private package that only official builds
/// link. Built from this repository, the app is bring-your-own-key only and never offers it.
enum HostedModel {
    #if canImport(MirrorSoulHosted)
    static let isAvailable = true
    #else
    static let isAvailable = false
    #endif
}

#if canImport(MirrorSoulHosted)
/// Talks to the relay instead of a provider; `config` is unused because the relay chooses the model.
struct HostedChatClient: ChatCompletionsClient {
    func complete(_ messages: [LLMMessage], config: LLMConfig, temperature: Double) async throws -> String {
        try await Hosted.shared.complete(messages.map { HostedMessage(role: $0.role, content: $0.content) },
                                         temperature: temperature).text
    }
}
#endif
