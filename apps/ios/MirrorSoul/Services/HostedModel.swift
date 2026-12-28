import Foundation
#if canImport(MirrorSoulHosted)
import MirrorSoulHosted
#endif

/// The official build's default model, so people can start talking without a key of their own
/// (PRD decision 2026-12-25). It lives in a private package that only official builds link. Built from this
/// repository, the app is bring-your-own-key only: `isAvailable` is false and nothing here is used.
enum HostedModel {
    #if canImport(MirrorSoulHosted)
    static var isAvailable: Bool { Hosted.isAvailable }
    /// Who receives the words, for the consent prompt.
    static var providerName: String { Hosted.providerName }
    static var client: ChatCompletionsClient? { HostedChatClient() }
    #else
    static let isAvailable = false
    static let providerName = ""
    static var client: ChatCompletionsClient? { nil }
    #endif
}

#if canImport(MirrorSoulHosted)
/// Talks to the default model; `config` is unused because the default model is chosen by the package.
struct HostedChatClient: ChatCompletionsClient {
    func complete(_ messages: [LLMMessage], config: LLMConfig, temperature: Double) async throws -> String {
        try await Hosted.complete(messages.map { HostedMessage(role: $0.role, content: $0.content, image: $0.image) }, temperature: temperature)
    }
}
#endif
