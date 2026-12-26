import Foundation

struct LLMModelOption: Decodable, Hashable, Sendable, Identifiable {
    var id: String
    var label: String?
    var displayName: String { label ?? id }
}

struct LLMProvider: Decodable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var nameZh: String?
    var baseUrl: String?
    var region: String?
    var defaultModelId: String?
    var models: [LLMModelOption]?

    var isCustom: Bool { id == "custom" }

    func displayName(chinese: Bool) -> String {
        chinese ? (nameZh ?? name) : name
    }

    /// Where the user creates a key; nil when unknown.
    var keyConsoleURL: URL? {
        switch id {
        case "gemini": return URL(string: "https://aistudio.google.com/apikey")
        case "dashscope": return URL(string: "https://bailian.console.aliyun.com/")
        case "dashscope-intl": return URL(string: "https://modelstudio.console.alibabacloud.com/")
        case "openai": return URL(string: "https://platform.openai.com/api-keys")
        case "openrouter": return URL(string: "https://openrouter.ai/keys")
        default: return nil
        }
    }
}

/// Provider catalog shipped as `providers.json` (editable, PRD B4).
struct LLMCatalog: Decodable, Sendable {
    var schemaVersion: Int?
    var defaultProviderId: String
    var providers: [LLMProvider]

    func provider(id: String) -> LLMProvider? { providers.first { $0.id == id } }

    var defaultProvider: LLMProvider? { provider(id: defaultProviderId) ?? providers.first }

    static func loadBundled(bundle: Bundle = .main) -> LLMCatalog {
        guard let url = bundle.url(forResource: "providers", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let catalog = try? JSONDecoder().decode(LLMCatalog.self, from: data)
        else {
            return LLMCatalog(schemaVersion: 1, defaultProviderId: "custom", providers: [
                LLMProvider(id: "custom", name: "Custom", nameZh: "自定义", baseUrl: "", region: nil, defaultModelId: "", models: [])
            ])
        }
        return catalog
    }
}
