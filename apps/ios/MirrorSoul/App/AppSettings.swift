import Foundation
import Observation

/// Non-secret preferences in UserDefaults (PRD §6.2). The API key is in the Keychain.
@MainActor
@Observable
final class AppSettings {
    private let defaults: UserDefaults

    var onboardingDone: Bool { didSet { defaults.set(onboardingDone, forKey: AppConfig.Keys.onboardingDone) } }
    /// Theme colour as a position on the rainbow, 0 (red) … 1 (violet).
    var hue: Double { didSet { defaults.set(hue, forKey: AppConfig.Keys.hue); ThemeStore.shared.use(hue) } }
    var brightness: Brightness { didSet { defaults.set(brightness.rawValue, forKey: AppConfig.Keys.brightness) } }
    var face: MirrorFace { didSet { defaults.set(face.rawValue, forKey: AppConfig.Keys.face) } }
    var providerID: String { didSet { defaults.set(providerID, forKey: AppConfig.Keys.providerID) } }
    var baseURL: String { didSet { defaults.set(baseURL, forKey: AppConfig.Keys.baseURL) } }
    var model: String { didSet { defaults.set(model, forKey: AppConfig.Keys.model) } }
    /// Faces the user has already seen the one-time explanation for.
    var seenFaces: Set<String> { didSet { defaults.set(Array(seenFaces), forKey: "ms.seenFaces") } }
    /// Providers the user agreed to send data to (PRD B3a). A new provider asks again.
    var aiConsent: Set<String> { didSet { defaults.set(Array(aiConsent), forKey: AppConfig.Keys.aiConsent) } }

    /// Journal paper (PRD D11).
    var paper: JournalPaper { didSet { defaults.set(paper.rawValue, forKey: AppConfig.Keys.paper) } }
    /// Off unless the user chooses otherwise: nothing disappears by itself unasked.
    var chatKeeping: ChatKeeping { didSet { defaults.set(chatKeeping.rawValue, forKey: AppConfig.Keys.chatKeeping) } }
    /// Whether a full backup holds the conversation.
    var backupIncludesChat: Bool { didSet { defaults.set(backupIncludesChat, forKey: AppConfig.Keys.backupChat) } }
    /// When Talk last asked how a conversation felt (asked at most every few days).
    var lastCheckInAt: Date? { didSet { defaults.set(lastCheckInAt, forKey: AppConfig.Keys.lastCheckInAt) } }
    /// When the user last saved a full backup somewhere. Nil = never.
    var lastBackupAt: Date? { didSet { defaults.set(lastBackupAt, forKey: AppConfig.Keys.lastBackupAt) } }

    init(defaults: UserDefaults = .standard, catalog: LLMCatalog) {
        self.defaults = defaults
        onboardingDone = defaults.bool(forKey: AppConfig.Keys.onboardingDone)
        hue = defaults.object(forKey: AppConfig.Keys.hue) as? Double ?? Spectrum.defaultPosition
        brightness = Brightness(rawValue: defaults.string(forKey: AppConfig.Keys.brightness) ?? "") ?? .system
        face = MirrorFace(rawValue: defaults.string(forKey: AppConfig.Keys.face) ?? "") ?? .honest
        let provider = catalog.defaultProvider
        providerID = defaults.string(forKey: AppConfig.Keys.providerID) ?? provider?.id ?? "custom"
        baseURL = defaults.string(forKey: AppConfig.Keys.baseURL) ?? provider?.baseUrl ?? ""
        model = defaults.string(forKey: AppConfig.Keys.model) ?? provider?.defaultModelId ?? ""
        seenFaces = Set(defaults.stringArray(forKey: "ms.seenFaces") ?? [])
        aiConsent = Set(defaults.stringArray(forKey: AppConfig.Keys.aiConsent) ?? [])
        lastBackupAt = defaults.object(forKey: AppConfig.Keys.lastBackupAt) as? Date
        lastCheckInAt = defaults.object(forKey: AppConfig.Keys.lastCheckInAt) as? Date
        backupIncludesChat = defaults.object(forKey: AppConfig.Keys.backupChat) as? Bool ?? true
        chatKeeping = ChatKeeping(rawValue: defaults.integer(forKey: AppConfig.Keys.chatKeeping)) ?? .always
        paper = JournalPaper(rawValue: defaults.string(forKey: AppConfig.Keys.paper) ?? "") ?? .auto
        ThemeStore.shared.use(hue)
    }

    /// Clears every preference (PRD D9).
    func resetAll(catalog: LLMCatalog) {
        let keys = [AppConfig.Keys.onboardingDone, AppConfig.Keys.hue, AppConfig.Keys.brightness, AppConfig.Keys.face,
                    AppConfig.Keys.providerID, AppConfig.Keys.baseURL,
                    AppConfig.Keys.model, "ms.seenFaces", AppConfig.Keys.aiConsent,
                    AppConfig.Keys.journalCalendar, AppConfig.Keys.lastBackupAt, AppConfig.Keys.lastCheckInAt, AppConfig.Keys.paper, "ms.calendar.period",
                    AppConfig.Keys.statsPeriod, AppConfig.Keys.jotHinted, AppConfig.Keys.chatKeeping, AppConfig.Keys.backupChat]
        defer { keys.forEach { defaults.removeObject(forKey: $0) } }
        let provider = catalog.defaultProvider
        onboardingDone = false
        hue = Spectrum.defaultPosition
        brightness = .system
        face = .honest
        providerID = provider?.id ?? "custom"
        baseURL = provider?.baseUrl ?? ""
        model = provider?.defaultModelId ?? ""
        seenFaces = []
        aiConsent = []
        lastBackupAt = nil
        lastCheckInAt = nil
        chatKeeping = .always
        backupIncludesChat = true
        paper = .auto
    }

    // MARK: Backup (docs/BACKUP.md §3): non-secret preferences only

    var backupValue: BackupContent.Settings {
        .init(hue: hue, brightness: brightness.rawValue, face: face.rawValue, providerId: providerID, baseUrl: baseURL,
              model: model, paper: paper.rawValue)
    }

    func apply(_ backup: BackupContent.Settings) {
        hue = min(max(backup.hue, 0), 1)
        brightness = Brightness(rawValue: backup.brightness) ?? .system
        face = MirrorFace(rawValue: backup.face) ?? .honest
        providerID = backup.providerId
        baseURL = backup.baseUrl
        model = backup.model
        paper = backup.paper.flatMap(JournalPaper.init(rawValue:)) ?? .auto
        // A file may point at a different server: agree again before any words go there.
        aiConsent = []
    }
}
