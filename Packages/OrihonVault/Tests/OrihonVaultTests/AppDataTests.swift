import Foundation
import Testing
@testable import OrihonVault

/// The app's own record inside the vault: what it remembers about locked content, kept where
/// only the passcode can read it.
@Suite("The app's record inside the vault")
final class AppDataTests {
    let sandbox: Sandbox
    let record = Data(#"{"books":[{"directory":"Chapter 01","page":4}]}"#.utf8)

    init() throws {
        sandbox = try Sandbox()
    }

    deinit {
        sandbox.removeAll()
    }

    /// The documented on-disk name, spelled out so the test pins it down.
    private var appDataFile: URL {
        sandbox.vaultDirectory.appendingPathComponent("app-data")
    }

    // MARK: Reading and writing

    @Test func nothingSavedReadsAsNoRecord() throws {
        let vault = try sandbox.unlockedVault()
        #expect(try vault.appData() == nil)
        #expect(!FileManager.default.fileExists(atPath: appDataFile.path))
    }

    @Test func savedBytesComeBackExactly() throws {
        let vault = try sandbox.unlockedVault()
        try vault.setAppData(record)
        #expect(try vault.appData() == record)
    }

    @Test(arguments: [0, 1, 1_000_000])
    func anyLengthRoundTrips(_ count: Int) throws {
        let vault = try sandbox.unlockedVault()
        let bytes = Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        try vault.setAppData(bytes)
        #expect(try vault.appData() == bytes)
    }

    @Test func savingAgainReplacesTheRecordAndLeavesNoTemporaryFile() throws {
        let vault = try sandbox.unlockedVault()
        try vault.setAppData(record)
        let newer = Data("newer".utf8)
        try vault.setAppData(newer)
        #expect(try vault.appData() == newer)
        let names = try FileManager.default.contentsOfDirectory(atPath: sandbox.vaultDirectory.path)
        #expect(!names.contains { $0.hasPrefix("app-data") && $0 != "app-data" })
    }

    // MARK: Only while the vault is open

    @Test func unavailableWithoutAPasscode() throws {
        let vault = try sandbox.openVault()
        #expect(throws: VaultError.noPasscode) { try vault.appData() }
        #expect(throws: VaultError.noPasscode) { try vault.setAppData(self.record) }
        #expect(!FileManager.default.fileExists(atPath: appDataFile.path))
    }

    @Test func unavailableWhileLocked() throws {
        let vault = try sandbox.unlockedVault()
        try vault.setAppData(record)
        vault.lock()
        #expect(throws: VaultError.locked) { try vault.appData() }
        #expect(throws: VaultError.locked) { try vault.setAppData(Data("other".utf8)) }
        try vault.unlock(passcode: testPasscode)
        #expect(try vault.appData() == record, "a refused write changed the record")
    }

    // MARK: Lasting

    @Test func survivesReopeningTheVault() throws {
        let first = try sandbox.unlockedVault()
        try first.setAppData(record)
        first.lock()
        let second = try sandbox.openVault()
        try second.unlock(passcode: testPasscode)
        #expect(try second.appData() == record)
    }

    /// The record is sealed under the master key, which a passcode change keeps.
    @Test func survivesAPasscodeChange() throws {
        let vault = try sandbox.unlockedVault()
        try vault.setAppData(record)
        let sealedBefore = try Data(contentsOf: appDataFile)
        try vault.changePasscode(from: testPasscode, to: "new passcode")
        #expect(try Data(contentsOf: appDataFile) == sealedBefore, "a passcode change rewrote the record")
        vault.lock()
        try vault.unlock(passcode: "new passcode")
        #expect(try vault.appData() == record)
    }

    @Test func opensWithBiometricUnlockToo() throws {
        let vault = try sandbox.unlockedVault()
        try vault.setAppData(record)
        try vault.enableBiometricUnlock()
        vault.lock()
        try vault.unlockWithBiometrics(reason: "Open your locked folders.")
        #expect(try vault.appData() == record)
    }

    /// A first passcode makes a new master key, which could never open a record left behind.
    @Test func aFirstPasscodeRemovesALeftoverRecord() throws {
        let vault = try sandbox.unlockedVault()
        try vault.setAppData(record)
        try FileManager.default.removeItem(at: sandbox.vaultDirectory.appendingPathComponent("keybag.json"))
        let fresh = try sandbox.openVault()
        try fresh.setPasscode(testPasscode)
        #expect(try fresh.appData() == nil)
    }

    @Test func anInterruptedSaveIsCleanedUpAndTheOldRecordKept() throws {
        let vault = try sandbox.unlockedVault()
        try vault.setAppData(record)
        let pending = sandbox.vaultDirectory.appendingPathComponent("app-data.new")
        try Data("half written".utf8).write(to: pending)
        let reopened = try sandbox.openVault()
        #expect(!FileManager.default.fileExists(atPath: pending.path))
        try reopened.unlock(passcode: testPasscode)
        #expect(try reopened.appData() == record)
    }

    // MARK: Damage

    /// A damaged record is the app's to replace; the folders stay readable.
    @Test func aTamperedRecordIsDamagedAndTheRestOfTheVaultStillWorks() throws {
        let vault = try sandbox.unlockedVault()
        let files = sampleFiles()
        let item = try vault.addFolder(at: sandbox.makeFolder("Volume 1", files))
        try vault.setAppData(record)
        var sealed = try Data(contentsOf: appDataFile)
        sealed[sealed.count / 2] ^= 0x01
        try sealed.write(to: appDataFile)

        #expect(throws: VaultError.corruptedData) { try vault.appData() }
        #expect(try vault.items() == [item])
        #expect(try vault.damagedItemIDs().isEmpty)
        for file in item.files {
            #expect(try vault.data(forFile: file.index, inItem: item.id) == files[file.relativePath])
        }
        vault.lock()
        try vault.unlock(passcode: testPasscode)

        try vault.setAppData(Data("replacement".utf8))
        #expect(try vault.appData() == Data("replacement".utf8))
    }

    @Test func aTruncatedRecordIsDamaged() throws {
        let vault = try sandbox.unlockedVault()
        try vault.setAppData(record)
        try Data([1, 2, 3]).write(to: appDataFile)
        #expect(throws: VaultError.corruptedData) { try vault.appData() }
    }

    /// Only this vault's master key opens it, and only as the app's record.
    @Test func aRecordFromAnotherVaultOrAnotherSealedFileIsDamaged() throws {
        let vault = try sandbox.unlockedVault()
        let otherSandbox = try Sandbox()
        defer { otherSandbox.removeAll() }
        let other = try otherSandbox.unlockedVault()
        try other.setAppData(record)
        try Data(contentsOf: otherSandbox.vaultDirectory.appendingPathComponent("app-data")).write(to: appDataFile)
        #expect(throws: VaultError.corruptedData) { try vault.appData() }

        try vault.enableBiometricUnlock()
        try Data(contentsOf: sandbox.vaultDirectory.appendingPathComponent("biometric-check")).write(to: appDataFile)
        #expect(throws: VaultError.corruptedData) { try vault.appData() }
    }

    // MARK: Concurrency

    @Test func concurrentSavesLeaveOneWholeRecord() throws {
        let vault = try sandbox.unlockedVault()
        let records = (0..<16).map { Data("record \($0) ".utf8) + Data(repeating: UInt8($0), count: 4_096) }
        DispatchQueue.concurrentPerform(iterations: records.count) { index in
            try? vault.setAppData(records[index])
        }
        let saved = try #require(try vault.appData())
        #expect(records.contains(saved))
    }

    // MARK: Leaks

    @Test func aRecordLeavesNoReadableTrace() throws {
        let vault = try sandbox.unlockedVault()
        let markers = ["QZXRecordTitle", "QZXRecordDirectory", "바다의노래QZX"]
        try vault.setAppData(Data(markers.joined(separator: " / ").utf8))
        vault.lock()

        var scannedFiles = 0
        for relativePath in try FileManager.default.subpathsOfDirectory(atPath: sandbox.vaultDirectory.path) {
            #expect(!relativePath.contains("QZX"), "name leaks: \(relativePath)")
            var isDirectory: ObjCBool = false
            let url = sandbox.vaultDirectory.appendingPathComponent(relativePath)
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue
            else { continue }
            scannedFiles += 1
            let contents = try Data(contentsOf: url)
            for needle in markers.flatMap(encodedForms) {
                #expect(contents.range(of: needle) == nil, "record content leaks in \(relativePath)")
            }
        }
        // keybag.json and app-data.
        #expect(scannedFiles == 2)
    }
}
