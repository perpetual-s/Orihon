import Foundation
import Testing
@testable import OrihonVault

@Suite("Restoring and deleting items")
final class RestoreTests {
    let sandbox: Sandbox

    init() throws {
        sandbox = try Sandbox()
    }

    deinit {
        sandbox.removeAll()
    }

    @Test func restoreRecreatesTheExactTree() throws {
        let vault = try sandbox.unlockedVault()
        var files = sampleFiles()
        files["._001.png"] = Data("apple double".utf8)
        files["Extras/Deep/Deeper/bytes.bin"] = Data((0...255).map { UInt8($0) })
        files["empty.txt"] = Data()
        let source = try sandbox.makeFolder("Volume 1", files)
        let item = try vault.addFolder(at: source)
        let recorder = Recorder<VaultProgress>()

        let restored = try vault.restoreItem(item.id, into: sandbox.documents) { recorder.record($0) }

        #expect(restored.lastPathComponent == "Volume 1")
        #expect(restored.standardizedFileURL.path == source.standardizedFileURL.path)
        #expect(try readTree(restored) == files)
        #expect(try sandbox.documentsEntries() == ["Volume 1"])
        #expect(recorder.values.map(\.completedFiles) == Array(0...files.count))
        // The staging directory is excluded from backups; the restored folder must not inherit that.
        #expect(try restored.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == false)
        #expect(try vault.items().isEmpty)
        #expect(throws: VaultError.itemNotFound) { try vault.data(forFile: 0, inItem: item.id) }
        #expect(sandbox.itemsDirectoryEntries().isEmpty)
    }

    /// A folder none of whose images can be measured locks with no book in it. The vault still
    /// lists it and gives it back whole, which is what lets the app show it and remove its lock.
    @Test func anItemWithNoBookIsStillListedAndRestoresExactly() throws {
        let vault = try sandbox.unlockedVault()
        let files = ["001.png": Data("not a picture".utf8), "002.png": Data((0...255).map { UInt8($0) })]
        let item = try vault.addFolder(at: sandbox.makeFolder("Broken", files))

        #expect(item.books.isEmpty)
        #expect(try vault.items().map(\.id) == [item.id])

        let restored = try vault.restoreItem(item.id, into: sandbox.documents)

        #expect(restored.lastPathComponent == "Broken")
        #expect(try readTree(restored) == files)
        #expect(try vault.items().isEmpty)
    }

    @Test func restorePicksAFreeName() throws {
        let vault = try sandbox.unlockedVault()
        let files = sampleFiles()
        let item = try vault.addFolder(at: sandbox.makeFolder("Volume 1", files))
        let first = try sandbox.makeFolder("Volume 1", ["keep.txt": Data("first".utf8)])
        let second = try sandbox.makeFolder("Volume 1 2", ["keep.txt": Data("second".utf8)])

        let restored = try vault.restoreItem(item.id, into: sandbox.documents)

        #expect(restored.lastPathComponent == "Volume 1 3")
        #expect(try readTree(restored) == files)
        #expect(try readTree(first) == ["keep.txt": Data("first".utf8)])
        #expect(try readTree(second) == ["keep.txt": Data("second".utf8)])
        #expect(try sandbox.documentsEntries() == ["Volume 1", "Volume 1 2", "Volume 1 3"])
    }

    @Test func failedRestoreLeavesTheItemAndNoPartialFolder() throws {
        let vault = try sandbox.unlockedVault()
        let files = sampleFiles()
        let item = try vault.addFolder(at: sandbox.makeFolder("Volume 1", files))
        // Damage the last file so the restore fails after writing the others.
        let last = sandbox.sealedFile(item.files.count - 1, of: item.id)
        var sealed = try Data(contentsOf: last)
        sealed[sealed.count - 1] ^= 0xFF
        try sealed.write(to: last)

        #expect(throws: VaultError.corruptedData) { try vault.restoreItem(item.id, into: self.sandbox.documents) }

        #expect(try sandbox.documentsEntries().isEmpty)
        #expect(try vault.items() == [item])
        #expect(try vault.data(forFile: 0, inItem: item.id) == files[item.files[0].relativePath])
    }

    @Test func restoreAfterAnInterruptedRestoreReplacesItsStaging() throws {
        let vault = try sandbox.unlockedVault()
        let files = sampleFiles()
        let item = try vault.addFolder(at: sandbox.makeFolder("Volume 1", files))
        let leftover = sandbox.documents.appendingPathComponent(".orihon-restore-\(item.id.uuidString)")
        try writeTree(["content/Chapter 01/001.png": Data("partial".utf8)], under: leftover)

        let restored = try vault.restoreItem(item.id, into: sandbox.documents)

        #expect(try readTree(restored) == files)
        #expect(try sandbox.documentsEntries() == ["Volume 1"])
    }

    /// The caller's folder is asked for only when the whole tree is decrypted, so what the caller
    /// checks about it holds at the move; and the staging folder is not in it.
    @Test func restoreAsksWhereTheFolderGoesOnceTheTreeIsComplete() throws {
        let vault = try sandbox.unlockedVault()
        let files = sampleFiles()
        let item = try vault.addFolder(at: sandbox.makeFolder("Volume 1", files))
        let shelf = try sandbox.makeFolder("Shelf", [:])
        let staged = sandbox.documents.appendingPathComponent(".orihon-restore-\(item.id.uuidString)/content")
        let seen = Recorder<[String: Data]>()
        let shelfThen = Recorder<[String]>()

        let restored = try vault.restoreItem(item.id, into: sandbox.documents, placedIn: {
            seen.record((try? readTree(staged)) ?? [:])
            shelfThen.record((try? FileManager.default.contentsOfDirectory(atPath: shelf.path)) ?? ["unreadable"])
            return shelf
        })

        #expect(seen.values == [files])
        #expect(shelfThen.values == [[]])
        #expect(restored.standardizedFileURL.path == shelf.appendingPathComponent("Volume 1").standardizedFileURL.path)
        #expect(try readTree(restored) == files)
        #expect(try FileManager.default.contentsOfDirectory(atPath: shelf.path) == ["Volume 1"])
        #expect(try sandbox.documentsEntries() == ["Shelf"])
        #expect(try restored.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == false)
        #expect(try vault.items().isEmpty)
        #expect(sandbox.itemsDirectoryEntries().isEmpty)
    }

    @Test func restoreGoesToTheDirectoryWhenNoOtherFolderIsChosen() throws {
        let vault = try sandbox.unlockedVault()
        let files = sampleFiles()
        let item = try vault.addFolder(at: sandbox.makeFolder("Volume 1", files))
        _ = try sandbox.makeFolder("Shelf", [:])

        let restored = try vault.restoreItem(item.id, into: sandbox.documents, placedIn: { nil })

        #expect(try readTree(restored) == files)
        #expect(try sandbox.documentsEntries() == ["Shelf", "Volume 1"])
    }

    @Test func restorePicksAFreeNameInTheChosenFolder() throws {
        let vault = try sandbox.unlockedVault()
        let files = sampleFiles()
        let item = try vault.addFolder(at: sandbox.makeFolder("Volume 1", files))
        let shelf = try sandbox.makeFolder("Shelf", ["Volume 1/keep.txt": Data("first".utf8)])

        let restored = try vault.restoreItem(item.id, into: sandbox.documents, placedIn: { shelf })

        #expect(restored.lastPathComponent == "Volume 1 2")
        #expect(try readTree(restored) == files)
        #expect(try readTree(shelf.appendingPathComponent("Volume 1")) == ["keep.txt": Data("first".utf8)])
        #expect(try sandbox.documentsEntries() == ["Shelf"])
    }

    /// A leftover is looked for in the directory, not in the chosen folder, so a retry removes it
    /// wherever the folder went the first time and goes this time.
    @Test func restoreIntoAChosenFolderReplacesTheStagingLeftInTheDirectory() throws {
        let vault = try sandbox.unlockedVault()
        let files = sampleFiles()
        let item = try vault.addFolder(at: sandbox.makeFolder("Volume 1", files))
        let shelf = try sandbox.makeFolder("Shelf", [:])
        let leftover = sandbox.documents.appendingPathComponent(".orihon-restore-\(item.id.uuidString)")
        try writeTree(["content/Chapter 01/001.png": Data("partial".utf8)], under: leftover)

        let restored = try vault.restoreItem(item.id, into: sandbox.documents, placedIn: { shelf })

        #expect(try readTree(restored) == files)
        #expect(try sandbox.documentsEntries() == ["Shelf"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: shelf.path) == ["Volume 1"])
    }

    @Test func restoreRefusesAChosenFolderItCouldNotUseAndKeepsTheItem() throws {
        let vault = try sandbox.unlockedVault()
        let item = try vault.addFolder(at: sandbox.makeFolder("Volume 1", sampleFiles()))
        let notAFolder = sandbox.documents.appendingPathComponent("file.txt")
        try Data("x".utf8).write(to: notAFolder)
        let missing = sandbox.documents.appendingPathComponent("Missing")
        let documents = sandbox.documents, vaultDirectory = sandbox.vaultDirectory, itemsDirectory = sandbox.itemsDirectory

        #expect(throws: VaultError.destinationNotAFolder) { try vault.restoreItem(item.id, into: documents, placedIn: { notAFolder }) }
        #expect(throws: VaultError.destinationNotAFolder) { try vault.restoreItem(item.id, into: documents, placedIn: { missing }) }
        #expect(throws: VaultError.pathOverlapsVault) { try vault.restoreItem(item.id, into: documents, placedIn: { vaultDirectory }) }
        #expect(throws: VaultError.pathOverlapsVault) { try vault.restoreItem(item.id, into: documents, placedIn: { itemsDirectory }) }

        // Nothing decrypted is left anywhere, and the item is whole.
        #expect(try sandbox.documentsEntries() == ["file.txt"])
        #expect(try vault.items() == [item])
        let restored = try vault.restoreItem(item.id, into: documents)
        #expect(try readTree(restored) == sampleFiles())
    }

    /// A restore that fails while decrypting has no folder to place, so it never asks for one.
    @Test func restoreThatFailsWhileDecryptingNeverAsksWhereTheFolderGoes() throws {
        let vault = try sandbox.unlockedVault()
        let item = try vault.addFolder(at: sandbox.makeFolder("Volume 1", sampleFiles()))
        let shelf = try sandbox.makeFolder("Shelf", [:])
        let last = sandbox.sealedFile(item.files.count - 1, of: item.id)
        var sealed = try Data(contentsOf: last)
        sealed[sealed.count - 1] ^= 0xFF
        try sealed.write(to: last)
        let asked = Recorder<Bool>()
        let documents = sandbox.documents

        #expect(throws: VaultError.corruptedData) {
            try vault.restoreItem(item.id, into: documents, placedIn: {
                asked.record(true)
                return shelf
            })
        }

        #expect(asked.values.isEmpty)
        #expect(try sandbox.documentsEntries() == ["Shelf"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: shelf.path).isEmpty)
        #expect(try vault.items() == [item])
    }

    /// The move is the last thing that can fail: the folder was asked for once, and what was
    /// decrypted is removed from the directory, not left beside a folder that would not take it.
    @Test func restoreWhoseMoveFailsInTheChosenFolderKeepsTheItemAndLeavesNoStaging() throws {
        let vault = try sandbox.unlockedVault()
        let item = try vault.addFolder(at: sandbox.makeFolder("Volume 1", sampleFiles()))
        let shelf = try sandbox.makeFolder("Shelf", [:])
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: shelf.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: shelf.path) }
        let asked = Recorder<Bool>()
        let documents = sandbox.documents

        #expect(throws: (any Error).self) {
            try vault.restoreItem(item.id, into: documents, placedIn: {
                asked.record(true)
                return shelf
            })
        }

        #expect(asked.values == [true])
        #expect(try sandbox.documentsEntries() == ["Shelf"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: shelf.path).isEmpty)
        #expect(try vault.items() == [item])
    }

    @Test func restoreRejectsBadRequests() throws {
        let vault = try sandbox.unlockedVault()
        let item = try vault.addFolder(at: sandbox.makeFolder("Volume 1", sampleFiles()))
        let notAFolder = sandbox.documents.appendingPathComponent("file.txt")
        try Data("x".utf8).write(to: notAFolder)

        #expect(throws: VaultError.itemNotFound) { try vault.restoreItem(UUID(), into: self.sandbox.documents) }
        #expect(throws: VaultError.destinationNotAFolder) { try vault.restoreItem(item.id, into: notAFolder) }
        #expect(throws: VaultError.destinationNotAFolder) {
            try vault.restoreItem(item.id, into: self.sandbox.documents.appendingPathComponent("Missing"))
        }
        #expect(throws: VaultError.pathOverlapsVault) { try vault.restoreItem(item.id, into: self.sandbox.vaultDirectory) }
        #expect(throws: VaultError.pathOverlapsVault) { try vault.restoreItem(item.id, into: self.sandbox.itemsDirectory) }

        vault.lock()
        #expect(throws: VaultError.locked) { try vault.restoreItem(item.id, into: self.sandbox.documents) }

        try vault.unlock(passcode: testPasscode)
        #expect(try vault.items() == [item])
        #expect(try sandbox.documentsEntries() == ["file.txt"])
    }

    @Test func deleteItemRemovesIt() throws {
        let vault = try sandbox.unlockedVault()
        let kept = try vault.addFolder(at: sandbox.makeFolder("Keep", sampleFiles()))
        let doomed = try vault.addFolder(at: sandbox.makeFolder("Delete", sampleFiles()))

        vault.lock()
        #expect(throws: VaultError.locked) { try vault.deleteItem(doomed.id) }
        try vault.unlock(passcode: testPasscode)

        try vault.deleteItem(doomed.id)
        #expect(try vault.items() == [kept])
        #expect(throws: VaultError.itemNotFound) { try vault.data(forFile: 0, inItem: doomed.id) }
        #expect(throws: VaultError.itemNotFound) { try vault.deleteItem(doomed.id) }
        #expect(sandbox.itemsDirectoryEntries() == [kept.id.uuidString])
    }

    @Test func itemsAreListedInNaturalTitleOrder() throws {
        let vault = try sandbox.unlockedVault()
        for title in ["Volume 10", "Volume 2", "Another"] {
            _ = try vault.addFolder(at: sandbox.makeFolder(title, ["1.png": makePNG(width: 4, height: 4, shade: 1)]))
        }
        #expect(try vault.items().map(\.title) == ["Another", "Volume 2", "Volume 10"])
    }
}
