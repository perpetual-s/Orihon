import Foundation
import Testing
@testable import OrihonVault

@Suite("Reading, tampering and leaks")
final class IntegrityTests {
    let sandbox: Sandbox

    init() throws {
        sandbox = try Sandbox()
    }

    deinit {
        sandbox.removeAll()
    }

    @Test func dataReturnsTheExactOriginalBytes() throws {
        let vault = try sandbox.unlockedVault()
        let files = sampleFiles()
        let item = try vault.addFolder(at: sandbox.makeFolder("Volume 1", files))

        for file in item.files {
            #expect(try vault.data(forFile: file.index, inItem: item.id) == files[file.relativePath])
        }
        #expect(throws: VaultError.fileNotFound) { try vault.data(forFile: item.files.count, inItem: item.id) }
        #expect(throws: VaultError.fileNotFound) { try vault.data(forFile: -1, inItem: item.id) }
        #expect(throws: VaultError.itemNotFound) { try vault.data(forFile: 0, inItem: UUID()) }

        vault.lock()
        #expect(throws: VaultError.locked) { try vault.data(forFile: 0, inItem: item.id) }
    }

    @Test func flippedByteIsCorruptedData() throws {
        let (vault, item) = try lockedSample()
        let url = sandbox.sealedFile(1, of: item.id)
        var sealed = try Data(contentsOf: url)
        sealed[sealed.count / 2] ^= 0x01
        try sealed.write(to: url)

        #expect(throws: VaultError.corruptedData) { try vault.data(forFile: 1, inItem: item.id) }
        #expect(try vault.data(forFile: 0, inItem: item.id).isEmpty == false)
    }

    @Test func swappedFilesAreCorruptedData() throws {
        let (vault, item) = try lockedSample()
        let first = sandbox.sealedFile(0, of: item.id)
        let second = sandbox.sealedFile(1, of: item.id)
        let firstData = try Data(contentsOf: first)
        try Data(contentsOf: second).write(to: first)
        try firstData.write(to: second)

        #expect(throws: VaultError.corruptedData) { try vault.data(forFile: 0, inItem: item.id) }
        #expect(throws: VaultError.corruptedData) { try vault.data(forFile: 1, inItem: item.id) }
    }

    @Test func fileMovedBetweenItemsIsCorruptedData() throws {
        let vault = try sandbox.unlockedVault()
        let one = try vault.addFolder(at: sandbox.makeFolder("One", sampleFiles()))
        let two = try vault.addFolder(at: sandbox.makeFolder("Two", sampleFiles()))
        try Data(contentsOf: sandbox.sealedFile(0, of: one.id)).write(to: sandbox.sealedFile(0, of: two.id))
        try Data(contentsOf: sandbox.manifestFile(of: one.id)).write(to: sandbox.manifestFile(of: two.id))

        #expect(throws: VaultError.corruptedData) { try vault.data(forFile: 0, inItem: two.id) }
        // The damaged item does not hide the healthy one.
        #expect(try vault.items() == [one])
        #expect(try vault.damagedItemIDs() == [two.id])
    }

    @Test func truncatedOrMissingFilesAreCorruptedData() throws {
        let (vault, item) = try lockedSample()
        try Data([1, 2, 3]).write(to: sandbox.sealedFile(0, of: item.id))
        try FileManager.default.removeItem(at: sandbox.sealedFile(1, of: item.id))

        #expect(throws: VaultError.corruptedData) { try vault.data(forFile: 0, inItem: item.id) }
        #expect(throws: VaultError.corruptedData) { try vault.data(forFile: 1, inItem: item.id) }
        #expect(throws: VaultError.fileNotFound) { try vault.data(forFile: item.files.count, inItem: item.id) }
    }

    @Test func tamperedManifestIsCorruptedData() throws {
        let (vault, item) = try lockedSample()
        let url = sandbox.manifestFile(of: item.id)
        var sealed = try Data(contentsOf: url)
        sealed[20] ^= 0x80
        try sealed.write(to: url)

        #expect(try vault.items().isEmpty)
        #expect(try vault.damagedItemIDs() == [item.id])
        #expect(throws: VaultError.corruptedData) { try vault.restoreItem(item.id, into: self.sandbox.documents) }
        #expect(try sandbox.documentsEntries().isEmpty)

        try vault.deleteItem(item.id)
        #expect(try vault.damagedItemIDs().isEmpty)
        #expect(sandbox.itemsDirectoryEntries().isEmpty)
    }

    @Test func damagedKeybag() throws {
        _ = try sandbox.unlockedVault()
        let keybagURL = sandbox.vaultDirectory.appendingPathComponent("keybag.json")
        let original = try Data(contentsOf: keybagURL)

        // A flipped bit in the wrapped key is indistinguishable from a wrong passcode.
        var keybag = try JSONSerialization.jsonObject(with: original) as! [String: Any]
        var wrapped = Data(base64Encoded: keybag["sealedMasterKey"] as! String)!
        wrapped[wrapped.count - 1] ^= 0x01
        keybag["sealedMasterKey"] = wrapped.base64EncodedString()
        try JSONSerialization.data(withJSONObject: keybag).write(to: keybagURL)
        #expect(throws: VaultError.wrongPasscode) { try self.sandbox.openVault().unlock(passcode: testPasscode) }

        try Data("not json".utf8).write(to: keybagURL)
        #expect(throws: VaultError.corruptedData) { try self.sandbox.openVault().unlock(passcode: testPasscode) }

        try original.write(to: keybagURL)
        try sandbox.openVault().unlock(passcode: testPasscode)
    }

    @Test func lockedFolderLeavesNoReadableTrace() throws {
        let vault = try sandbox.unlockedVault()
        let markers = ["QZXTitleMarker", "QZXDirectoryMarker", "QZXFileMarker", "QZXContentMarker"]
        let page = makePNG(width: 31, height: 47, shade: 9)
        let files = [
            "QZXDirectoryMarker 01/QZXFileMarker-001.png": page,
            "QZXFileMarker-notes.txt": Data("QZXContentMarker: distinctive plaintext page bytes".utf8),
        ]
        let item = try vault.addFolder(at: sandbox.makeFolder("QZXTitleMarker Volume", files))
        #expect(item.title == "QZXTitleMarker Volume")
        vault.lock()

        let pngSignature = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let pngEnd = Data([0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82])
        let pageSlice = page.subdata(in: (page.count / 2 - 12)..<(page.count / 2 + 12))
        let needles = markers.flatMap(encodedForms) + [pngSignature, pngEnd, pageSlice]

        var scannedFiles = 0
        for relativePath in try FileManager.default.subpathsOfDirectory(atPath: sandbox.vaultDirectory.path) {
            #expect(!relativePath.contains("QZX"), "name leaks: \(relativePath)")
            var isDirectory: ObjCBool = false
            let url = sandbox.vaultDirectory.appendingPathComponent(relativePath)
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue
            else { continue }
            scannedFiles += 1
            let contents = try Data(contentsOf: url)
            for needle in needles {
                #expect(contents.range(of: needle) == nil, "content leaks in \(relativePath)")
            }
        }
        // keybag.json, the manifest and two sealed files.
        #expect(scannedFiles == 4)
        #expect(try sandbox.documentsEntries().isEmpty)
    }

    private func lockedSample() throws -> (Vault, VaultItemInfo) {
        let vault = try sandbox.unlockedVault()
        let item = try vault.addFolder(at: sandbox.makeFolder("Volume 1", sampleFiles()))
        return (vault, item)
    }
}
