import XCTest
@testable import MirrorSoul

@MainActor
final class AppLockTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!
    private var keychain: KeychainStore!

    override func setUp() {
        suite = "lock-" + UUID().uuidString
        defaults = UserDefaults(suiteName: suite)
        keychain = KeychainStore(service: suite)
    }

    override func tearDown() {
        try? keychain.set(nil, account: "pinHash")
        defaults.removePersistentDomain(forName: suite)
    }

    private func make() -> AppLock { AppLock(defaults: defaults, keychain: keychain) }

    func testLocksOnColdStartAndOpensOnlyWithThePIN() async throws {
        let first = make()
        XCTAssertFalse(first.isLocked)
        try await first.enable(pin: "204816")
        XCTAssertFalse(first.isLocked)
        XCTAssertFalse((keychain.get(account: "pinHash") ?? "").contains("204816"))

        let relaunched = make()
        XCTAssertTrue(relaunched.isLocked)
        let wrong = await relaunched.unlock(pin: "000000")
        XCTAssertFalse(wrong)
        XCTAssertTrue(relaunched.isLocked)
        let right = await relaunched.unlock(pin: "204816")
        XCTAssertTrue(right)
        XCTAssertFalse(relaunched.isLocked)
    }

    func testWithinTheChosenHourARestartedAppStaysOpen() async throws {
        let start = Date(timeIntervalSince1970: 1_000_000)
        func leave(after timeout: Int) async throws {
            let lock = AppLock(defaults: defaults, keychain: keychain, now: start, uptime: 5_000)
            try await lock.enable(pin: "204816")
            _ = await lock.unlock(pin: "204816", now: start)
            lock.timeout = timeout
            lock.didEnterBackground(now: start, uptime: 5_000)
        }
        func isLocked(after seconds: TimeInterval, uptime: TimeInterval? = nil) -> Bool {
            AppLock(defaults: defaults, keychain: keychain, now: start + seconds, uptime: uptime ?? 5_000 + seconds).isLocked
        }
        try await leave(after: 3600)
        XCTAssertFalse(isLocked(after: 1800))
        XCTAssertTrue(isLocked(after: 1800), "good for one start only")
        try await leave(after: 3600)
        XCTAssertTrue(isLocked(after: 3601))
        try await leave(after: 3600)
        XCTAssertTrue(isLocked(after: 1800, uptime: 90_000), "the clock was set back")
        try await leave(after: 3600)
        XCTAssertTrue(isLocked(after: 1800, uptime: 60), "the phone was restarted")
        try await leave(after: 0)
        XCTAssertTrue(isLocked(after: 1))
    }

    func testAPhoneRestoredWithoutThePINAsksForItsPasscodeInstead() async throws {
        let old = make()
        try await old.enable(pin: "204816")
        XCTAssertFalse(make().needsPhonePasscode)
        try keychain.set(nil, account: "pinHash") // what a restored iCloud backup looks like
        let restored = make()
        XCTAssertTrue(restored.isLocked, "never opens by itself")
        XCTAssertTrue(restored.needsPhonePasscode)
        let opened = await restored.unlock(pin: "204816")
        XCTAssertFalse(opened)
    }

    func testFiveWrongPINsMakeEvenTheRightOneWait() async throws {
        try await make().enable(pin: "204816")
        let now = Date(timeIntervalSince1970: 1_000)
        let lock = make()
        for _ in 0..<5 { _ = await lock.unlock(pin: "111111", now: now) }
        // Relaunching doesn't reset the wait.
        let relaunched = make()
        let early = await relaunched.unlock(pin: "204816", now: now.addingTimeInterval(10))
        XCTAssertFalse(early)
        let later = await relaunched.unlock(pin: "204816", now: now.addingTimeInterval(31))
        XCTAssertTrue(later)
    }

    func testBackgroundTimeout() async throws {
        let lock = make()
        try await lock.enable(pin: "204816")
        lock.timeout = 60
        let start = Date(timeIntervalSince1970: 1_000)
        lock.didEnterBackground(now: start)
        lock.willEnterForeground(now: start.addingTimeInterval(20))
        XCTAssertFalse(lock.isLocked)
        lock.didEnterBackground(now: start)
        lock.willEnterForeground(now: start.addingTimeInterval(61))
        XCTAssertTrue(lock.isLocked)
    }

    func testMissingHashNeverOpensTheApp() async throws {
        try await make().enable(pin: "204816")
        try keychain.set(nil, account: "pinHash")
        let lock = make()
        XCTAssertTrue(lock.isLocked)
        let opened = await lock.unlock(pin: "204816")
        XCTAssertFalse(opened)
    }
}
