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
