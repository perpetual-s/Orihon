import Foundation
import Testing
@testable import OrihonVault

@Suite("Locking a folder")
final class AddFolderTests {
    let sandbox: Sandbox

    init() throws {
        sandbox = try Sandbox()
    }

    deinit {
        sandbox.removeAll()
    }

    @Test func movesTheFolderIntoTheVault() throws {
        let vault = try sandbox.unlockedVault()
        var onDisk = sampleFiles()
        onDisk[".DS_Store"] = Data("finder".utf8)
        onDisk["Chapter 01/.DS_Store"] = Data("finder".utf8)
        let source = try sandbox.makeFolder("Sample", onDisk)

        let item = try vault.addFolder(at: source)

        #expect(!FileManager.default.fileExists(atPath: source.path))
        #expect(item.title == "Sample")
        #expect(item.files.map(\.relativePath) == [
            "Chapter 01/001.png", "Chapter 01/002.png", "Chapter 02/2.png", "Chapter 02/10.png", "notes.txt",
        ])
        #expect(item.files.map(\.index) == [0, 1, 2, 3, 4])
        let expected = sampleFiles()
        for file in item.files {
            #expect(file.byteCount == expected[file.relativePath]?.count)
        }
        #expect(item.files[0].pixelWidth == 40 && item.files[0].pixelHeight == 60)
        #expect(item.files[1].pixelWidth == 80 && item.files[1].pixelHeight == 60)
        #expect(item.files[4].pixelWidth == nil && item.files[4].pixelHeight == nil)
        #expect(try vault.items() == [item])

        // On-disk layout: numbered sealed files plus a manifest, nothing else.
        #expect(sandbox.itemsDirectoryEntries() == [item.id.uuidString])
        let sealedNames = try FileManager.default.contentsOfDirectory(
            atPath: sandbox.itemDirectory(item.id).appendingPathComponent("f").path)
        #expect(Set(sealedNames) == ["0", "1", "2", "3", "4"])
        #expect(FileManager.default.fileExists(atPath: sandbox.manifestFile(of: item.id).path))
    }

    @Test func booksGroupImagesByDirectoryInNaturalOrder() throws {
        let vault = try sandbox.unlockedVault()
        let item = try vault.addFolder(at: sandbox.makeFolder("Sample", sampleFiles()))

        #expect(item.books.map(\.relativeDirectory) == ["Chapter 01", "Chapter 02"])
        #expect(item.books[0].pages.map(\.relativePath) == ["Chapter 01/001.png", "Chapter 01/002.png"])
        #expect(item.books[1].pages.map(\.relativePath) == ["Chapter 02/2.png", "Chapter 02/10.png"])
    }

    @Test func topLevelImagesFormABookWithAnEmptyDirectory() throws {
        let vault = try sandbox.unlockedVault()
        let item = try vault.addFolder(at: sandbox.makeFolder("Oneshot", [
            "10.png": makePNG(width: 10, height: 10, shade: 1),
            "9.png": makePNG(width: 10, height: 10, shade: 2),
            "Extras/a.png": makePNG(width: 10, height: 10, shade: 3),
        ]))
        #expect(item.books.map(\.relativeDirectory) == ["", "Extras"])
        #expect(item.books[0].pages.map(\.relativePath) == ["9.png", "10.png"])
    }

    @Test func hiddenFilesAreKeptButAreNotPages() throws {
        let vault = try sandbox.unlockedVault()
        // Foundation's directory listings hide AppleDouble names; the vault must still lock them,
        // because deleting the folder deletes them.
        let files = [
            "001.png": makePNG(width: 10, height: 10, shade: 1),
            "._001.png": makePNG(width: 10, height: 10, shade: 2),
            "Chapter/._lonely.png": makePNG(width: 10, height: 10, shade: 4),
            "__MACOSX/002.png": makePNG(width: 10, height: 10, shade: 3),
        ]
        let source = try sandbox.makeFolder("Sample", files)
        let item = try vault.addFolder(at: source)
        #expect(!FileManager.default.fileExists(atPath: source.path))
        #expect(Set(item.files.map(\.relativePath)) == Set(files.keys))
        #expect(item.books.map(\.relativeDirectory) == [""])
        #expect(item.books[0].pages.map(\.relativePath) == ["001.png"])
    }

    @Test func recordsOrientationCorrectedDimensions() throws {
        let vault = try sandbox.unlockedVault()
        // Orientation 6 means the stored 40x20 pixels display rotated, as 20 wide and 40 tall.
        let item = try vault.addFolder(at: sandbox.makeFolder("Rotated", [
            "page.jpg": makeJPEG(width: 40, height: 20, orientation: 6),
        ]))
        #expect(item.files[0].pixelWidth == 20)
        #expect(item.files[0].pixelHeight == 40)
    }

    @Test func reportsProgressForEveryFile() throws {
        let vault = try sandbox.unlockedVault()
        let recorder = Recorder<VaultProgress>()
        _ = try vault.addFolder(at: sandbox.makeFolder("Sample", sampleFiles())) { recorder.record($0) }
        #expect(recorder.values.map(\.completedFiles) == [0, 1, 2, 3, 4, 5])
        #expect(recorder.values.allSatisfy { $0.totalFiles == 5 })
    }

    @Test func requiresAnUnlockedVault() throws {
        let vault = try sandbox.unlockedVault()
        let files = sampleFiles()
        let source = try sandbox.makeFolder("Sample", files)
        vault.lock()
        #expect(throws: VaultError.locked) { try vault.addFolder(at: source) }
        #expect(try readTree(source) == files)
    }

    @Test func symbolicLinkInsideTheSourceFailsWithoutChangingAnything() throws {
        let vault = try sandbox.unlockedVault()
        let files = sampleFiles()
        let source = try sandbox.makeFolder("Sample", files)
        let link = source.appendingPathComponent("Chapter 01/link.png")
        try FileManager.default.createSymbolicLink(
            at: link, withDestinationURL: source.appendingPathComponent("Chapter 01/001.png"))

        #expect(throws: VaultError.unsupportedEntry) { try vault.addFolder(at: source) }

        #expect(try readTree(source) == files)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path).hasSuffix("001.png"))
        #expect(sandbox.itemsDirectoryEntries().isEmpty)
        #expect(try vault.items().isEmpty)
    }

    @Test func sourceThatIsASymbolicLinkIsNotAFolder() throws {
        let vault = try sandbox.unlockedVault()
        let files = sampleFiles()
        let target = try sandbox.makeFolder("Real", files)
        let link = sandbox.documents.appendingPathComponent("Link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        #expect(throws: VaultError.sourceNotAFolder) { try vault.addFolder(at: link) }
        #expect(try readTree(target) == files)
        #expect(try sandbox.documentsEntries() == ["Link", "Real"])
        #expect(sandbox.itemsDirectoryEntries().isEmpty)
    }

    @Test func rejectsFilesMissingFoldersAndFoldersWithoutFiles() throws {
        let vault = try sandbox.unlockedVault()
        let file = sandbox.documents.appendingPathComponent("page.png")
        try makePNG(width: 4, height: 4, shade: 0).write(to: file)
        #expect(throws: VaultError.sourceNotAFolder) { try vault.addFolder(at: file) }
        #expect(throws: VaultError.sourceNotAFolder) {
            try vault.addFolder(at: self.sandbox.documents.appendingPathComponent("Missing"))
        }

        let empty = try sandbox.makeFolder("Empty", [".DS_Store": Data("finder".utf8)])
        try FileManager.default.createDirectory(
            at: empty.appendingPathComponent("Nothing here"), withIntermediateDirectories: true)
        #expect(throws: VaultError.sourceHasNoFiles) { try vault.addFolder(at: empty) }
        #expect(FileManager.default.fileExists(atPath: empty.appendingPathComponent("Nothing here").path))
        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(sandbox.itemsDirectoryEntries().isEmpty)
    }

    @Test func refusesFoldersThatOverlapTheVault() throws {
        let vault = try sandbox.unlockedVault()
        let item = try vault.addFolder(at: sandbox.makeFolder("Sample", sampleFiles()))

        #expect(throws: VaultError.pathOverlapsVault) { try vault.addFolder(at: self.sandbox.vaultDirectory) }
        #expect(throws: VaultError.pathOverlapsVault) { try vault.addFolder(at: self.sandbox.itemsDirectory) }
        #expect(throws: VaultError.pathOverlapsVault) { try vault.addFolder(at: self.sandbox.root) }

        #expect(try vault.items() == [item])
        #expect(sandbox.itemsDirectoryEntries() == [item.id.uuidString])
    }

    @Test func sourceChangedDuringLockingIsLeftInPlace() throws {
        let vault = try sandbox.unlockedVault()
        let files = sampleFiles()
        let source = try sandbox.makeFolder("Sample", files)
        let late = source.appendingPathComponent("Chapter 02/11.png")
        let latePage = makePNG(width: 4, height: 4, shade: 9)

        // A file arriving mid-lock (Finder still copying) must not be deleted unlocked.
        #expect(throws: VaultError.verificationFailed) {
            try vault.addFolder(at: source) { progress in
                if progress.completedFiles == 1 {
                    try? latePage.write(to: late)
                }
            }
        }

        var expected = files
        expected["Chapter 02/11.png"] = latePage
        #expect(try readTree(source) == expected)
        #expect(sandbox.itemsDirectoryEntries().isEmpty)
        #expect(try vault.items().isEmpty)
    }

    @Test func fileRewrittenBeforeItIsReadAbortsMidStaging() throws {
        let vault = try sandbox.unlockedVault()
        let files = sampleFiles()
        let source = try sandbox.makeFolder("Sample", files)
        // Index 3 is sealed after the first progress report; a new size makes its read disagree with the scan.
        let rewritten = source.appendingPathComponent("Chapter 02/10.png")
        let replacement = Data("rewritten with a different length".utf8)

        #expect(throws: VaultError.verificationFailed) {
            try vault.addFolder(at: source) { progress in
                if progress.completedFiles == 1 {
                    try? replacement.write(to: rewritten)
                }
            }
        }

        var expected = files
        expected["Chapter 02/10.png"] = replacement
        #expect(try readTree(source) == expected)
        #expect(sandbox.itemsDirectoryEntries().isEmpty)
    }

    @Test func fileRewrittenAfterItWasSealedIsCaughtBeforeCommit() throws {
        let vault = try sandbox.unlockedVault()
        let files = sampleFiles()
        let source = try sandbox.makeFolder("Sample", files)
        // Index 0 is already sealed by the second report; same size, new content, so only the
        // modification date can reveal the change.
        let rewritten = source.appendingPathComponent("Chapter 01/001.png")
        let original = try #require(files["Chapter 01/001.png"])
        let replacement = Data(original.reversed())

        #expect(throws: VaultError.verificationFailed) {
            try vault.addFolder(at: source) { progress in
                if progress.completedFiles == 2 {
                    try? replacement.write(to: rewritten)
                }
            }
        }

        var expected = files
        expected["Chapter 01/001.png"] = replacement
        #expect(try readTree(source) == expected)
        #expect(sandbox.itemsDirectoryEntries().isEmpty)
    }

    @Test func failureToDeleteTheOriginalKeepsTheItem() throws {
        let vault = try sandbox.unlockedVault()
        let files = sampleFiles()
        let source = try sandbox.makeFolder("Sample", files)
        // A read-only parent stops the original folder itself from being removed.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: sandbox.documents.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sandbox.documents.path)
        }

        let error = #expect(throws: VaultError.self) { try vault.addFolder(at: source) }
        guard case .originalNotRemoved(let itemID)? = error else {
            Issue.record("expected originalNotRemoved, got \(String(describing: error))")
            return
        }
        // Some of the original may be gone, but the folder itself could not be removed.
        #expect(FileManager.default.fileExists(atPath: source.path))
        let items = try vault.items()
        #expect(items.map(\.id) == [itemID])
        for file in items[0].files {
            #expect(try vault.data(forFile: file.index, inItem: itemID) == files[file.relativePath])
        }
    }

    @Test func leftoversFromAnInterruptedRunAreRemovedOnOpen() throws {
        let first = try sandbox.unlockedVault()
        let item = try first.addFolder(at: sandbox.makeFolder("Sample", sampleFiles()))
        let staging = sandbox.itemsDirectory.appendingPathComponent(".incoming-\(UUID().uuidString)")
        let deleting = sandbox.itemsDirectory.appendingPathComponent(".deleting-\(UUID().uuidString)")
        try writeTree(["f/0": Data("sealed".utf8)], under: staging)
        try writeTree(["manifest": Data("sealed".utf8)], under: deleting)
        let pendingKeybag = sandbox.vaultDirectory.appendingPathComponent("keybag.json.new")
        try Data("{}".utf8).write(to: pendingKeybag)

        let second = try sandbox.openVault()

        #expect(sandbox.itemsDirectoryEntries() == [item.id.uuidString])
        #expect(!FileManager.default.fileExists(atPath: pendingKeybag.path))
        try second.unlock(passcode: testPasscode)
        #expect(try second.items() == [item])
    }
}
