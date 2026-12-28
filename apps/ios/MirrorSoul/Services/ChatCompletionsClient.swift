import Foundation

/// Everything needed to call the user's own model (BYOK). The key comes from the Keychain.
struct LLMConfig: Hashable, Sendable {
    var baseURL: URL
    var model: String
    var apiKey: String
}

struct LLMMessage: Encodable, Hashable, Sendable {
    var role: String
    var content: String
    /// JPEG, only on the message being sent right now.
    var image: Data? = nil

    private enum Key: String, CodingKey { case role, content }
    private struct Part: Encodable {
        struct Link: Encodable { var url: String }
        var type: String
        var text: String?
        var image_url: Link?
    }

    /// Plain text as a string, with a photo as parts (the OpenAI-compatible form).
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        try container.encode(role, forKey: .role)
        guard let image else { return try container.encode(content, forKey: .content) }
        var parts = content.isEmpty ? [] : [Part(type: "text", text: content)]
        parts.append(Part(type: "image_url", image_url: .init(url: "data:image/jpeg;base64," + image.base64EncodedString())))
        try container.encode(parts, forKey: .content)
    }
}

/// Errors mapped to "what happened + how to fix" copy (UI_SPEC §9.1).
enum LLMError: Error, Equatable {
    case notConfigured
    case unauthorized
    case modelNotFound
    case quota
    case offline
    case timeout
    case server(Int)
    case badResponse

    var message: LocalizedStringResource {
        switch self {
        case .notConfigured: return "Connect a model first."
        case .unauthorized: return "Key not accepted. Check it was copied in full, or create a new one."
        case .modelNotFound: return "This model isn't available for your key. Pick another model."
        case .quota: return "The provider says your quota is used up. Check your account with them."
        case .offline: return "No connection. Your message is saved — retry when you're online."
        case .timeout: return "The model took too long to answer. Retry."
        case .server: return "The provider had a problem. Retry in a moment."
        case .badResponse: return "The model's answer couldn't be read. Retry."
        }
    }
}

protocol ChatCompletionsClient: Sendable {
    func complete(_ messages: [LLMMessage], config: LLMConfig, temperature: Double) async throws -> String
}

/// OpenAI-compatible Chat Completions: device → user's endpoint, no app server (PRD §6.1).
struct URLSessionChatCompletionsClient: ChatCompletionsClient {
    var session: URLSession = .shared

    private struct RequestBody: Encodable {
        var model: String
        var messages: [LLMMessage]
        var temperature: Double
    }

    private struct ResponseBody: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable { var content: String? }
            var message: Message
        }
        var choices: [Choice]
    }

    func complete(_ messages: [LLMMessage], config: LLMConfig, temperature: Double = 0.7) async throws -> String {
        var request = URLRequest(url: config.baseURL.appendingPathComponent("chat/completions"))
        request.httpMethod = "POST"
        request.timeoutInterval = AppConfig.BYOK.requestTimeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONEncoder().encode(RequestBody(model: config.model, messages: messages, temperature: temperature))

        let result: (Data, URLResponse)
        do {
            result = try await session.data(for: request)
        } catch let error as URLError {
            switch error.code {
            case .timedOut: throw LLMError.timeout
            case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                throw LLMError.offline
            default: throw LLMError.offline
            }
        }
        let (data, response) = result
        guard let http = response as? HTTPURLResponse else { throw LLMError.badResponse }
        switch http.statusCode {
        case 200..<300: break
        case 401, 403: throw LLMError.unauthorized
        case 404: throw LLMError.modelNotFound
        case 402, 429: throw LLMError.quota
        default: throw LLMError.server(http.statusCode)
        }
        guard let decoded = try? JSONDecoder().decode(ResponseBody.self, from: data),
              let content = decoded.choices.first?.message.content?.trimmingCharacters(in: .whitespacesAndNewlines),
              !content.isEmpty
        else { throw LLMError.badResponse }
        return content
    }
}
