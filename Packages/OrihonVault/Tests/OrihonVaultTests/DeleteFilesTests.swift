import Foundation
import Testing
@testable import OrihonVault

@Suite("Deleting part of an item")
final class DeleteFilesTests {
    let sandbox: Sandbox

    init() throws {
        sandbox = try Sandbox()
    }

    deinit {
        sandbox.removeAll()
    }

    /// The item's files by path, each as the vault gives it back.
    private func contents(of item: VaultItemInfo, in vault: Vault) throws -> [String: Data] {
        var found: [String: Data] = [:]
        for file in item.files {
            found[file.relativePath] = try vault.data(forFile: file.index, inItem: item.id)
        }
        return found
    }

    @Test("A book is deleted from an item and everything else in it stays as it was")
    func deletesABookAndKeepsTheRest() throws {
        let vault = try sandbox.unlockedVault()
        let files = sampleFiles()
        let item = try vault.addFolder(at: sandbox.makeFolder("Volume 1", files))
        let doomed = item.files.filter { $0.relativePath.hasPrefix("Chapter 01/") }
        let kept = item.files.filter { !$0.relativePath.hasPrefix("Chapter 01/") }
        #expect(doomed.count == 2)

        let after = try #require(try vault.deleteFiles(directlyIn: ["Chapter 01"], ofItem: item.id))

        // What stays keeps its index, its description and its contents.
        #expect(after.files == kept)
        #expect(after.books.map(\.relativeDirectory) == ["Chapter 02"])
        #expect(try vault.items() == [after])
        #expect(try contents(of: after, in: vault) == files.filter { !$0.key.hasPrefix("Chapter 01/") })
        // What went is gone from the disk and is not a file of the item any more.
        for file in doomed {
            #expect(!FileManager.default.fileExists(atPath: sandbox.sealedFile(file.index, of: item.id).path))
            #expect(throws: VaultError.fileNotFound) { try vault.data(forFile: file.index, inItem: item.id) }
        }
        for file in kept {
            #expect(FileManager.default.fileExists(atPath: sandbox.sealedFile(file.index, of: item.id).path))
        }
        #expect(try vault.damagedItemIDs().isEmpty)
    }

    @Test("Removing the lock afterwards gives back the folder without what was deleted")
    func restoreLeavesOutWhatWasDeleted() throws {
        let vault = try sandbox.unlockedVault()
        let files = sampleFiles()
        let item = try vault.addFolder(at: sandbox.makeFolder("Volume 1", files))
        try vault.deleteFiles(directlyIn: ["Chapter 01"], ofItem: item.id)
        let recorder = Recorder<VaultProgress>()

        let restored = try vault.restoreItem(item.id, into: sandbox.documents) { recorder.record($0) }

        let expected = files.filter { !$0.key.hasPrefix("Chapter 01/") }
        #expect(try readTree(restored) == expected)
        #expect(recorder.values.map(\.completedFiles) == Array(0...expected.count))
        #expect(recorder.values.allSatisfy { $0.totalFiles == expected.count })
        #expect(try vault.items().isEmpty)
        #expect(sandbox.itemsDirectoryEntries().isEmpty)
    }

    @Test("Only the files lying directly in a directory go, not those in folders below it")
    func deletesOnlyADirectorysOwnFiles() throws {
        let vault = try sandbox.unlockedVault()
        let files = [
            "Vol/001.png": makePNG(width: 40, height: 60, shade: 1),
            "Vol/info.xml": Data("beside the pages".utf8),
            "Vol/Extra/001.png": makePNG(width: 40, height: 60, shade: 2),
            "Volume/001.png": makePNG(width: 40, height: 60, shade: 3),
        ]
        let item = try vault.addFolder(at: sandbox.makeFolder("Series", files))

        let after = try #require(try vault.deleteFiles(directlyIn: ["Vol"], ofItem: item.id))

        // "Vol/Extra" is a book of its own, and "Volume" only begins with the same letters.
        #expect(try contents(of: after, in: vault) == files.filter { $0.key == "Vol/Extra/001.png" || $0.key == "Volume/001.png" })
    }

    @Test("When no file is left the item itself is deleted")
    func deletingEverythingDeletesTheItem() throws {
        let vault = try sandbox.unlockedVault()
        let item = try vault.addFolder(at: sandbox.makeFolder("Volume 1", sampleFiles()))

        let afterBooks = try #require(try vault.deleteFiles(directlyIn: ["Chapter 01", "Chapter 02"], ofItem: item.id))
        // No book is left, and a file that was never a page still is: the item is listed, and
        // its lock can still be removed.
        #expect(afterBooks.books.isEmpty)
        #expect(afterBooks.files.map(\.relativePath) == ["notes.txt"])
        #expect(try vault.items() == [afterBooks])

        #expect(try vault.deleteFiles(directlyIn: [""], ofItem: item.id) == nil)
        #expect(try vault.items().isEmpty)
        #expect(sandbox.itemsDirectoryEntries().isEmpty)
        #expect(throws: VaultError.itemNotFound) { try vault.deleteFiles(directlyIn: [""], ofItem: item.id) }
    }

    @Test("A directory with no file in it changes nothing")
    func aDirectoryWithNoFilesChangesNothing() throws {
        let vault = try sandbox.unlockedVault()
        let item = try vault.addFolder(at: sandbox.makeFolder("Volume 1", sampleFiles()))
        let manifest = try Data(contentsOf: sandbox.manifestFile(of: item.id))

        #expect(try vault.deleteFiles(directlyIn: ["Chapter 03", "Chapter", "chapter 01/"], ofItem: item.id) == item)
        #expect(try vault.deleteFiles(directlyIn: [], ofItem: item.id) == item)

        #expect(try Data(contentsOf: sandbox.manifestFile(of: item.id)) == manifest)
        #expect(try vault.items() == [item])
    }

    @Test("A deletion stopped after the manifest was replaced leaves the item whole, and listing the items finishes it")
    func aStoppedDeletionIsFinishedWhenTheItemsAreListed() throws {
        let vault = try sandbox.unlockedVault()
        let files = sampleFiles()
        let item = try vault.addFolder(at: sandbox.makeFolder("Volume 1", files))
        let doomed = try #require(item.files.first { $0.relativePath == "Chapter 01/001.png" })
        let sealed = try Data(contentsOf: sandbox.sealedFile(doomed.index, of: item.id))
        let marker = sandbox.itemDirectory(item.id).appendingPathComponent("sweep")
        try vault.deleteFiles(directlyIn: ["Chapter 01"], ofItem: item.id)
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        // As a crash between the two steps leaves it: the manifest no longer has the file, its
        // sealed contents are still there, and so is the marker that says so.
        try sealed.write(to: sandbox.sealedFile(doomed.index, of: item.id))
        try Data().write(to: marker)

        let listed = try #require(try vault.items().first)

        #expect(!listed.files.contains { $0.index == doomed.index })
        #expect(try vault.damagedItemIDs().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: sandbox.sealedFile(doomed.index, of: item.id).path))
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        #expect(throws: VaultError.fileNotFound) { try vault.data(forFile: doomed.index, inItem: item.id) }
        #expect(try contents(of: listed, in: vault) == files.filter { !$0.key.hasPrefix("Chapter 01/") })
    }

    @Test("A marker left before the manifest was replaced costs nothing: no file of the item goes")
    func aMarkerWithoutADeletionRemovesNothing() throws {
        let vault = try sandbox.unlockedVault()
        let files = sampleFiles()
        let item = try vault.addFolder(at: sandbox.makeFolder("Volume 1", files))
        let marker = sandbox.itemDirectory(item.id).appendingPathComponent("sweep")
        try Data().write(to: marker)

        #expect(try vault.items() == [item])

        #expect(!FileManager.default.fileExists(atPath: marker.path))
        #expect(try contents(of: item, in: vault) == files)
    }

    @Test("A deletion stopped before the manifest was replaced leaves the item as it was")
    func aLeftoverPendingManifestIsHarmless() throws {
        let vault = try sandbox.unlockedVault()
        let files = sampleFiles()
        let item = try vault.addFolder(at: sandbox.makeFolder("Volume 1", files))
        let pending = sandbox.itemDirectory(item.id).appendingPathComponent("manifest.new")
        try Data("half written".utf8).write(to: pending)

        #expect(try vault.items() == [item])
        #expect(try contents(of: item, in: vault) == files)

        let after = try #require(try vault.deleteFiles(directlyIn: ["Chapter 01"], ofItem: item.id))

        #expect(after.books.map(\.relativeDirectory) == ["Chapter 02"])
        #expect(!FileManager.default.fileExists(atPath: pending.path))
        let restored = try vault.restoreItem(item.id, into: sandbox.documents)
        #expect(try readTree(restored) == files.filter { !$0.key.hasPrefix("Chapter 01/") })
    }

    @Test("A stand-in never takes the name of a file the item really has")
    func aStandInAvoidsARealFilesName() throws {
        let vault = try sandbox.unlockedVault()
        // Hidden folders are locked too, so a folder of this very name may be in an item.
        let files = [
            "\(ItemManifest.deletedDirectory)/1": Data("a real file".utf8),
            "page.png": makePNG(width: 40, height: 60, shade: 1),
            "Vol/001.png": makePNG(width: 40, height: 60, shade: 2),
        ]
        let item = try vault.addFolder(at: sandbox.makeFolder("Odd", files))
        let page = try #require(item.files.first { $0.relativePath == "page.png" })
        #expect(page.index == 1, "the test needs the deleted file's index to be the real file's name")

        let after = try #require(try vault.deleteFiles(directlyIn: [""], ofItem: item.id))

        #expect(try contents(of: after, in: vault) == files.filter { $0.key != "page.png" })
        let restored = try vault.restoreItem(item.id, into: sandbox.documents)
        #expect(try readTree(restored) == files.filter { $0.key != "page.png" })
    }

    @Test("Nothing is deleted while the vault is locked")
    func refusesWhileLocked() throws {
        let vault = try sandbox.unlockedVault()
        let item = try vault.addFolder(at: sandbox.makeFolder("Volume 1", sampleFiles()))
        vault.lock()

        #expect(throws: VaultError.locked) { try vault.deleteFiles(directlyIn: ["Chapter 01"], ofItem: item.id) }

        try vault.unlock(passcode: testPasscode)
        #expect(try vault.items() == [item])
    }
}

@Suite("Deleting part of an item: the manifest")
struct DeletedFilesManifestTests {
    /// A manifest's file entry as builds from before deletion read it: they knew no `deleted`.
    private struct EarlierFile: Decodable {
        let index: Int
        let relativePath: String
        let byteCount: Int
        let pixelWidth: Int?
        let pixelHeight: Int?
    }

    private struct EarlierManifest: Decodable {
        let formatVersion: Int
        let title: String
        let files: [EarlierFile]
    }

    private func manifest() -> ItemManifest {
        ItemManifest(formatVersion: ItemManifest.currentFormatVersion, title: "Series", lockedAt: Date(timeIntervalSince1970: 0), files: [
            VaultFileInfo(index: 0, relativePath: "Vol 1/001.png", byteCount: 10, pixelWidth: 4, pixelHeight: 6),
            VaultFileInfo(index: 1, relativePath: "Vol 1/002.png", byteCount: 20, pixelWidth: 4, pixelHeight: 6),
            VaultFileInfo(index: 2, relativePath: "Vol 2/001.png", byteCount: 30, pixelWidth: 4, pixelHeight: 6),
        ])
    }

    @Test("A stand-in keeps the file's index and nothing else of it")
    func aStandInKeepsOnlyTheIndex() throws {
        let after = manifest().removing { $0.directory == "Vol 1" }

        try after.validate()
        #expect(after.files.map(\.index) == [0, 1, 2])
        #expect(after.liveFiles == [manifest().files[2]])
        for standIn in after.files.prefix(2) {
            #expect(standIn.isDeleted && !standIn.isPage)
            #expect(standIn.byteCount == 0 && standIn.pixelWidth == nil && standIn.pixelHeight == nil)
            #expect(!standIn.relativePath.contains("Vol 1") && !standIn.relativePath.contains("00"))
        }
        // Deleting again, or deleting what is already gone, changes nothing more.
        #expect(after.removing { $0.directory == "Vol 1" } == after)
        #expect(after.removing { _ in false } == after)
    }

    @Test("A manifest nothing was deleted from is written exactly as before")
    func anUntouchedManifestHasNoNewKey() throws {
        let json = String(decoding: try JSONEncoder().encode(manifest()), as: UTF8.self)
        #expect(!json.contains("deleted"))
        #expect(try JSONDecoder().decode(ItemManifest.self, from: Data(json.utf8)) == manifest())
    }

    @Test("A build from before deletion still reads the item, and takes no stand-in for a page")
    func anEarlierBuildReadsWhatIsLeft() throws {
        let after = manifest().removing { $0.directory == "Vol 1" }

        let earlier = try JSONDecoder().decode(EarlierManifest.self, from: JSONEncoder().encode(after))

        // What such a build checks: the format, an index at each position, safe and distinct paths.
        #expect(earlier.formatVersion == 1)
        #expect(earlier.files.enumerated().allSatisfy { $0.offset == $0.element.index })
        #expect(earlier.files.allSatisfy { PathRules.isSafeRelativePath($0.relativePath) })
        #expect(Set(earlier.files.map(\.relativePath)).count == earlier.files.count)
        // What it shows as pages: files with a pixel size under no hidden name.
        let pages = earlier.files.filter { file in
            file.pixelWidth != nil && file.pixelHeight != nil
                && !file.relativePath.split(separator: "/").contains { $0.hasPrefix(".") || $0 == "__MACOSX" }
        }
        #expect(pages.map(\.relativePath) == ["Vol 2/001.png"])
    }
}
