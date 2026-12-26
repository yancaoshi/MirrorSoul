import Foundation
import LocalAuthentication
import Observation
import Sodium

/// Optional app lock (PRD D8): Face ID / Touch ID with a 6-digit app PIN behind it.
/// It never falls back to the phone's passcode: the point is that whoever holds the unlocked phone stays out.
@MainActor
@Observable
final class AppLock {
    static let pinLength = 6
    static let freeAttempts = 5
    static let retryDelay: TimeInterval = 30
    /// Seconds in the background before it locks.
    static let timeouts = [0, 60, 300]

    private(set) var isEnabled: Bool
    private(set) var isLocked: Bool
    /// No PIN is accepted before this moment (after five wrong ones). Survives a relaunch.
    private(set) var retryAt: Date?
    var timeout: Int { didSet { defaults.set(timeout, forKey: Key.timeout) } }

    private let defaults: UserDefaults
    private let keychain: KeychainStore
    private var backgroundedAt: Date?
    private var failures: Int { didSet { defaults.set(failures, forKey: Key.failures) } }

    private enum Key {
        static let enabled = "ms.lock.enabled"
        static let timeout = "ms.lock.timeout"
        static let failures = "ms.lock.failures"
        static let retryAt = "ms.lock.retryAt"
        static let account = "pinHash"
    }

    init(defaults: UserDefaults = .standard, keychain: KeychainStore = KeychainStore(service: "dev.lecode.mirrorsoul.lock")) {
        self.defaults = defaults
        self.keychain = keychain
        let enabled = defaults.bool(forKey: Key.enabled)
        isEnabled = enabled
        isLocked = enabled
        timeout = defaults.integer(forKey: Key.timeout)
        failures = defaults.integer(forKey: Key.failures)
        retryAt = defaults.object(forKey: Key.retryAt) as? Date
    }

    func enable(pin: String) async throws {
        let hash = await Task.detached { () -> String? in
            let sodium = Sodium()
            return sodium.pwHash.str(passwd: Bytes(pin.utf8), opsLimit: sodium.pwHash.OpsLimitInteractive, memLimit: sodium.pwHash.MemLimitInteractive)
        }.value
        guard let hash else { throw BackupError.failed }
        try keychain.set(hash, account: Key.account)
        clearFailures()
        isEnabled = true
        defaults.set(true, forKey: Key.enabled)
    }

    func disable() {
        try? keychain.set(nil, account: Key.account)
        defaults.removeObject(forKey: Key.enabled)
        isEnabled = false
        isLocked = false
        clearFailures()
    }

    /// Checks the PIN and unlocks. Five wrong ones start a 30-second wait before each further try.
    func unlock(pin: String, now: Date = Date()) async -> Bool {
        if let retryAt, now < retryAt { return false }
        // A missing hash must not open the app: only "Delete all data" gets past it.
        let hash = keychain.get(account: Key.account) ?? ""
        let matches = await Task.detached { !hash.isEmpty && Sodium().pwHash.strVerify(hash: hash, passwd: Bytes(pin.utf8)) }.value
        if matches {
            clearFailures()
            isLocked = false
        } else {
            failures += 1
            if failures >= Self.freeAttempts {
                retryAt = now.addingTimeInterval(Self.retryDelay)
                defaults.set(retryAt, forKey: Key.retryAt)
            }
        }
        return matches
    }

    var biometry: LABiometryType {
        let context = LAContext()
        return context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) ? context.biometryType : .none
    }

    func unlockWithBiometrics() async {
        guard isLocked, biometry != .none else { return }
        let context = LAContext()
        context.localizedFallbackTitle = "" // our own PIN pad is right there
        let passed = (try? await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                                                        localizedReason: String(localized: "Open MirrorSoul"))) ?? false
        if passed {
            clearFailures()
            isLocked = false
        }
    }

    func didEnterBackground(now: Date = Date()) {
        guard isEnabled, !isLocked else { return }
        backgroundedAt = now
        if timeout == 0 { isLocked = true }
    }

    func willEnterForeground(now: Date = Date()) {
        defer { backgroundedAt = nil }
        guard isEnabled, let backgroundedAt else { return }
        // A clock set back counts as time passed.
        let away = now.timeIntervalSince(backgroundedAt)
        if away < 0 || away >= TimeInterval(timeout) { isLocked = true }
    }

    private func clearFailures() {
        failures = 0
        retryAt = nil
        defaults.removeObject(forKey: Key.retryAt)
    }
}
