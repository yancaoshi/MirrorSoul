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
    /// Seconds away before it asks again. Within that time not even a restarted app asks.
    static let timeouts = [0, 60, 300, 900, 3600]

    private(set) var isEnabled: Bool
    private(set) var isLocked: Bool
    /// No PIN is accepted before this moment (after five wrong ones). Survives a relaunch.
    private(set) var retryAt: Date?
    var timeout: Int { didSet { defaults.set(timeout, forKey: Key.timeout) } }

    private let defaults: UserDefaults
    private let keychain: KeychainStore
    /// When the user left while it was open, on two clocks: the phone's date can be set back, the time since
    /// the phone started can't. Kept across launches, since iOS closes apps in the background.
    private struct Leave: Codable {
        var date: Date
        var uptime: TimeInterval
    }
    private var left: Leave? {
        didSet { defaults.set(left.flatMap { try? JSONEncoder().encode($0) }, forKey: Key.left) }
    }

    /// Seconds since the phone started, sleep included.
    nonisolated static var uptime: TimeInterval { TimeInterval(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000 }

    private var failures: Int { didSet { defaults.set(failures, forKey: Key.failures) } }

    private enum Key {
        static let enabled = "ms.lock.enabled"
        static let timeout = "ms.lock.timeout"
        static let failures = "ms.lock.failures"
        static let retryAt = "ms.lock.retryAt"
        static let left = "ms.lock.left"
        static let account = "pinHash"
    }

    init(defaults: UserDefaults = .standard, keychain: KeychainStore = KeychainStore(service: "dev.lecode.mirrorsoul.lock"),
         now: Date = Date(), uptime: TimeInterval = AppLock.uptime) {
        self.defaults = defaults
        self.keychain = keychain
        let enabled = defaults.bool(forKey: Key.enabled)
        isEnabled = enabled
        isLocked = enabled
        timeout = defaults.integer(forKey: Key.timeout)
        failures = defaults.integer(forKey: Key.failures)
        retryAt = defaults.object(forKey: Key.retryAt) as? Date
        if enabled, let left = defaults.data(forKey: Key.left).flatMap({ try? JSONDecoder().decode(Leave.self, from: $0) }) {
            isLocked = !Self.isRecent(left, timeout: timeout, now: now, uptime: uptime)
        }
        // Used once: an app that ends without going to the background starts locked.
        defaults.removeObject(forKey: Key.left)
    }

    private static func isRecent(_ left: Leave, timeout: Int, now: Date, uptime: TimeInterval) -> Bool {
        let range = 0..<TimeInterval(timeout)
        return range.contains(now.timeIntervalSince(left.date)) && range.contains(uptime - left.uptime)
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
        left = nil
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

    /// A phone restored from an iCloud backup has the lock switched on but no PIN: that never leaves the old phone.
    /// No PIN can open it then, so the phone's own passcode does, once, and the lock is off until a new PIN is set.
    var needsPhonePasscode: Bool { isLocked && keychain.isMissing(account: Key.account) }

    func unlockWithPhonePasscode() async {
        guard needsPhonePasscode else { return }
        let passed = (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication,
                                                            localizedReason: String(localized: "Open MirrorSoul"))) ?? false
        if passed, needsPhonePasscode { disable() }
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

    func didEnterBackground(now: Date = Date(), uptime: TimeInterval = AppLock.uptime) {
        guard isEnabled, !isLocked else { return }
        if timeout == 0 { isLocked = true } else { left = Leave(date: now, uptime: uptime) }
    }

    func willEnterForeground(now: Date = Date(), uptime: TimeInterval = AppLock.uptime) {
        guard let left else { return }
        self.left = nil
        if isEnabled, !Self.isRecent(left, timeout: timeout, now: now, uptime: uptime) { isLocked = true }
    }

    private func clearFailures() {
        failures = 0
        retryAt = nil
        defaults.removeObject(forKey: Key.retryAt)
    }
}
