import Foundation
import Testing
@testable import OrihonVault

@Suite("Passcode and lock state")
final class VaultStateTests {
    let sandbox: Sandbox

    init() throws {
        sandbox = try Sandbox()
    }

    deinit {
        sandbox.removeAll()
    }

    @Test func freshVaultHasNoPasscode() throws {
        let vault = try sandbox.openVault()
        #expect(vault.state == .noPasscode)
        #expect(throws: VaultError.noPasscode) { try vault.unlock(passcode: testPasscode) }
        #expect(throws: VaultError.noPasscode) { try vault.items() }
        #expect(throws: VaultError.noPasscode) { try vault.changePasscode(from: testPasscode, to: "new") }
        vault.lock()
        #expect(vault.state == .noPasscode)
    }

    @Test func setPasscodeLeavesVaultUnlocked() throws {
        let vault = try sandbox.openVault()
        #expect(throws: VaultError.emptyPasscode) { try vault.setPasscode("") }
        #expect(vault.state == .noPasscode)

        try vault.setPasscode(testPasscode)
        #expect(vault.state == .unlocked)
        #expect(try vault.items().isEmpty)
        #expect(try sandbox.secretStore.loadSecret()?.count == 32)
        #expect(throws: VaultError.passcodeAlreadySet) { try vault.setPasscode("other") }
    }

    @Test func setPasscodeReusesAnExistingDeviceSecret() throws {
        let existing = Data(repeating: 7, count: 32)
        let store = InMemoryDeviceSecretStore(secret: existing)
        let vault = try sandbox.openVault(secretStore: store)
        try vault.setPasscode(testPasscode)
        #expect(try store.loadSecret() == existing)
    }

    @Test func lockAndUnlock() throws {
        let vault = try sandbox.unlockedVault()
        vault.lock()
        #expect(vault.state == .locked)
        #expect(throws: VaultError.locked) { try vault.items() }
        #expect(throws: VaultError.passcodeAlreadySet) { try vault.setPasscode("other") }

        #expect(throws: VaultError.wrongPasscode) { try vault.unlock(passcode: "wrong") }
        #expect(throws: VaultError.wrongPasscode) { try vault.unlock(passcode: "") }
        #expect(vault.state == .locked)

        try vault.unlock(passcode: testPasscode)
        #expect(vault.state == .unlocked)
    }

    @Test func changePasscode() throws {
        let vault = try sandbox.unlockedVault()
        let files = sampleFiles()
        let item = try vault.addFolder(at: sandbox.makeFolder("Volume 1", files))

        #expect(throws: VaultError.wrongPasscode) { try vault.changePasscode(from: "wrong", to: "new passcode") }
        #expect(throws: VaultError.emptyPasscode) { try vault.changePasscode(from: testPasscode, to: "") }
        try vault.changePasscode(from: testPasscode, to: "new passcode")
        #expect(vault.state == .unlocked)

        vault.lock()
        #expect(throws: VaultError.wrongPasscode) { try vault.unlock(passcode: testPasscode) }
        try vault.unlock(passcode: "new passcode")
        for file in item.files {
            #expect(try vault.data(forFile: file.index, inItem: item.id) == files[file.relativePath])
        }
    }

    @Test func passcodeSpellingsThatDifferOnlyInNormalizationAreTheSame() throws {
        let composed = "비밀번호 한글".precomposedStringWithCanonicalMapping
        let decomposed = composed.decomposedStringWithCanonicalMapping
        #expect(!Array(composed.utf8).elementsEqual(Array(decomposed.utf8)))

        let vault = try sandbox.openVault()
        try vault.setPasscode(composed)
        vault.lock()
        try vault.unlock(passcode: decomposed)
        #expect(vault.state == .unlocked)

        try vault.changePasscode(from: decomposed, to: decomposed)
        vault.lock()
        try vault.unlock(passcode: composed)
        #expect(vault.state == .unlocked)
    }

    @Test func defaultConfiguration() {
        let configuration = VaultConfiguration()
        #expect(configuration.kdfIterations == 600_000)
        #expect(configuration.chunkBytes == 4 * 1024 * 1024)
    }

    @Test func changePasscodeWhileLockedKeepsTheVaultLocked() throws {
        let vault = try sandbox.unlockedVault()
        vault.lock()
        try vault.changePasscode(from: testPasscode, to: "new passcode")
        #expect(vault.state == .locked)
        try vault.unlock(passcode: "new passcode")
        #expect(vault.state == .unlocked)
    }

    @Test func secondVaultOverTheSameDirectoryReadsEverything() throws {
        let files = sampleFiles()
        let first = try sandbox.unlockedVault()
        let item = try first.addFolder(at: sandbox.makeFolder("Volume 1", files))
        first.lock()

        let second = try sandbox.openVault()
        #expect(second.state == .locked)
        try second.unlock(passcode: testPasscode)
        #expect(try second.items() == [item])
        for file in item.files {
            #expect(try second.data(forFile: file.index, inItem: item.id) == files[file.relativePath])
        }
    }

    @Test func missingDeviceSecretCannotUnlock() throws {
        _ = try sandbox.unlockedVault()
        let vault = try sandbox.openVault(secretStore: InMemoryDeviceSecretStore())
        #expect(vault.state == .locked)
        #expect(throws: VaultError.deviceSecretMissing) { try vault.unlock(passcode: testPasscode) }
        #expect(throws: VaultError.deviceSecretMissing) {
            try vault.changePasscode(from: testPasscode, to: "new passcode")
        }
        #expect(vault.state == .locked)
    }

    @Test func vaultDirectoryIsExcludedFromBackup() throws {
        _ = try sandbox.openVault()
        let values = try sandbox.vaultDirectory.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }

    @Test func longOperationFinishesAfterLock() throws {
        let vault = try sandbox.unlockedVault()
        let files = sampleFiles()
        // Locking from inside the progress callback happens while addFolder is mid-way.
        let item = try vault.addFolder(at: sandbox.makeFolder("Volume 1", files)) { _ in vault.lock() }
        #expect(vault.state == .locked)
        #expect(throws: VaultError.locked) { try vault.data(forFile: 0, inItem: item.id) }

        try vault.unlock(passcode: testPasscode)
        #expect(try vault.items() == [item])
        for file in item.files {
            #expect(try vault.data(forFile: file.index, inItem: item.id) == files[file.relativePath])
        }
    }

    @Test func concurrentReadsReturnTheOriginalBytes() throws {
        let vault = try sandbox.unlockedVault()
        let files = sampleFiles()
        let item = try vault.addFolder(at: sandbox.makeFolder("Volume 1", files))
        let mismatches = Recorder<Int>()

        DispatchQueue.concurrentPerform(iterations: 64) { iteration in
            let file = item.files[iteration % item.files.count]
            let matches = (try? vault.data(forFile: file.index, inItem: item.id)) == files[file.relativePath]
                && (try? vault.items()) == [item]
            if !matches {
                mismatches.record(iteration)
            }
        }
        #expect(mismatches.values.isEmpty)
    }
}
