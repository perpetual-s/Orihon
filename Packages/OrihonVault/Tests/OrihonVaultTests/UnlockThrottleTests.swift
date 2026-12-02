import Foundation
import Testing
@testable import OrihonVault

/// A clock the test moves by hand, in place of the device's seconds-since-boot.
final class ManualClock: UptimeClock, @unchecked Sendable {
    // `seconds` is only touched under `lock`.
    private let lock = NSLock()
    private var seconds: TimeInterval

    init(_ seconds: TimeInterval = 1_000) {
        self.seconds = seconds
    }

    func now() -> TimeInterval {
        lock.withLock { seconds }
    }

    func advance(by interval: TimeInterval) {
        lock.withLock { seconds += interval }
    }

    /// A reboot: the clock starts again and now reads `uptime`.
    func reboot(uptime: TimeInterval) {
        lock.withLock { seconds = uptime }
    }
}

/// A secret store that reports each load, so a test can look at the vault mid-check.
final class ProbingSecretStore: DeviceSecretStore, @unchecked Sendable {
    private let wrapped: any DeviceSecretStore
    private let onLoad: @Sendable () -> Void

    init(wrapping wrapped: any DeviceSecretStore, onLoad: @escaping @Sendable () -> Void) {
        self.wrapped = wrapped
        self.onLoad = onLoad
    }

    func loadSecret() throws -> Data? {
        onLoad()
        return try wrapped.loadSecret()
    }

    func saveSecret(_ secret: Data) throws {
        try wrapped.saveSecret(secret)
    }

    func deleteSecret() throws {
        try wrapped.deleteSecret()
    }
}

@Suite("Passcode attempt limit")
final class UnlockThrottleTests {
    let sandbox: Sandbox
    let clock = ManualClock()

    init() throws {
        sandbox = try Sandbox()
    }

    deinit {
        sandbox.removeAll()
    }

    private var throttleFile: URL {
        sandbox.vaultDirectory.appendingPathComponent("throttle.json")
    }

    private func openVault(secretStore: (any DeviceSecretStore)? = nil, clock: ManualClock? = nil) throws -> Vault {
        try Vault(
            directory: sandbox.vaultDirectory, secretStore: secretStore ?? sandbox.secretStore,
            biometricKeyStore: sandbox.biometricStore, configuration: fastConfiguration, clock: clock ?? self.clock)
    }

    /// A locked vault whose passcode is `testPasscode`.
    private func lockedVault(secretStore: (any DeviceSecretStore)? = nil, clock: ManualClock? = nil) throws -> Vault {
        let vault = try openVault(secretStore: secretStore, clock: clock)
        try vault.setPasscode(testPasscode)
        vault.lock()
        return vault
    }

    private func writeCount(_ record: UnlockThrottle.Record) throws {
        try JSONEncoder().encode(record).write(to: throttleFile)
    }

    private func enterWrongPasscode(_ vault: Vault, times: Int) {
        for _ in 0..<times {
            #expect(throws: VaultError.wrongPasscode) { try vault.unlock(passcode: "wrong") }
        }
    }

    @Test func theScheduleGrowsAfterFiveFailures() {
        #expect(UnlockThrottle.delay(afterFailures: 0) == 0)
        #expect(UnlockThrottle.delay(afterFailures: 4) == 0)
        #expect(UnlockThrottle.delay(afterFailures: 5) == 60)
        #expect(UnlockThrottle.delay(afterFailures: 6) == 300)
        #expect(UnlockThrottle.delay(afterFailures: 7) == 900)
        #expect(UnlockThrottle.delay(afterFailures: 8) == 900)
        #expect(UnlockThrottle.delay(afterFailures: 9) == 3_600)
        #expect(UnlockThrottle.delay(afterFailures: 500) == 3_600)
    }

    @Test func fourWrongPasscodesCostNothing() throws {
        let vault = try lockedVault()
        enterWrongPasscode(vault, times: 4)
        #expect(vault.secondsUntilUnlockAllowed == 0)
        try vault.unlock(passcode: testPasscode)
        #expect(vault.state == .unlocked)
    }

    @Test func theRightPasscodeClearsTheCount() throws {
        let vault = try lockedVault()
        enterWrongPasscode(vault, times: 4)
        try vault.unlock(passcode: testPasscode)
        vault.lock()
        // Without the reset this would be failures five to eight and start a wait.
        enterWrongPasscode(vault, times: 4)
        #expect(vault.secondsUntilUnlockAllowed == 0)
        try vault.unlock(passcode: testPasscode)
    }

    @Test func theFifthWrongPasscodeStartsAWaitEvenForTheRightOne() throws {
        let vault = try lockedVault()
        enterWrongPasscode(vault, times: 5)
        #expect(vault.secondsUntilUnlockAllowed == 60)
        #expect(throws: VaultError.tooManyAttempts(retryAfterSeconds: 60)) { try vault.unlock(passcode: testPasscode) }
        #expect(vault.state == .locked)

        clock.advance(by: 59)
        #expect(throws: VaultError.tooManyAttempts(retryAfterSeconds: 1)) { try vault.unlock(passcode: testPasscode) }

        clock.advance(by: 1)
        try vault.unlock(passcode: testPasscode)
        #expect(vault.state == .unlocked)
    }

    @Test func waitsGrowWithEachFurtherWrongPasscode() throws {
        let vault = try lockedVault()
        enterWrongPasscode(vault, times: 4)
        for expected in [60, 300, 900, 900, 3_600, 3_600] {
            enterWrongPasscode(vault, times: 1)
            #expect(vault.secondsUntilUnlockAllowed == expected)
            clock.advance(by: TimeInterval(expected))
        }
        try vault.unlock(passcode: testPasscode)
    }

    @Test func aTryDuringAWaitIsNotCheckedAndDoesNotExtendTheWait() throws {
        let vault = try lockedVault()
        enterWrongPasscode(vault, times: 5)
        clock.advance(by: 30)
        for _ in 0..<3 {
            #expect(throws: VaultError.tooManyAttempts(retryAfterSeconds: 30)) { try vault.unlock(passcode: "wrong") }
        }
        clock.advance(by: 30)
        // Still the sixth failure's wait next, not a later one: the refused tries were not counted.
        enterWrongPasscode(vault, times: 1)
        #expect(vault.secondsUntilUnlockAllowed == 300)
    }

    @Test func theWaitSurvivesReopeningTheVault() throws {
        enterWrongPasscode(try lockedVault(), times: 5)
        let reopened = try openVault()
        #expect(reopened.secondsUntilUnlockAllowed == 60)
        #expect(throws: VaultError.tooManyAttempts(retryAfterSeconds: 60)) { try reopened.unlock(passcode: testPasscode) }
    }

    /// The clock restarts at boot. After a reboot only the time since boot counts as waited.
    @Test func aRebootDoesNotShortenTheWait() throws {
        let vault = try lockedVault()
        enterWrongPasscode(vault, times: 5)
        clock.reboot(uptime: 5)
        #expect(vault.secondsUntilUnlockAllowed == 55)
        clock.advance(by: 54.5)
        #expect(vault.secondsUntilUnlockAllowed == 1)
        clock.advance(by: 0.5)
        try vault.unlock(passcode: testPasscode)
    }

    /// The accepted cost of never trusting anything but the clock: a failure 30 seconds into one
    /// boot, then a reboot. Once the new boot's clock passes 30 it looks like the same boot, so
    /// the wait ends 90 seconds after the reboot instead of 60. Longer, never shorter.
    @Test func aRebootCanLengthenTheWaitButNeverPastTwice() throws {
        let earlyClock = ManualClock(30)
        let vault = try lockedVault(clock: earlyClock)
        enterWrongPasscode(vault, times: 5)
        earlyClock.reboot(uptime: 29.5)
        #expect(vault.secondsUntilUnlockAllowed == 31)
        earlyClock.advance(by: 0.5)
        #expect(vault.secondsUntilUnlockAllowed == 60)
        earlyClock.advance(by: 60)
        try vault.unlock(passcode: testPasscode)
    }

    /// If the count cannot be written, the passcode must not be checked at all: otherwise a full
    /// or read-only disk would hand out unlimited tries.
    @Test func aCountThatCannotBeSavedStopsTheCheck() throws {
        let secretLoads = Recorder<Void>()
        let probing = ProbingSecretStore(wrapping: sandbox.secretStore) { secretLoads.record(()) }
        let vault = try lockedVault(secretStore: probing)
        let loadsBefore = secretLoads.values.count

        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: sandbox.vaultDirectory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sandbox.vaultDirectory.path) }

        #expect {
            try vault.unlock(passcode: testPasscode)
        } throws: { error in
            if case VaultError.storageFailure = error { true } else { false }
        }
        #expect(vault.state == .locked)
        #expect(secretLoads.values.count == loadsBefore, "the passcode check was reached")
    }

    /// Two tries must never read the same count. With four failures on record, sixteen tries
    /// at once may test one passcode; the other fifteen must be refused.
    @Test func triesAtTheSameTimeGetOneCheckBetweenThem() throws {
        let vault = try lockedVault()
        enterWrongPasscode(vault, times: 4)

        let outcomes = Recorder<VaultError?>()
        DispatchQueue.concurrentPerform(iterations: 16) { _ in
            do {
                try vault.unlock(passcode: "wrong")
                outcomes.record(nil)
            } catch {
                outcomes.record(error as? VaultError)
            }
        }
        #expect(outcomes.values.count == 16)
        #expect(outcomes.values.filter { $0 == .wrongPasscode }.count == 1)
        #expect(outcomes.values.filter { $0 == .tooManyAttempts(retryAfterSeconds: 60) }.count == 15)
    }

    @Test func aRefusedTryNeverReachesThePasscodeCheck() throws {
        let secretLoads = Recorder<Void>()
        let probing = ProbingSecretStore(wrapping: sandbox.secretStore) { secretLoads.record(()) }
        let vault = try lockedVault(secretStore: probing)
        enterWrongPasscode(vault, times: 5)
        let loadsBefore = secretLoads.values.count
        for _ in 0..<3 {
            #expect(throws: VaultError.tooManyAttempts(retryAfterSeconds: 60)) { try vault.unlock(passcode: testPasscode) }
        }
        #expect(secretLoads.values.count == loadsBefore)
    }

    @Test func aFailureThatNeverTestedThePasscodeLeavesNoCountBehind() throws {
        let vault = try lockedVault()
        try sandbox.secretStore.deleteSecret()
        #expect(throws: VaultError.deviceSecretMissing) { try vault.unlock(passcode: testPasscode) }
        #expect(!FileManager.default.fileExists(atPath: throttleFile.path))
    }

    /// A count left by an earlier vault in the same directory must not follow a new passcode.
    @Test func settingAPasscodeClearsAStaleCount() throws {
        let vault = try openVault()
        try writeCount(UnlockThrottle.Record(
            failedAttempts: 9, lastAttemptUptime: clock.now()))
        #expect(vault.secondsUntilUnlockAllowed == 3_600)
        try vault.setPasscode(testPasscode)
        vault.lock()
        #expect(vault.secondsUntilUnlockAllowed == 0)
        #expect(!FileManager.default.fileExists(atPath: throttleFile.path))
    }

    /// A damaged file can decode to any number. The next try must not overflow on it.
    @Test func aHugeCountCannotBreakTheNextTry() throws {
        let vault = try lockedVault()
        try writeCount(UnlockThrottle.Record(
            failedAttempts: .max, lastAttemptUptime: clock.now() - 10_000))
        #expect(vault.secondsUntilUnlockAllowed == 0)
        enterWrongPasscode(vault, times: 1)
        #expect(vault.secondsUntilUnlockAllowed == 3_600)
        clock.advance(by: 3_600)
        try vault.unlock(passcode: testPasscode)
    }

    @Test func checkingTheOldPasscodeForAChangeCountsToo() throws {
        let vault = try lockedVault()
        for _ in 0..<5 {
            #expect(throws: VaultError.wrongPasscode) { try vault.changePasscode(from: "wrong", to: "new") }
        }
        #expect(throws: VaultError.tooManyAttempts(retryAfterSeconds: 60)) {
            try vault.changePasscode(from: testPasscode, to: "new")
        }
        #expect(throws: VaultError.tooManyAttempts(retryAfterSeconds: 60)) { try vault.unlock(passcode: testPasscode) }
        clock.advance(by: 60)
        try vault.changePasscode(from: testPasscode, to: "new")
        try vault.unlock(passcode: "new")
    }

    /// A missing device secret fails before any passcode is tested, so it must not use up tries
    /// or disturb a count that is already running.
    @Test func failuresThatNeverTestedThePasscodeDoNotCount() throws {
        let vault = try lockedVault()
        enterWrongPasscode(vault, times: 3)

        let secret = try #require(try sandbox.secretStore.loadSecret())
        try sandbox.secretStore.deleteSecret()
        for _ in 0..<6 {
            #expect(throws: VaultError.deviceSecretMissing) { try vault.unlock(passcode: testPasscode) }
        }
        try sandbox.secretStore.saveSecret(secret)

        enterWrongPasscode(vault, times: 1)
        #expect(vault.secondsUntilUnlockAllowed == 0, "three failures plus one is four, still free")
        enterWrongPasscode(vault, times: 1)
        #expect(vault.secondsUntilUnlockAllowed == 60)
    }

    /// Killing the app while the slow check runs must not hide the try: it is on disk first.
    @Test func aTryIsCountedBeforeItsPasscodeIsChecked() throws {
        let countsSeenMidCheck = Recorder<Int>()
        let file = throttleFile
        let probing = ProbingSecretStore(wrapping: sandbox.secretStore) {
            let record = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(UnlockThrottle.Record.self, from: $0) }
            countsSeenMidCheck.record(record?.failedAttempts ?? 0)
        }
        let vault = try openVault(secretStore: probing)
        try vault.setPasscode(testPasscode)
        vault.lock()

        #expect(throws: VaultError.wrongPasscode) { try vault.unlock(passcode: "wrong") }
        #expect(countsSeenMidCheck.values.last == 1)
        #expect(throws: VaultError.wrongPasscode) { try vault.unlock(passcode: "wrong") }
        #expect(countsSeenMidCheck.values.last == 2)
    }

    @Test func aDamagedCountFileDoesNotLockTheOwnerOut() throws {
        let vault = try lockedVault()
        enterWrongPasscode(vault, times: 5)
        try Data("not json".utf8).write(to: throttleFile)
        #expect(vault.secondsUntilUnlockAllowed == 0)
        try vault.unlock(passcode: testPasscode)
    }

    @Test func nothingAboutTheCountIsLeftAfterSuccess() throws {
        let vault = try lockedVault()
        enterWrongPasscode(vault, times: 2)
        #expect(FileManager.default.fileExists(atPath: throttleFile.path))
        try vault.unlock(passcode: testPasscode)
        #expect(!FileManager.default.fileExists(atPath: throttleFile.path))
        #expect(!FileManager.default.fileExists(atPath: throttleFile.appendingPathExtension("new").path))
    }
}
