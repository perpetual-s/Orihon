import Foundation
import Testing
@testable import OrihonCore

@Suite("Folder index")
struct FolderIndexTests {
    /// The owner's layout in small: titles in `Comic`, a category, and author folders holding
    /// works and series of volumes.
    static let library = [
        "Comic/Harbor/1.png",
        "Comic/_컬러/Blue Comet/1.png",
        "Comic/_작가/김하늘/Night Train/1.png",
        "Comic/_작가/김하늘/Series/Vol 10/1.png",
        "Comic/_작가/김하늘/Series/Vol 2/1.png",
        "Comic/_작가/김하늘/Series/Vol 2/_컬러/1.png",
        "Comic/_작가/Abe/Garden/1.png",
    ]

    private func paths(_ index: FolderIndex) -> [String] {
        index.folders.map(\.path)
    }

    private func matchedPaths(_ index: FolderIndex, _ query: String, limit: Int = 100) throws -> [String] {
        try index.matches(LibrarySearch(query), limit: limit).folders.map(\.path)
    }

    @Test("Holds the folders two or more levels down, each before what it holds, in natural order")
    func naturalOrderOfPaths() throws {
        try withTemporaryDirectory { root in
            try makeTree(Self.library, in: root)
            let index = try FolderIndex.walk(root.appendingPathComponent("Comic"), rootPath: "Comic")
            #expect(paths(index) == [
                "_작가/Abe",
                "_작가/Abe/Garden",
                "_작가/김하늘",
                "_작가/김하늘/Night Train",
                "_작가/김하늘/Series",
                "_작가/김하늘/Series/Vol 2",
                "_작가/김하늘/Series/Vol 2/_컬러",
                "_작가/김하늘/Series/Vol 10",
                "_컬러/Blue Comet",
            ])
            #expect(!index.isCut)
        }
    }

    @Test("The walked folder's own subfolders are left to its listing, so nothing shows twice")
    func noDuplicates() throws {
        try withTemporaryDirectory { root in
            try makeTree(Self.library + ["Comic/Night Train/1.png"], in: root)
            let index = try FolderIndex.walk(root.appendingPathComponent("Comic"), rootPath: "Comic")
            #expect(!paths(index).contains("Harbor"))
            #expect(!paths(index).contains("_작가"))
            // Same name at two places: both are different folders, each once.
            #expect(try matchedPaths(index, "night") == ["_작가/김하늘/Night Train"])
            #expect(Set(paths(index)).count == index.folders.count)
        }
    }

    @Test("Hidden names, __MACOSX and files are left out, and nothing inside them is walked")
    func skippedNames() throws {
        try withTemporaryDirectory { root in
            try makeTree([
                "Shelf/Book/1.png", "Shelf/Book/.git/objects/", "Shelf/Book/._Extras/",
                "Shelf/__MACOSX/Book/", "Shelf/.hidden/Inside/", ".orihon-restore-1/Locked/Book/",
                "Shelf/Book/notes.txt", "Shelf/Book/Extras.png",
            ], in: root)
            let index = try FolderIndex.walk(root, rootPath: "")
            #expect(paths(index) == ["Shelf/Book"])
        }
    }

    @Test("Symbolic links are never followed, so a link cannot pull in outside folders or loop")
    func linksNotFollowed() throws {
        try withTemporaryDirectory { root in
            try makeTree(["Library/Shelf/Book/1.png", "Outside/Secret/Book/1.png"], in: root)
            let shelf = root.appendingPathComponent("Library/Shelf")
            try FileManager.default.createSymbolicLink(at: shelf.appendingPathComponent("Loop"), withDestinationURL: root.appendingPathComponent("Library"))
            try FileManager.default.createSymbolicLink(at: shelf.appendingPathComponent("Away"), withDestinationURL: root.appendingPathComponent("Outside"))
            let index = try FolderIndex.walk(root.appendingPathComponent("Library"), rootPath: "Library")
            #expect(paths(index) == ["Shelf/Book"])
        }
    }

    @Test("A folder that cannot be read is kept but not looked into, and the walk goes on")
    func unreadableFolderPassedOver() throws {
        try withTemporaryDirectory { root in
            try makeTree(["Shelf/A/Inside/1.png", "Shelf/B/Inside/1.png"], in: root)
            let unreadable = root.appendingPathComponent("Shelf/A")
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: unreadable.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: unreadable.path) }
            let index = try FolderIndex.walk(root, rootPath: "")
            #expect(paths(index) == ["Shelf/A", "Shelf/B", "Shelf/B/Inside"])
        }
    }

    @Test("A walked folder that cannot be read gives no index")
    func unreadableRootThrows() throws {
        try withTemporaryDirectory { root in
            #expect(throws: (any Error).self) {
                try FolderIndex.walk(root.appendingPathComponent("Gone"), rootPath: "Gone")
            }
        }
    }

    @Test("The folder bound keeps the shallowest folders and says the walk was cut")
    func folderLimit() throws {
        try withTemporaryDirectory { root in
            try makeTree(["A/1/x/", "A/2/", "B/1/", "B/2/"], in: root)
            // A, B, A/1, A/2, B/1, B/2 fill six; A/1/x is the seventh.
            let cut = try FolderIndex.walk(root, rootPath: "", folderLimit: 6)
            #expect(paths(cut) == ["A/1", "A/2", "B/1", "B/2"])
            #expect(cut.isCut)
            let fits = try FolderIndex.walk(root, rootPath: "", folderLimit: 7)
            #expect(paths(fits) == ["A/1", "A/1/x", "A/2", "B/1", "B/2"])
            #expect(!fits.isCut)
            // Fewer than one level: the folders kept are the first in natural order.
            let short = try FolderIndex.walk(root, rootPath: "", folderLimit: 3)
            #expect(paths(short) == ["A/1"])
            #expect(short.isCut)
        }
    }

    @Test("The depth bound stops the walk there and says so only when something lies deeper")
    func depthLimit() throws {
        try withTemporaryDirectory { root in
            try makeTree(["A/B/C/D/1.png"], in: root)
            let cut = try FolderIndex.walk(root, rootPath: "", depthLimit: 3)
            #expect(paths(cut) == ["A/B", "A/B/C"])
            #expect(cut.isCut)
            let exact = try FolderIndex.walk(root, rootPath: "", depthLimit: 4)
            #expect(paths(exact) == ["A/B", "A/B/C", "A/B/C/D"])
            #expect(!exact.isCut)
        }
    }

    @Test("A name matches by its own name, never its path, by the library's search rule")
    func matchesOwnNameOnly() throws {
        try withTemporaryDirectory { root in
            try makeTree(Self.library, in: root)
            let index = try FolderIndex.walk(root.appendingPathComponent("Comic"), rootPath: "Comic")
            #expect(try matchedPaths(index, "작가").isEmpty)
            #expect(try matchedPaths(index, "vol") == ["_작가/김하늘/Series/Vol 2", "_작가/김하늘/Series/Vol 10"])
            #expect(try matchedPaths(index, "컬러") == ["_작가/김하늘/Series/Vol 2/_컬러"])
            // As typed: the syllable being typed matches what it can still become.
            #expect(try matchedPaths(index, "김하") == ["_작가/김하늘"])
            #expect(try matchedPaths(index, "ㄱㅎ") == ["_작가/김하늘"])
            #expect(try matchedPaths(index, "").isEmpty)
            #expect(try matchedPaths(index, "  ").isEmpty)
        }
    }

    @Test("Results stop at the limit, in the index's order, and say there were more")
    func capped() throws {
        try withTemporaryDirectory { root in
            try makeTree((1...5).map { "Shelf/Vol \($0)/" }, in: root)
            let index = try FolderIndex.walk(root, rootPath: "")
            let three = try index.matches(LibrarySearch("vol"), limit: 3)
            #expect(three.folders.map(\.path) == ["Shelf/Vol 1", "Shelf/Vol 2", "Shelf/Vol 3"])
            #expect(three.isCapped)
            let all = try index.matches(LibrarySearch("vol"), limit: 5)
            #expect(all.folders.count == 5)
            #expect(!all.isCapped)
        }
    }

    @Test("A cancelled walk or search gives nothing")
    func cancellation() async throws {
        try await withTemporaryDirectory { root in
            try makeTree(Self.library, in: root)
            let walk = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                return try FolderIndex.walk(root, rootPath: "")
            }
            await #expect(throws: CancellationError.self) { try await walk.value }

            let index = try FolderIndex.walk(root, rootPath: "")
            let search = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                return try index.matches(LibrarySearch("vol"), limit: 10)
            }
            await #expect(throws: CancellationError.self) { try await search.value }
        }
    }

    /// A link listed in a folder is passed over by its type. This is the other half: the read of
    /// a folder does not follow a link standing where the folder was when its parent was read.
    @Test("A folder is not read through a link at its own name")
    func doesNotOpenThroughALink() throws {
        try withTemporaryDirectory { root in
            try makeTree(["Real/Shelf/Deep/1.png"], in: root)
            let link = root.appendingPathComponent("Link")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root.appendingPathComponent("Real"))

            #expect(throws: POSIXError.self) { try FolderIndex.walk(link, rootPath: "Link") }
            // The folder itself reads as before, and the link beside it is not among its folders.
            #expect(try FolderIndex.walk(root.appendingPathComponent("Real"), rootPath: "Real").folders.map(\.path) == ["Shelf/Deep"])
            #expect(try FolderIndex.walk(root, rootPath: "").folders.map(\.path) == ["Real/Shelf", "Real/Shelf/Deep"])
        }
    }

    /// "The same" is as Swift compares strings, which is how IDs are compared, and scalar for
    /// scalar once composed, which is how settings keys are spelled. Scalar for scalar as they
    /// stand they can differ: browsing spells a shelf's path as the system gives it back, while
    /// the index keeps each name as stored, so below a folder stored composed the two spell that
    /// folder differently.
    @Test("A result's ID is the one a listing of its parent gives, in either spelling of the names on the way")
    func relativePathAsListed() throws {
        try withTemporaryDirectory { root in
            let decomposed = "김하늘 Café".decomposedStringWithCanonicalMapping
            let composed = "박바다 Café".precomposedStringWithCanonicalMapping
            try makeTree(["Comic/_작가/\(decomposed)/Work/1.png", "Comic/_작가/\(composed)/Series/Vol 1/1.png"], in: root)
            let comic = root.appendingPathComponent("Comic")
            let index = try FolderIndex.walk(comic, rootPath: "Comic")
            let topLevel = try FolderIndex.walk(root, rootPath: "")

            // Each folder two or more levels down, against the ID its own parent's listing gives it.
            for found in index.folders {
                let url = comic.appendingPathComponent(found.path, isDirectory: true)
                let parent = url.deletingLastPathComponent()
                let name = try #require(PathNames.of(found.path).last)
                let listed = try #require(try LibraryScanner().folderListing(of: parent).subfolders.first { $0.name == name })
                let listedID = BookID.folder(relativePath: BookID.childPath(of: BookID.relativePath(of: parent, in: root), named: listed.name))
                let foundID = BookID.folder(relativePath: index.relativePath(of: found))
                #expect(foundID == listedID)
                #expect(foundID.precomposedStringWithCanonicalMapping.unicodeScalars.elementsEqual(listedID.precomposedStringWithCanonicalMapping.unicodeScalars))
                #expect(topLevel.folders.contains { BookID.folder(relativePath: topLevel.relativePath(of: $0)) == listedID })
            }
            #expect(index.folders.count == 5)
        }
    }

    @Test("A locked folder leaves the index with everything inside it, and nothing else does")
    func removingLockedFolder() throws {
        try withTemporaryDirectory { root in
            try makeTree(Self.library + ["Comic/_작가/김하늘/Series/Vol 1/1.png"], in: root)
            let top = try FolderIndex.walk(root, rootPath: "")
            let comic = try FolderIndex.walk(root.appendingPathComponent("Comic"), rootPath: "Comic")

            // A folder two levels down, by its path below Documents; "Vol 10" is not inside "Vol 1".
            let vol1 = comic.removingFolder(atOrBelow: "Comic/_작가/김하늘/Series/Vol 1")
            #expect(paths(vol1) == paths(comic).filter { $0 != "_작가/김하늘/Series/Vol 1" })
            // One of the walked folder's own subfolders takes what is inside it.
            #expect(paths(comic.removingFolder(atOrBelow: "Comic/_작가")) == ["_컬러/Blue Comet"])
            #expect(paths(top.removingFolder(atOrBelow: "Comic")).isEmpty)
            // In the other spelling of the name.
            let decomposed = "Comic/_작가/김하늘".decomposedStringWithCanonicalMapping
            #expect(paths(comic.removingFolder(atOrBelow: decomposed)) == ["_작가/Abe", "_작가/Abe/Garden", "_컬러/Blue Comet"])
            // The walked folder itself, or a folder holding it: nothing is left.
            #expect(comic.removingFolder(atOrBelow: "Comic").folders.isEmpty)
            let author = try FolderIndex.walk(root.appendingPathComponent("Comic/_작가/김하늘"), rootPath: "Comic/_작가/김하늘")
            #expect(author.removingFolder(atOrBelow: "Comic/_작가").folders.isEmpty)
            // Elsewhere, or a sibling whose name only starts the same way: nothing changes.
            #expect(paths(comic.removingFolder(atOrBelow: "Other")) == paths(comic))
            #expect(paths(comic.removingFolder(atOrBelow: "Comi")) == paths(comic))
        }
    }

    /// Swift joins "/" and a combining mark that follows it into one character, so a prefix cut
    /// by character does not find "Comic/" at the start of such a path, and the locked folder
    /// would stay in the index and in the results (`PathNames`).
    @Test("A locked folder whose name begins with a combining mark leaves the index too")
    func removingLockedFolderNamedFromACombiningMark() throws {
        try withTemporaryDirectory { root in
            let marked = "\u{301}Marked"
            try makeTree(["Comic/\(marked)/Deep/1.png", "Comic/Shelf/\(marked)/Deep/1.png", "Comic/Shelf/Plain/1.png"], in: root)
            let comic = try FolderIndex.walk(root.appendingPathComponent("Comic"), rootPath: "Comic")
            #expect(paths(comic) == ["\(marked)/Deep", "Shelf/\(marked)", "Shelf/\(marked)/Deep", "Shelf/Plain"])

            // One of the walked folder's own subfolders, named from a mark.
            #expect(paths(comic.removingFolder(atOrBelow: "Comic/\(marked)")) == ["Shelf/\(marked)", "Shelf/\(marked)/Deep", "Shelf/Plain"])
            // One further down.
            #expect(paths(comic.removingFolder(atOrBelow: "Comic/Shelf/\(marked)")) == ["\(marked)/Deep", "Shelf/Plain"])
            // The walked folder is itself named from a mark.
            let inside = try FolderIndex.walk(root.appendingPathComponent("Comic/\(marked)"), rootPath: "Comic/\(marked)")
            #expect(inside.removingFolder(atOrBelow: "Comic").folders.isEmpty)
            #expect(inside.removingFolder(atOrBelow: "Comic/\(marked)").folders.isEmpty)
        }
    }
}
