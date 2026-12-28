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
    let chatPhotos: ChatPhotos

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
         safetySnapshot: SafetySnapshot = SafetySnapshot(),
         chatPhotos: ChatPhotos = .standard) {
        self.catalog = catalog
        self.settings = AppSettings(defaults: defaults, catalog: catalog)
        self.database = database
        self.keychain = keychain
        self.client = client
        self.persona = PromptBuilder.bundledPersona()
        self.lock = lock ?? AppLock(defaults: defaults)
        self.safetySnapshot = safetySnapshot
        self.chatPhotos = chatPhotos
        safetySnapshot.deleteIfExpired()
        BackupService.clearTemporaryFiles()
        self.hasAPIKey = !(keychain.get() ?? "").isEmpty
    }

    func didChangeData() {
        revision += 1
        pruneChatPhotos()
    }

    // MARK: Clearing the conversation (PRD B5)

    /// Photos live exactly as long as their message, whichever way it was deleted.
    func pruneChatPhotos() {
        guard let messages = try? database.messages() else { return }
        chatPhotos.prune(keeping: Set(messages.filter(\.hadPhoto).map(\.id)))
    }

    /// Records, words and the photos of the conversation.
    func storageSummary() -> StorageSummary {
        var summary = (try? database.storageSummary()) ?? StorageSummary()
        summary.totalBytes += chatPhotos.totalBytes
        return summary
    }

    func clearChat(before limit: Date?) {
        guard let count = try? database.clearMessages(before: limit), count > 0 else { return }
        didChangeData()
        try? database.compact()
    }

    /// What the user chose to have cleared by itself. Runs when the app comes to the front.
    func clearOldChat(now: Date = Date()) {
        if let limit = settings.chatKeeping.limit(now: now) { clearChat(before: limit) }
    }

    /// Off for UI tests and previews: throwaway data must not ring on the device.
    var schedulesNotifications = true

    @ObservationIgnored private var syncing: Task<Void, Never>?

    /// Rebuilds the pending notifications and alarms from the to-dos on file.
    func syncReminders() async {
        guard schedulesNotifications else { return }
        // One at a time: two running together could set the same alarm twice.
        let previous = syncing
        let task = Task {
            await previous?.value
            await ReminderScheduler.sync((try? database.entries(in: .todo)) ?? [], hidesText: lock.isEnabled)
        }
        syncing = task
        await task.value
    }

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

    /// Photos are asked about on their own, once per provider: they show more than words, and go along with the
    /// next few messages too.
    var hasPhotoConsent: Bool { hasAIConsent && settings.aiConsent.contains(consentKey + "+photos-followups") }

    func grantPhotoConsent() { settings.aiConsent.formUnion([consentKey, consentKey + "+photos-followups"]) }

    func grantAIConsent() { settings.aiConsent.insert(consentKey) }

    /// Consent belongs to whoever receives the words: the user's provider, or the default model.
    private var consentKey: String { usesHostedModel ? "default-model" : settings.providerID }

    /// Model settings for anything that carries the user's own words: nil until they agreed.
    var consentedLLMConfig: LLMConfig? { hasAIConsent ? llmConfig : nil }

    var captureService: CaptureService {
        let config = consentedLLMConfig
        let known = config == nil ? KnownNames() : KnownNames(entries: (try? database.entries()) ?? [], catalog: measureCatalog, shelves: shelves.shelves)
        let classifier = LLMRecordClassifier(client: chatClient, config: { config }, known: known)
        return CaptureService(database: database, classifier: classifier)
    }

    // MARK: Import from other apps (PRD E7)

    struct ImportResult: Equatable {
        var ids: [String] = []
        var alreadyHere = 0
        var added: Int { ids.count }
    }

    /// Importing the same file twice adds nothing: same moment and same words are the same record.
    func importRecords(_ records: [ImportedRecord], into category: RecordCategory) throws -> ImportResult {
        func key(_ date: Date, _ body: String) -> String { "\(date.unixMillis / 1000)|\(body.trimmingCharacters(in: .whitespacesAndNewlines))" }
        var known = Set(try database.entries().map { key($0.occurredAt, $0.body) })
        var drafts: [RecordDraft] = []
        for record in records where known.insert(key(record.date, record.body)).inserted {
            drafts.append(RecordDraft(category: category, body: record.body, data: category == .ledger ? record.ledger?.json : nil,
                                      occurredAt: record.date))
        }
        var result = ImportResult(alreadyHere: records.count - drafts.count)
        result.ids = try database.add(drafts, source: .imported, captureID: UUIDv7.make()).map(\.id)
        didChangeData()
        return result
    }

    func undoImport(_ result: ImportResult) {
        try? database.deleteEntries(ids: result.ids)
        didChangeData()
    }

    // MARK: Saving from Talk (PRD B8)

    /// Saves confirmed records together with the line in the conversation that leads back to them.
    func keepFromTalk(_ drafts: [RecordDraft]) throws -> [RecordEntry] {
        guard !drafts.isEmpty else { return [] }
        var names: [String] = []
        for draft in drafts {
            let name = String(localized: draft.category.title)
            if !names.contains(name) { names.append(name) }
        }
        let line = try database.addMessage(role: .event, content: drafts.allSatisfy { $0.change != nil } ? String(localized: "To-do updated")
                                               : String(localized: "Saved to \(names.joined(separator: ", "))"), face: nil)
        do {
            return try captureService.keep(drafts, source: .chat, messageID: line.id)
        } catch {
            try? database.deleteMessage(id: line.id)
            throw error
        }
    }

    // MARK: Shelves (PRD C2)

    var shelves: ShelfList { ShelfList.decode((try? database.document(.shelves))?.content) }

    /// A tag's own place if it has one, otherwise just the tag.
    func scope(for tag: String) -> RecordScope {
        shelves.shelves.first { $0.tags.count == 1 && Tags.contains($0.tags, tag) }.map(RecordScope.shelf) ?? .tag(tag)
    }

    func updateShelves(_ change: (inout ShelfList) -> Void) {
        var list = shelves
        change(&list)
        try? database.setDocument(.shelves, list.json, origin: .user)
        didChangeData()
    }

    // MARK: Names of measures

    var measureCatalog: MeasureCatalog { MeasureCatalog.decode((try? database.document(.measureCatalog))?.content) }

    func updateMeasureCatalog(_ change: (inout MeasureCatalog) -> Void) {
        var catalog = measureCatalog
        change(&catalog)
        try? database.setDocument(.measureCatalog, catalog.json, origin: .user)
        didChangeData()
    }

    // MARK: Numbers in records saved before they were read (PRD C4)

    /// How many are left while earlier records are being read; nil when idle.
    private(set) var earlierLeft: Int?

    func earlierRecords(in category: RecordCategory) -> [RecordEntry] {
        guard [.ledger, .health].contains(category) else { return [] }
        return ((try? database.entries(in: category)) ?? []).filter(\.mayHoldUnreadNumbers)
    }

    /// Reads them one by one; only `data` changes, never the words or the date. False = the model couldn't be
    /// reached; what was read so far is kept and the rest can be tried again.
    func readEarlierRecords(in category: RecordCategory) async -> Bool {
        guard earlierLeft == nil, let config = consentedLLMConfig else { return false }
        let entries = earlierRecords(in: category)
        defer { earlierLeft = nil; didChangeData() }
        for (index, entry) in entries.enumerated() {
            earlierLeft = entries.count - index
            let classifier = LLMRecordClassifier(client: chatClient, config: { config },
                                                 known: KnownNames(entries: (try? database.entries(in: category)) ?? [], catalog: measureCatalog),
                                                 now: { entry.occurredAt })
            guard let drafts = try? await withTimeout(seconds: AppConfig.BYOK.classifyTimeout, {
                try await classifier.classify(entry.body, into: category)
            }) else { return false }
            let data: String?
            if category == .ledger {
                // One record holds one amount: keep the first, as the words were read before.
                let ledger = drafts.lazy.compactMap { LedgerData.decode($0.data) }.first ?? LedgerData.parse(entry.body)
                data = ledger.json
            } else {
                data = RecordData(measures: drafts.flatMap { RecordData.decode($0.data)?.measures ?? [] }).json
            }
            try? database.setData(id: entry.id, data: data)
        }
        return true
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
        try await BackupService.makeFile(try database.backupContent(settings: settings.backupValue, withConversation: settings.backupIncludesChat), passphrase: passphrase)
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
