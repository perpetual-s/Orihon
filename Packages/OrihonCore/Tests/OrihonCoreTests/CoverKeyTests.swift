import Foundation
import Testing
@testable import OrihonCore

/// Covers read from inside a folder must be found and dropped when it is locked, whichever
/// spelling of Documents built their URLs and after the folder is gone.
@Suite("Cover keys")
struct CoverKeyTests {
    /// A device's Documents: reached as `/var/...`, listed as `/private/var/...`.
    let spellings = ["/var/mobile/Containers/Data/Application/A/Documents", "/private/var/mobile/Containers/Data/Application/A/Documents"]

    func key(_ absolutePath: String) -> String {
        CoverKey.file(at: URL(fileURLWithPath: absolutePath), documentsSpelled: spellings)
    }

    @Test func aCoverHasOneKeyWhicheverSpellingOfDocumentsBuiltIt() {
        let viaVar = key("/var/mobile/Containers/Data/Application/A/Documents/Shelf/Vol 1/001.png")
        let viaPrivate = key("/private/var/mobile/Containers/Data/Application/A/Documents/Shelf/Vol 1/001.png")
        #expect(viaVar == viaPrivate)
        #expect(viaVar == CoverKey.file(at: URL(fileURLWithPath: "/var/mobile/Containers/Data/Application/A/Documents/Shelf/./Vol 1/001.png"), documentsSpelled: spellings))
    }

    @Test func aLockedFolderCoversWhatIsInsideItInEitherSpelling() {
        let scope = CoverKey.Scope.folder(relativePath: "Shelf/Vol 1")
        #expect(CoverKey.isKey(key("/var/mobile/Containers/Data/Application/A/Documents/Shelf/Vol 1/001.png"), in: scope))
        #expect(CoverKey.isKey(key("/private/var/mobile/Containers/Data/Application/A/Documents/Shelf/Vol 1/Extras/002.png"), in: scope))
        #expect(!CoverKey.isKey(key("/var/mobile/Containers/Data/Application/A/Documents/Shelf/003.png"), in: scope))
    }

    /// "Vol 1" must not take the covers of "Vol 10" or "Vol 1 Extras" with it.
    @Test func aSiblingWhoseNameStartsTheSameIsNotCovered() {
        let scope = CoverKey.Scope.folder(relativePath: "Vol 1")
        #expect(!CoverKey.isKey(key("/var/mobile/Containers/Data/Application/A/Documents/Vol 10/001.png"), in: scope))
        #expect(!CoverKey.isKey(key("/var/mobile/Containers/Data/Application/A/Documents/Vol 1 Extras/001.png"), in: scope))
        #expect(CoverKey.isKey(key("/var/mobile/Containers/Data/Application/A/Documents/Vol 1/001.png"), in: scope))
    }

    /// Names copied from a Mac are often decomposed on disk while a path may arrive composed.
    @Test func decomposedAndComposedHangulFolderNamesMatch() {
        let decomposed = "_컬러/컬러 1권/001.png".decomposedStringWithCanonicalMapping
        let coverKey = key("/var/mobile/Containers/Data/Application/A/Documents/" + decomposed)
        #expect(CoverKey.isKey(coverKey, in: .folder(relativePath: "_컬러")))
        #expect(CoverKey.isKey(coverKey, in: .folder(relativePath: "_컬러/컬러 1권")))
        #expect(CoverKey.isKey(key("/var/mobile/Containers/Data/Application/A/Documents/_컬러/001.png"),
                               in: .folder(relativePath: "_컬러".decomposedStringWithCanonicalMapping)))
        #expect(!CoverKey.isKey(coverKey, in: .folder(relativePath: "_컬러 2")))
        #expect(!CoverKey.isKey(key("/var/mobile/Containers/Data/Application/A/Documents/" + "_컬러 2/001.png".decomposedStringWithCanonicalMapping),
                                in: .folder(relativePath: "_컬러")))
    }

    @Test func lockedCoversAreFoundByItemAndNeverByFolder() {
        let itemID = UUID()
        let lockedKey = CoverKey.lockedFile(itemID: itemID, fileIndex: 3)
        #expect(CoverKey.isKey(lockedKey, in: .lockedItem(itemID)))
        #expect(CoverKey.isKey(lockedKey, in: .allLocked))
        #expect(!CoverKey.isKey(lockedKey, in: .lockedItem(UUID())))
        #expect(!CoverKey.isKey(lockedKey, in: .folder(relativePath: "")))
        let fileKey = key("/var/mobile/Containers/Data/Application/A/Documents/Vol 1/001.png")
        #expect(!CoverKey.isKey(fileKey, in: .allLocked))
        #expect(!CoverKey.isKey(fileKey, in: .lockedItem(itemID)))
    }

    /// A file outside Documents keeps its whole path, which no folder below Documents contains.
    @Test func aCoverOutsideDocumentsIsInNoFolder() {
        let outside = key("/private/var/mobile/Containers/Shared/Vol 1/001.png")
        #expect(!CoverKey.isKey(outside, in: .folder(relativePath: "Vol 1")))
    }

    /// On this Mac `/var` is a symbolic link to `/private/var`, as on a device. Foundation lists a
    /// folder's children under `/private/var` and strips `/private` from a standardized path only
    /// while it exists, so a key made before a lock and a scope taken after it must still meet.
    @Test func aKeyMadeBeforeALockMeetsTheFolderAfterItIsGone() throws {
        let documents = FileManager.default.temporaryDirectory
            .appendingPathComponent("orihon-cover-keys-" + UUID().uuidString, isDirectory: true)
        let folder = documents.appendingPathComponent("Shelf/Vol 1", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: documents) }
        try Data([0]).write(to: folder.appendingPathComponent("001.png"))
        let spellings = BookID.spellings(of: documents)

        let listed = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        let coverKey = CoverKey.file(at: try #require(listed.first), documentsSpelled: spellings)
        let folderPath = BookID.relativePath(of: folder, in: documents)
        try FileManager.default.removeItem(at: folder)

        #expect(folderPath == "Shelf/Vol 1")
        #expect(CoverKey.isKey(coverKey, in: .folder(relativePath: folderPath)))
        let laterFromPrivate = URL(fileURLWithPath: "/private" + documents.standardizedFileURL.path + "/Shelf/Vol 1/001.png")
        #expect(CoverKey.file(at: laterFromPrivate, documentsSpelled: spellings) == coverKey)
    }

    @Test func aPathIsAtOrBelowAFolderOnlyOnAPathBoundary() {
        #expect(BookID.isPath("Vol 1", atOrBelow: "Vol 1"))
        #expect(BookID.isPath("Vol 1/Extra/001.png", atOrBelow: "Vol 1"))
        #expect(!BookID.isPath("Vol 10", atOrBelow: "Vol 1"))
        #expect(!BookID.isPath("Vol", atOrBelow: "Vol 1"))
        #expect(BookID.isPath("", atOrBelow: ""))
    }
}
