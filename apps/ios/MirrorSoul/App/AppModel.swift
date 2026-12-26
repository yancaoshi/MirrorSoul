import Foundation
import Observation

/// Shared app state and services, injected into the SwiftUI environment.
@MainActor
@Observable
final class AppModel {
    let catalog: LLMCatalog
    let settings: AppSettings
    let database: AppDatabase
    let keychain: KeychainStore
    let client: ChatCompletionsClient
    let persona: String
    let lock: AppLock
    let safetySnapshot: SafetySnapshot

    /// Bumped after every write so screens reload (`.task(id: model.revision)`).
    private(set) var revision = 0
    /// Cached so views can react without reading the Keychain on every render.
    private(set) var hasAPIKey: Bool

    init(database: AppDatabase,
         defaults: UserDefaults = .standard,
         keychain: KeychainStore = KeychainStore(),
         client: ChatCompletionsClient = URLSessionChatCompletionsClient(),
         catalog: LLMCatalog = .loadBundled(),
         lock: AppLock? = nil,
         safetySnapshot: SafetySnapshot = SafetySnapshot()) {
        self.catalog = catalog
        self.settings = AppSettings(defaults: defaults, catalog: catalog)
        self.database = database
        self.keychain = keychain
        self.client = client
        self.persona = PromptBuilder.bundledPersona()
        self.lock = lock ?? AppLock(defaults: defaults)
        self.safetySnapshot = safetySnapshot
        safetySnapshot.deleteIfExpired()
        BackupService.clearTemporaryFiles()
        self.hasAPIKey = !(keychain.get() ?? "").isEmpty
    }

    func didChangeData() { revision += 1 }

    // MARK: BYOK

    var apiKey: String { keychain.get() ?? "" }

    func setAPIKey(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        try? keychain.set(trimmed)
        hasAPIKey = !trimmed.isEmpty
    }

    /// No key of their own, but the official build's default model can answer.
    var usesHostedModel: Bool { !hasAPIKey && HostedModel.isAvailable }

    /// Whether Talk and sorting can reach a model at all.
    var canTalk: Bool { hasAPIKey || HostedModel.isAvailable }

    /// The client for the model in use: the user's provider, or the default model.
    var chatClient: ChatCompletionsClient {
        usesHostedModel ? (HostedModel.client ?? client) : client
    }

    /// Current model settings, or nil when not connected. The default model needs none (placeholder).
    var llmConfig: LLMConfig? {
        if usesHostedModel { return LLMConfig(baseURL: URL(string: "https://default-model.invalid")!, model: "default", apiKey: "") }
        let key = apiKey
        guard !key.isEmpty, let url = URL(string: settings.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme != nil, !settings.model.isEmpty
        else { return nil }
        return LLMConfig(baseURL: url, model: settings.model, apiKey: key)
    }

    // MARK: Consent before sending (PRD B3a, App Review 5.1.2(i))

    /// The provider's display name, for consent copy.
    var providerName: String {
        if usesHostedModel { return HostedModel.providerName }
        let chinese = Locale.preferredLanguages.first?.hasPrefix("zh") ?? false
        return catalog.provider(id: settings.providerID)?.displayName(chinese: chinese) ?? settings.baseURL
    }

    /// True once the user agreed to send their words to the current provider.
    var hasAIConsent: Bool { settings.aiConsent.contains(consentKey) }

    func grantAIConsent() { settings.aiConsent.insert(consentKey) }

    /// Consent belongs to whoever receives the words: the user's provider, or the default model.
    private var consentKey: String { usesHostedModel ? "default-model" : settings.providerID }

    /// Model settings for anything that carries the user's own words: nil until they agreed.
    var consentedLLMConfig: LLMConfig? { hasAIConsent ? llmConfig : nil }

    var captureService: CaptureService {
        let config = consentedLLMConfig
        let classifier = LLMRecordClassifier(client: chatClient, config: { config })
        return CaptureService(database: database, classifier: classifier)
    }

    /// One tiny request to check the connection (first-run wizard, model settings).
    func testConnection() async -> Result<String, LLMError> {
        guard let config = llmConfig else { return .failure(.notConfigured) }
        do {
            _ = try await client.complete([LLMMessage(role: "user", content: "Reply with OK.")], config: config, temperature: 0)
            return .success(config.model)
        } catch let error as LLMError {
            return .failure(error)
        } catch {
            return .failure(.badResponse)
        }
    }

    // MARK: Backup, packs, restore (PRD E2, docs/BACKUP.md)

    func makeBackup(passphrase: String) async throws -> URL {
        try await BackupService.makeFile(try database.backupContent(settings: settings.backupValue), passphrase: passphrase)
    }

    func makePack(_ selection: PackSelection, passphrase: String) async throws -> URL {
        try await BackupService.makeFile(try database.backupContent(selection), passphrase: passphrase)
    }

    func makeReadablePack(_ selection: PackSelection) throws -> URL {
        try BackupService.makeReadableFile(try database.backupContent(selection))
    }

    /// Full backup: replaces everything, after keeping a private copy of what was there.
    func restore(_ content: BackupContent) throws {
        try safetySnapshot.save(try database.backupContent(settings: settings.backupValue))
        try database.replaceAll(with: content)
        if let saved = content.settings { settings.apply(saved) }
        didChangeData()
    }

    /// Pack: merges, never removes anything.
    func merge(_ content: BackupContent) throws -> MergeResult {
        let result = try database.merge(content)
        didChangeData()
        return result
    }

    func undoRestore() throws {
        guard let before = safetySnapshot.load() else { throw BackupError.failed }
        try database.replaceAll(with: before)
        if let saved = before.settings { settings.apply(saved) }
        safetySnapshot.delete()
        didChangeData()
    }

    // MARK: How to talk with this person (PRD B13)

    /// True while a new note is being written, so only one runs at a time.
    private(set) var isUpdatingUnderstanding = false

    /// After feedback: if enough has arrived, ask the model for an updated "how to talk with this person".
    /// Quiet on failure: the old note stays and the next feedback tries again.
    func updateUnderstandingIfDue(now: Date = Date()) async {
        guard !isUpdatingUnderstanding, let config = consentedLLMConfig,
              let feedback = try? database.feedback(),
              Understanding.isDue(feedback: feedback, lastUpdate: (try? database.document(.understanding))?.updatedAt, now: now)
        else { return }
        let instructions = Understanding.instructions()
        guard !instructions.isEmpty else { return }
        isUpdatingUnderstanding = true
        defer { isUpdatingUnderstanding = false }
        let evidence = Understanding.evidence(feedback: feedback, messages: (try? database.messages()) ?? [],
                                              userNote: (try? database.document(.userNote))?.content,
                                              previous: (try? database.document(.understanding))?.content)
        guard let reply = try? await chatClient.complete([LLMMessage(role: "system", content: instructions),
                                                          LLMMessage(role: "user", content: evidence)],
                                                         config: config, temperature: 0.3),
              let note = Understanding.parse(reply) else { return }
        try? database.replaceUnderstanding(with: note, now: now)
        didChangeData()
    }

    // MARK: Delete all data (PRD D9)

    func deleteAllData() {
        try? database.deleteEverything()
        try? database.compact()
        safetySnapshot.delete()
        BackupService.clearTemporaryFiles()
        lock.disable()
        try? keychain.set(nil)
        hasAPIKey = false
        settings.resetAll(catalog: catalog)
        didChangeData()
    }
}
