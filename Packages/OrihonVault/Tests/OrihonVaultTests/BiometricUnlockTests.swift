import Foundation
import Testing
@testable import OrihonVault

@Suite("Unlocking with Face ID or Touch ID")
final class BiometricUnlockTests {
    let sandbox: Sandbox
    let clock = ManualClock()
    let reason = "Open your locked folders."

    init() throws {
        sandbox = try Sandbox()
    }

    deinit {
        sandbox.removeAll()
    }

    private func openVault() throws -> Vault {
        try Vault(
            directory: sandbox.vaultDirectory, secretStore: sandbox.secretStore,
            biometricKeyStore: sandbox.biometricStore, configuration: fastConfiguration, clock: clock)
    }

    /// A locked vault with a passcode, no biometric unlock, and nothing in it.
    private func lockedVault() throws -> Vault {
        let vault = try openVault()
        try vault.setPasscode(testPasscode)
        vault.lock()
        return vault
    }

    /// A locked vault holding one item, with biometric unlock turned on.
    private func lockedVaultWithBiometricUnlock() throws -> (vault: Vault, item: VaultItemInfo, files: [String: Data]) {
        let vault = try openVault()
        try vault.setPasscode(testPasscode)
        let files = sampleFiles()
        let item = try vault.addFolder(at: sandbox.makeFolder("Volume 1", files))
        try vault.enableBiometricUnlock()
        vault.lock()
        return (vault, item, files)
    }

    private func enterWrongPasscode(_ vault: Vault, times: Int) {
        for _ in 0..<times {
            #expect(throws: VaultError.wrongPasscode) { try vault.unlock(passcode: "wrong") }
        }
    }

    private func expectReadable(_ vault: Vault, _ item: VaultItemInfo, _ files: [String: Data]) throws {
        #expect(try vault.items() == [item])
        #expect(try vault.damagedItemIDs().isEmpty)
        for file in item.files {
            #expect(try vault.data(forFile: file.index, inItem: item.id) == files[file.relativePath])
        }
    }

    // MARK: Turning it on and off

    @Test func turningOnRequiresTheVaultUnlocked() throws {
        let vault = try openVault()
        #expect(throws: VaultError.noPasscode) { try vault.enableBiometricUnlock() }
        try vault.setPasscode(testPasscode)
        vault.lock()
        #expect(throws: VaultError.locked) { try vault.enableBiometricUnlock() }
        #expect(!vault.isBiometricUnlockEnabled)
        #expect(try sandbox.biometricStore.containsKey() == false)
    }

    @Test func turningOnStoresTheKeyAndTurningOffDeletesIt() throws {
        let vault = try openVault()
        try vault.setPasscode(testPasscode)
        #expect(!vault.isBiometricUnlockEnabled)
        try vault.enableBiometricUnlock()
        #expect(vault.isBiometricUnlockEnabled)
        #expect(try sandbox.biometricStore.containsKey())
        try vault.disableBiometricUnlock()
        #expect(!vault.isBiometricUnlockEnabled)
        #expect(try sandbox.biometricStore.containsKey() == false)
    }

    // MARK: Unlocking

    @Test func unlocksWithTheStoredKeyAndReadsItems() throws {
        let (vault, item, files) = try lockedVaultWithBiometricUnlock()
        #expect(vault.isBiometricUnlockEnabled)
        try vault.unlockWithBiometrics(reason: reason)
        #expect(vault.state == .unlocked)
        try expectReadable(vault, item, files)
        #expect(sandbox.biometricStore.lastReason == reason)
    }

    @Test func neverTurnedOnReportsItsError() throws {
        let vault = try lockedVault()
        #expect(!vault.isBiometricUnlockEnabled)
        #expect(throws: VaultError.biometricUnlockNotEnabled) { try vault.unlockWithBiometrics(reason: reason) }
        #expect(vault.state == .locked)
    }

    @Test func turnedOffReportsItsErrorAndThePasscodeStillWorks() throws {
        let (vault, _, _) = try lockedVaultWithBiometricUnlock()
        try vault.disableBiometricUnlock()
        #expect(throws: VaultError.biometricUnlockNotEnabled) { try vault.unlockWithBiometrics(reason: reason) }
        #expect(vault.state == .locked)
        try vault.unlock(passcode: testPasscode)
        #expect(vault.state == .unlocked)
    }

    @Test func noPasscodeReportsItsError() throws {
        let vault = try openVault()
        #expect(!vault.isBiometricUnlockEnabled)
        #expect(throws: VaultError.noPasscode) { try vault.unlockWithBiometrics(reason: reason) }
        #expect(vault.state == .noPasscode)
    }

    // MARK: Keys that do not belong to this vault

    /// The Keychain outlives the app. A key that opens another vault must not be taken as this
    /// one's: every item would read as damaged, and the app offers to delete damaged items.
    @Test func aKeyFromAnotherVaultIsRejectedRemovedAndLeavesTheVaultLocked() throws {
        let (vault, item, files) = try lockedVaultWithBiometricUnlock()
        let otherSandbox = try Sandbox()
        defer { otherSandbox.removeAll() }
        let other = try otherSandbox.openVault()
        try other.setPasscode(testPasscode)
        try other.enableBiometricUnlock()
        let foreignKey = try #require(try otherSandbox.biometricStore.loadKey(reason: reason))
        try sandbox.biometricStore.saveKey(foreignKey)

        #expect(throws: VaultError.biometricKeyMismatch) { try vault.unlockWithBiometrics(reason: reason) }
        #expect(vault.state == .locked)
        #expect(throws: VaultError.locked) { try vault.items() }
        #expect(try sandbox.biometricStore.containsKey() == false)
        #expect(!vault.isBiometricUnlockEnabled)

        try vault.unlock(passcode: testPasscode)
        try expectReadable(vault, item, files)
    }

    @Test func aKeyOfTheWrongSizeIsRejectedAndRemoved() throws {
        let (vault, _, _) = try lockedVaultWithBiometricUnlock()
        try sandbox.biometricStore.saveKey(Data(repeating: 1, count: 16))
        #expect(throws: VaultError.biometricKeyMismatch) { try vault.unlockWithBiometrics(reason: reason) }
        #expect(vault.state == .locked)
        #expect(try sandbox.biometricStore.containsKey() == false)
    }

    /// After delete and reinstall the vault directory is new and has no check value, while the
    /// Keychain still holds the old install's key.
    @Test func aKeyWithoutACheckValueIsRemovedUnused() throws {
        let vault = try lockedVault()
        try sandbox.biometricStore.saveKey(Data(repeating: 9, count: 32))
        #expect(!vault.isBiometricUnlockEnabled)
        #expect(throws: VaultError.biometricUnlockNotEnabled) { try vault.unlockWithBiometrics(reason: reason) }
        #expect(sandbox.biometricStore.lastReason == nil, "the system was asked for a face or finger")
        #expect(try sandbox.biometricStore.containsKey() == false)
        #expect(vault.state == .locked)
    }

    @Test func settingTheFirstPasscodeClearsAStaleKey() throws {
        try sandbox.biometricStore.saveKey(Data(repeating: 9, count: 32))
        let vault = try openVault()
        try vault.setPasscode(testPasscode)
        #expect(try sandbox.biometricStore.containsKey() == false)
        #expect(!vault.isBiometricUnlockEnabled)
    }

    /// `.biometryCurrentSet` invalidates the key when a face or finger is enrolled; the system
    /// may then report no key at all. The error says it is off now, not that a finger failed.
    @Test func aKeyTheSystemDroppedTurnsBiometricUnlockOff() throws {
        let (vault, _, _) = try lockedVaultWithBiometricUnlock()
        try sandbox.biometricStore.deleteKey()
        #expect(throws: VaultError.biometricUnlockNotEnabled) { try vault.unlockWithBiometrics(reason: reason) }
        #expect(vault.state == .locked)
        #expect(!vault.isBiometricUnlockEnabled)
        try vault.unlock(passcode: testPasscode)
    }

    // MARK: The passcode attempt limit

    @Test func successClearsTheWrongPasscodeCountEvenDuringAWait() throws {
        let (vault, item, files) = try lockedVaultWithBiometricUnlock()
        enterWrongPasscode(vault, times: 5)
        #expect(vault.secondsUntilUnlockAllowed == 60)

        try vault.unlockWithBiometrics(reason: reason)
        #expect(vault.state == .unlocked)
        try expectReadable(vault, item, files)
        #expect(vault.secondsUntilUnlockAllowed == 0)

        vault.lock()
        // Without the reset these would be failures six to nine, each starting a longer wait.
        enterWrongPasscode(vault, times: 4)
        #expect(vault.secondsUntilUnlockAllowed == 0)
        try vault.unlock(passcode: testPasscode)
    }

    /// A prompt that ends without a face or finger is not a passcode try. It must neither count
    /// as a wrong passcode nor clear the wrong passcodes already counted.
    @Test(arguments: [VaultError.biometricUnlockCancelled, .biometricsUnavailable])
    func aPromptThatDoesNotSucceedChangesNoCount(_ failure: VaultError) throws {
        let (vault, _, _) = try lockedVaultWithBiometricUnlock()
        enterWrongPasscode(vault, times: 5)
        clock.advance(by: 10)
        sandbox.biometricStore.loadFailure = failure
        for _ in 0..<3 {
            #expect(throws: failure) { try vault.unlockWithBiometrics(reason: reason) }
        }
        #expect(vault.state == .locked)
        #expect(vault.secondsUntilUnlockAllowed == 50)
        #expect(vault.isBiometricUnlockEnabled, "a prompt that did not succeed removed the key")

        clock.advance(by: 50)
        enterWrongPasscode(vault, times: 1)
        #expect(vault.secondsUntilUnlockAllowed == 300, "the next wrong passcode was not the sixth")

        sandbox.biometricStore.loadFailure = nil
        try vault.unlockWithBiometrics(reason: reason)
        #expect(vault.state == .unlocked)
    }

    // MARK: Lasting across changes

    @Test func survivesAPasscodeChange() throws {
        let (vault, item, files) = try lockedVaultWithBiometricUnlock()
        try vault.changePasscode(from: testPasscode, to: "new passcode")
        #expect(vault.isBiometricUnlockEnabled)
        try vault.unlockWithBiometrics(reason: reason)
        try expectReadable(vault, item, files)

        vault.lock()
        #expect(throws: VaultError.wrongPasscode) { try vault.unlock(passcode: testPasscode) }
        try vault.unlock(passcode: "new passcode")
    }

    @Test func aSecondVaultOverTheSameDirectoryAndStoresUnlocks() throws {
        let (first, item, files) = try lockedVaultWithBiometricUnlock()
        #expect(first.state == .locked)

        let second = try openVault()
        #expect(second.state == .locked)
        #expect(second.isBiometricUnlockEnabled)
        try second.unlockWithBiometrics(reason: reason)
        try expectReadable(second, item, files)
    }

    @Test func turningOnAgainKeepsWorking() throws {
        let (vault, item, files) = try lockedVaultWithBiometricUnlock()
        try vault.unlock(passcode: testPasscode)
        try vault.enableBiometricUnlock()
        vault.lock()
        try vault.unlockWithBiometrics(reason: reason)
        try expectReadable(vault, item, files)
    }
}
