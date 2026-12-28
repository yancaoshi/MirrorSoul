import Foundation

/// App-wide constants. Mirrors the UniverSoul convention: one place for ids, keys and versions.
enum AppConfig {
    static let bundleID = "dev.lecode.mirrorsoul"
    static let displayName = "MirrorSoul"

    static var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"
    }

    static var buildNumber: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }

    static var fullVersionString: String {
        #if DEBUG
        return "v\(appVersion) (\(buildNumber)) α"
        #else
        return "v\(appVersion) (\(buildNumber))"
        #endif
    }

    enum Storage {
        static let databaseFileName = "mirrorsoul.sqlite"
        static let personaResource = "mirror_persona"
    }

    enum Keys {
        static let onboardingDone = "ms.onboardingDone"
        static let hue = "ms.hue"
        static let brightness = "ms.brightness"
        static let face = "ms.face"
        static let providerID = "ms.byok.providerID"
        static let baseURL = "ms.byok.baseURL"
        static let model = "ms.byok.model"
        static let aiConsent = "ms.aiConsent"
        static let journalCalendar = "ms.journal.calendar"
        static let lastBackupAt = "ms.lastBackupAt"
        static let lastCheckInAt = "ms.lastCheckInAt"
        static let paper = "ms.journal.paper"
        static let statsPeriod = "ms.stats.period"
        static let chatKeeping = "ms.chat.keepDays"
        static let backupChat = "ms.backup.chat"
        static let jotHinted = "ms.jot.hinted"
    }

    enum BYOK {
        static let keychainService = "dev.lecode.mirrorsoul.byok"
        static let apiKeyAccount = "apiKey"
        static let requestTimeout: TimeInterval = 45
        static let classifyTimeout: TimeInterval = 20
        /// Recent messages sent with each chat request (SCHEMA §5 layer 5, simplified).
        static let historyWindow = 20
    }

    /// Product switches. Each one names why it exists and when to flip it.
    enum Features {
        /// "Get a key" links to provider consoles in Model settings.
        /// Off for the first App Store submission (review has rejected BYOK apps that point users
        /// to buy keys elsewhere, guideline 3.1.1). Planned to turn on after approval (PRD B4).
        static let showsKeyConsoleLinks = false
    }
}
