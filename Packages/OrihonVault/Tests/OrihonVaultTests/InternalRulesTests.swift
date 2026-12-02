import Foundation
import Testing
@testable import OrihonVault

@Suite("Ordering and manifest rules")
struct InternalRulesTests {
    @Test func pathsSortNaturallyComponentByComponent() {
        let paths = ["cover.png", "Chapter 10/1.png", "Chapter 2/Extra/1.png", "Chapter 2/10.png", "Chapter 2/2.png"]
        #expect(paths.sorted(by: NaturalOrder.pathPrecedes) == [
            "Chapter 2/2.png", "Chapter 2/10.png", "Chapter 2/Extra/1.png", "Chapter 10/1.png", "cover.png",
        ])
    }

    @Test(arguments: ["", "/absolute.png", "../escape.png", "a/../escape.png", "a//b.png", "./a.png", "a/.", "a/"])
    func manifestRejectsUnsafePaths(_ path: String) {
        let manifest = ItemManifest(
            formatVersion: ItemManifest.currentFormatVersion, title: "Title", lockedAt: Date(),
            files: [VaultFileInfo(index: 0, relativePath: path, byteCount: 1, pixelWidth: nil, pixelHeight: nil)])
        #expect(throws: VaultError.corruptedData) { try manifest.validate() }
    }

    /// A slash followed by a combining mark is one Character that is not "/", but the file
    /// system still reads the slash: by Character each of these is a single harmless name.
    @Test(arguments: ["../\u{301}escape.png", "a/../\u{301}escape.png", "/\u{301}absolute.png", "a/./\u{301}b.png"])
    func manifestRejectsUnsafePathsBehindACombiningMark(_ path: String) {
        let manifest = ItemManifest(
            formatVersion: ItemManifest.currentFormatVersion, title: "Title", lockedAt: Date(),
            files: [VaultFileInfo(index: 0, relativePath: path, byteCount: 1, pixelWidth: nil, pixelHeight: nil)])
        #expect(throws: VaultError.corruptedData) { try manifest.validate() }
    }

    @Test func aNameThatBeginsWithACombiningMarkIsItsOwnPathComponent() throws {
        let marked = "\u{301}Extras"
        let files = ["Chapter 2/\(marked)/1.png", "Chapter 2/1.png", "Chapter 10/1.png", "\(marked)/.hidden/1.png"].enumerated().map {
            VaultFileInfo(index: $0.offset, relativePath: $0.element, byteCount: 1, pixelWidth: 10, pixelHeight: 10)
        }
        // A real folder may have such a name; its path is safe and stays valid.
        #expect(PathRules.isSafeRelativePath(files[0].relativePath))
        #expect(files[0].directory == "Chapter 2/\(marked)")
        #expect(files[1].directory == "Chapter 2")
        #expect(files[0].isPage)
        // Hidden one level down from such a name.
        #expect(!files[3].isPage)
        #expect(!PathRules.isSafeName("a/\u{301}b"))
        // Chapter 2 and what is in it sort before Chapter 10, whatever the next name begins with.
        #expect(NaturalOrder.pathPrecedes(files[0].relativePath, files[2].relativePath))
        let item = VaultItemInfo(id: UUID(), title: "Title", lockedAt: Date(), files: Array(files.prefix(3)))
        #expect(item.books.map(\.relativeDirectory) == ["Chapter 2", "Chapter 2/\(marked)", "Chapter 10"])
    }

    @Test(arguments: ["", ".", "..", "a/b"])
    func manifestRejectsUnsafeTitles(_ title: String) {
        let manifest = ItemManifest(
            formatVersion: ItemManifest.currentFormatVersion, title: title, lockedAt: Date(),
            files: [VaultFileInfo(index: 0, relativePath: "1.png", byteCount: 1, pixelWidth: nil, pixelHeight: nil)])
        #expect(throws: VaultError.corruptedData) { try manifest.validate() }
    }

    @Test func manifestRejectsOutOfOrderIndices() {
        let manifest = ItemManifest(
            formatVersion: ItemManifest.currentFormatVersion, title: "Title", lockedAt: Date(),
            files: [VaultFileInfo(index: 1, relativePath: "1.png", byteCount: 1, pixelWidth: nil, pixelHeight: nil)])
        #expect(throws: VaultError.corruptedData) { try manifest.validate() }
    }

    @Test func manifestDuplicatesAreComparedByBytes() throws {
        func manifest(_ paths: [String]) -> ItemManifest {
            ItemManifest(
                formatVersion: ItemManifest.currentFormatVersion, title: "Title", lockedAt: Date(),
                files: paths.enumerated().map {
                    VaultFileInfo(index: $0.offset, relativePath: $0.element, byteCount: 1, pixelWidth: nil, pixelHeight: nil)
                })
        }
        // "é" precomposed and decomposed are equal Strings but distinct file names.
        try manifest(["caf\u{E9}.png", "cafe\u{301}.png"]).validate()
        #expect(throws: VaultError.corruptedData) { try manifest(["a.png", "a.png"]).validate() }
    }

    @Test func manifestAcceptsOrdinaryPaths() throws {
        let manifest = ItemManifest(
            formatVersion: ItemManifest.currentFormatVersion, title: "Volume 1", lockedAt: Date(),
            files: [
                VaultFileInfo(index: 0, relativePath: ".hidden", byteCount: 0, pixelWidth: nil, pixelHeight: nil),
                VaultFileInfo(index: 1, relativePath: "Chapter 1/..x.png", byteCount: 1, pixelWidth: 2, pixelHeight: 3),
            ])
        try manifest.validate()
    }
}
