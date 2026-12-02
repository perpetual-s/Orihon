import Foundation
import Testing
@testable import OrihonCore

@Suite("Favorites file")
struct FavoritesFileTests {
    @Test func listsOnePathALineInOrder() {
        let text = FavoritesFile.text(listing: ["Series/Vol 2", "Demo Manga", "_컬러"])
        #expect(text == "Series/Vol 2\nDemo Manga\n_컬러\n")
        #expect(FavoritesFile.paths(in: text) == ["Series/Vol 2", "Demo Manga", "_컬러"])
        #expect(FavoritesFile.text(listing: []) == "")
    }

    /// The same favorite reads the same on any system, however its name was spelled in the app.
    @Test func writesComposedNamesAndListsEachFavoriteOnce() {
        let composed = "만화/가".precomposedStringWithCanonicalMapping
        let decomposed = composed.decomposedStringWithCanonicalMapping
        let text = FavoritesFile.text(listing: [decomposed, composed, "A"])
        #expect(text.unicodeScalars.elementsEqual((composed + "\nA\n").unicodeScalars))
    }

    @Test func readsAFileEditedOnAnotherSystem() {
        let text = "\u{FEFF}Series/Vol 1\r\n\r\n Leading Space\r\nTrailing Space \nSeries/Vol 1\nLast"
        #expect(FavoritesFile.paths(in: text) == ["Series/Vol 1", " Leading Space", "Trailing Space ", "Last"])
    }

    /// A line is a name, whatever it looks like: there is no comment syntax to mistake one for.
    @Test func aLineThatLooksLikeACommentIsAFolder() {
        #expect(FavoritesFile.paths(in: "#01 Title\n# not a comment\n; nor this\n") == ["#01 Title", "# not a comment", "; nor this"])
    }

    /// Nothing an import reads may point outside Documents or at what the library never lists.
    @Test func linesThatCannotBeListedFoldersAreSkipped() {
        let text = [
            "../Library/Preferences", "Series/../../etc", "/etc/passwd", "Series//Vol 1", "Series/",
            ".hidden", "Series/.git", "__MACOSX", "Series/__MACOSX/x", ".", "Good/One",
        ].joined(separator: "\n")
        #expect(FavoritesFile.paths(in: text) == ["Good/One"])
        #expect(FavoritesFile.text(listing: ["..", "A\nB", "", "/abs", "Good"]) == "Good\n")
    }

    @Test func aLockedFoldersLinesAreTakenOutAndEveryOtherLineIsKeptAsItWas() {
        let text = "Series\r\nSeries/Vol 1\nSeries/Vol 10\n\nmy own note\nSeries/Vol 1/Extras\nOther/Series/Vol 1\n"
        let cleaned = FavoritesFile.text(text, withoutPathsAtOrBelow: "Series/Vol 1")
        // The shelf above, the sibling that only starts the same way and the owner's lines stay.
        #expect(cleaned == "Series\r\nSeries/Vol 10\n\nmy own note\nOther/Series/Vol 1\n")
        #expect(FavoritesFile.text(text, withoutPathsAtOrBelow: "Series/Vol 2") == nil)
        #expect(FavoritesFile.text("", withoutPathsAtOrBelow: "Series") == nil)
    }

    /// The lock names a folder as it resolved its path, the file as the owner's system wrote it.
    @Test func aLockedFolderIsFoundUnderEitherSpellingOfItsName() {
        let composed = "만화/가".precomposedStringWithCanonicalMapping
        let decomposed = composed.decomposedStringWithCanonicalMapping
        #expect(FavoritesFile.text(composed + "\nA\n", withoutPathsAtOrBelow: decomposed) == "A\n")
        #expect(FavoritesFile.text(decomposed + "\r\nA\n", withoutPathsAtOrBelow: composed) == "A\n")
    }

    /// Whatever import reads as a line, the lock must find as a line: a first line after a
    /// byte-order mark stayed in the file once, because only the reading took the mark off.
    @Test func aLockedFolderOnTheFirstLineAfterAByteOrderMarkIsTakenOut() {
        let text = "\u{FEFF}Series/Vol 1\r\nOther\r\n"
        #expect(FavoritesFile.paths(in: text) == ["Series/Vol 1", "Other"])
        // The mark stays at the start of the file, before what is now its first line.
        #expect(FavoritesFile.text(text, withoutPathsAtOrBelow: "Series/Vol 1") == "\u{FEFF}Other\r\n")
        #expect(FavoritesFile.text(text, withoutPathsAtOrBelow: "Other") == "\u{FEFF}Series/Vol 1\r\n")
        #expect(FavoritesFile.text("\u{FEFF}Series", withoutPathsAtOrBelow: "Series") == "\u{FEFF}")
    }

    /// Old Mac editors end lines with a carriage return alone, and some text carries the Unicode
    /// line and paragraph separators; each is a line both to import and to the lock.
    @Test func everyKindOfLineBreakEndsALine() {
        let text = "A\rSeries/Vol 1\rB\u{2028}Series/Vol 1/Extras\u{2029}C\u{85}D\nE"
        #expect(FavoritesFile.paths(in: text) == ["A", "Series/Vol 1", "B", "Series/Vol 1/Extras", "C", "D", "E"])
        #expect(FavoritesFile.text(text, withoutPathsAtOrBelow: "Series/Vol 1") == "A\rB\u{2028}C\u{85}D\nE")
        // Taking nothing out gives nothing back, and every line keeps its own ending.
        #expect(FavoritesFile.text(text, withoutPathsAtOrBelow: "Elsewhere") == nil)
        #expect(FavoritesFile.text("A\r\nSeries\rB\n", withoutPathsAtOrBelow: "Series") == "A\r\nB\n")
    }

    /// Some editors on Windows save "Unicode" as UTF-16 with a byte-order mark. Such a file is
    /// read, and a lock cleans it and writes it back as it was encoded.
    @Test func aUTF16FileIsReadAndCleanedInItsOwnEncoding() throws {
        try withTemporaryDirectory { documents in
            let file = FavoritesFile.url(in: documents)
            for (mark, encoding) in [([0xFF, 0xFE] as [UInt8], String.Encoding.utf16LittleEndian), ([0xFE, 0xFF], .utf16BigEndian)] {
                let text = "만화/가\r\nSeries/Vol 1\r\nOther\r\n"
                try (Data(mark) + #require(text.data(using: encoding))).write(to: file)
                #expect(try FavoritesFile.read(in: documents) == ["만화/가", "Series/Vol 1", "Other"])

                try FavoritesFile.removePaths(atOrBelow: "Series/Vol 1", in: documents)

                let written = try Data(contentsOf: file)
                #expect(written.starts(with: mark))
                #expect(String(data: written.dropFirst(2), encoding: encoding) == "만화/가\r\nOther\r\n")
                #expect(try FavoritesFile.read(in: documents) == ["만화/가", "Other"])
            }
        }
    }

    /// A UTF-8 file with a byte-order mark keeps the mark when a lock rewrites it.
    @Test func aUTF8FileWithAByteOrderMarkIsCleanedAndKeepsTheMark() throws {
        try withTemporaryDirectory { documents in
            let file = FavoritesFile.url(in: documents)
            try (Data([0xEF, 0xBB, 0xBF]) + Data("Series/Vol 1\nOther\n".utf8)).write(to: file)
            #expect(try FavoritesFile.read(in: documents) == ["Series/Vol 1", "Other"])

            try FavoritesFile.removePaths(atOrBelow: "Series/Vol 1", in: documents)

            #expect(try Data(contentsOf: file) == Data([0xEF, 0xBB, 0xBF]) + Data("Other\n".utf8))
        }
    }

    /// A name may begin with a combining mark, which Swift joins to the slash before it; the
    /// line is still that folder inside its parent, to the lock and to the checks on each name.
    @Test func aLineIsTakenApartAtEverySlash() {
        let inside = "Series/\u{301}Vol"
        #expect(FavoritesFile.text(inside + "\nOther\n", withoutPathsAtOrBelow: "Series") == "Other\n")
        #expect(FavoritesFile.paths(in: inside) == [inside])
        // A name the library never lists and an empty name, each behind such a slash, were read
        // as part of one longer name. A climb behind one was refused before as well, since the
        // joined name began with a dot; it stays refused.
        #expect(FavoritesFile.paths(in: "__MACOSX/\u{301}x\nSeries//\u{301}x\n../\u{301}x\nSeries/../\u{301}x\n").isEmpty)
    }

    /// UTF-16 saved without its byte-order mark is valid UTF-8 with a NUL after each Latin
    /// letter. It is refused, not read as a list of names that are in no library.
    @Test func textWithANulInItIsRefused() throws {
        try withTemporaryDirectory { documents in
            let file = FavoritesFile.url(in: documents)
            let unmarked = try #require("Series\r\nOther\r\n".data(using: .utf16LittleEndian))
            try unmarked.write(to: file)
            #expect(throws: FavoritesFile.ReadError.notText) { try FavoritesFile.read(in: documents) }
            try FavoritesFile.removePaths(atOrBelow: "Series", in: documents)
            #expect(try Data(contentsOf: file) == unmarked)

            try (Data([0xFF, 0xFE]) + #require("Ser\u{0}ies\n".data(using: .utf16LittleEndian))).write(to: file)
            #expect(throws: FavoritesFile.ReadError.notText) { try FavoritesFile.read(in: documents) }
        }
    }

    @Test func theFileIsWrittenReadAndReplaced() throws {
        try withTemporaryDirectory { documents in
            #expect(try FavoritesFile.read(in: documents) == nil)

            try FavoritesFile.write(["Series/Vol 1", "B"], in: documents)
            #expect(try String(contentsOf: FavoritesFile.url(in: documents), encoding: .utf8) == "Series/Vol 1\nB\n")
            #expect(try FavoritesFile.read(in: documents) == ["Series/Vol 1", "B"])
            #expect(FavoritesFile.url(in: documents).lastPathComponent == "Orihon Favorites.txt")

            try FavoritesFile.write(["C"], in: documents)
            #expect(try FavoritesFile.read(in: documents) == ["C"])
        }
    }

    @Test func aFileThatIsNotAListOfFavoritesIsRefused() throws {
        try withTemporaryDirectory { documents in
            let file = FavoritesFile.url(in: documents)
            try Data(repeating: 0x41, count: FavoritesFile.maximumBytes + 1).write(to: file)
            #expect(throws: FavoritesFile.ReadError.tooLarge) { try FavoritesFile.read(in: documents) }
            // Not UTF-8, and no byte-order mark to say it is UTF-16.
            try Data([0xC7, 0xD1, 0xB1, 0xDB, 0x0A]).write(to: file)
            #expect(throws: FavoritesFile.ReadError.notText) { try FavoritesFile.read(in: documents) }
            // Marked as UTF-16 but cut in the middle of a character.
            try Data([0xFF, 0xFE, 0x00, 0xD8]).write(to: file)
            #expect(throws: FavoritesFile.ReadError.notText) { try FavoritesFile.read(in: documents) }
            // A lock leaves such a file alone: it is not a list this app would read.
            try FavoritesFile.removePaths(atOrBelow: "Series", in: documents)
            #expect(try Data(contentsOf: file) == Data([0xFF, 0xFE, 0x00, 0xD8]))
            // A folder of that name is not the file.
            try FileManager.default.removeItem(at: file)
            try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
            #expect(try FavoritesFile.read(in: documents) == nil)
        }
    }

    @Test func lockingAFolderTakesItOutOfTheFile() throws {
        try withTemporaryDirectory { documents in
            // No file: nothing to do, and none is made.
            try FavoritesFile.removePaths(atOrBelow: "Series", in: documents)
            #expect(!FileManager.default.fileExists(atPath: FavoritesFile.url(in: documents).path))

            try FavoritesFile.write(["Series", "Series/Vol 1", "Other"], in: documents)
            try FavoritesFile.removePaths(atOrBelow: "Series/Vol 1", in: documents)
            #expect(try FavoritesFile.read(in: documents) == ["Series", "Other"])

            // Naming nothing of it, the file is not rewritten.
            let before = try FavoritesFile.url(in: documents).resourceValues(forKeys: [.contentModificationDateKey])
            try FavoritesFile.removePaths(atOrBelow: "Elsewhere", in: documents)
            let after = try FavoritesFile.url(in: documents).resourceValues(forKeys: [.contentModificationDateKey])
            #expect(before.contentModificationDate == after.contentModificationDate)

            try FavoritesFile.removePaths(atOrBelow: "Series", in: documents)
            try FavoritesFile.removePaths(atOrBelow: "Other", in: documents)
            #expect(try FavoritesFile.read(in: documents) == [])
        }
    }

    /// A list that names a locked folder must not stay: if it cannot be rewritten it is deleted.
    @Test func aFileThatCannotBeRewrittenIsDeleted() throws {
        try withTemporaryDirectory { documents in
            struct SaveFailed: Error {}
            try FavoritesFile.write(["Series/Vol 1", "Other"], in: documents)

            try FavoritesFile.removePaths(atOrBelow: "Series/Vol 1", in: documents) { _, _ in throw SaveFailed() }

            #expect(!FileManager.default.fileExists(atPath: FavoritesFile.url(in: documents).path))
        }
    }

    /// When the file can be neither rewritten nor deleted, the caller is told, so it can say so.
    @Test func whenTheFileCanBeNeitherRewrittenNorDeletedTheLockIsTold() throws {
        try withTemporaryDirectory { documents in
            try FavoritesFile.write(["Series/Vol 1", "Other"], in: documents)
            // A folder that cannot be written to: no new file, no rename, no removal.
            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: documents.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: documents.path) }

            #expect(throws: (any Error).self) { try FavoritesFile.removePaths(atOrBelow: "Series/Vol 1", in: documents) }
            // A folder the file does not name is no failure.
            try FavoritesFile.removePaths(atOrBelow: "Elsewhere", in: documents)
        }
    }
}
