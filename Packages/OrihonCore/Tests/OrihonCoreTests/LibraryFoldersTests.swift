import Foundation
import Testing
@testable import OrihonCore

@Suite("Library folders: new, move, delete")
struct LibraryFoldersTests {
    /// Every regular file below `root` by its path with its bytes, a link as its path with "@",
    /// an empty folder as its path with "/". Hidden names included.
    private func tree(_ root: URL) throws -> [String: Data] {
        var found: [String: Data] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: root.path) {
            let url = root.appendingPathComponent(path)
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey])
            if values.isSymbolicLink == true {
                found[path + "@"] = Data()
            } else if values.isRegularFile == true {
                found[path] = try Data(contentsOf: url)
            } else if values.isDirectory == true, try FileManager.default.contentsOfDirectory(atPath: url.path).isEmpty {
                found[path + "/"] = Data()
            }
        }
        return found
    }

    private func names(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    private func write(_ files: [String: String], in folder: URL) throws {
        for (path, text) in files {
            let url = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
    }

    /// A library beside a folder that is not part of it.
    private func library(in root: URL) throws -> (library: URL, outside: URL) {
        let library = root.appendingPathComponent("Documents", isDirectory: true)
        let outside = root.appendingPathComponent("Outside", isDirectory: true)
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        try write(["keep.txt": "outside"], in: outside)
        return (library, outside)
    }

    private func failure(_ work: () throws -> Void) -> LibraryFolders.Failure? {
        do {
            try work()
            return nil
        } catch {
            return error as? LibraryFolders.Failure
        }
    }

    // MARK: Names

    @Test("A folder name is trimmed, and refused when empty, hidden or holding a separator")
    func validNames() {
        #expect(LibraryFolders.validName("  김하늘 \n") == "김하늘")
        #expect(LibraryFolders.validName("_작가") == "_작가")
        #expect(LibraryFolders.validName("Vol. 1 (완)") == "Vol. 1 (완)")
        #expect(LibraryFolders.validName(String(repeating: "가", count: 85)) != nil)
        for refused in ["", "   ", ".hidden", "..", ".", "__MACOSX", "a/b", "a:b", "a\nb", "a\u{0}b", "tab\there", String(repeating: "가", count: 86)] {
            #expect(LibraryFolders.validName(refused) == nil, "\(refused.debugDescription)")
        }
        // A period joined to a mark is one character that is not a period, but its first byte is
        // one; a leading mark; a line or paragraph separator; a direction override and other
        // format characters.
        for refused in [".\u{301}x", "\u{301}Marked", "a\u{2028}b", "a\u{2029}b", "abc\u{202E}gnp.exe", "\u{FEFF}name", "a\u{200B}b"] {
            #expect(LibraryFolders.validName(refused) == nil, "\(refused.debugDescription)")
        }
        // Marks inside a name, either spelling of Hangul, emoji up to the byte limit.
        #expect(LibraryFolders.validName("Cafe\u{301}") == "Cafe\u{301}")
        #expect(LibraryFolders.validName("김하늘".decomposedStringWithCanonicalMapping) != nil)
        #expect(LibraryFolders.validName(String(repeating: "😀", count: 63)) != nil)
        #expect(LibraryFolders.validName(String(repeating: "😀", count: 64)) == nil)
    }

    @Test("Of folders chosen together, each is acted on once and none that lies inside another")
    func outermostOfSeveral() {
        #expect(LibraryFolders.outermost(of: []) == [])
        #expect(LibraryFolders.outermost(of: ["A", "B", "A 2"]) == [0, 1, 2])
        #expect(LibraryFolders.outermost(of: ["Shelf/Title", "Shelf", "Other", "Shelf/Title/Ch 1"]) == [1, 2])
        // The same folder twice, the second time in the other spelling.
        #expect(LibraryFolders.outermost(of: ["만화/가", "Other", "만화/가".decomposedStringWithCanonicalMapping]) == [0, 1])
        // A name that only begins the same way is not inside.
        #expect(LibraryFolders.outermost(of: ["Vol 1", "Vol 10"]) == [0, 1])
    }

    // MARK: A new folder

    @Test("Makes an empty folder where asked, and touches nothing when the name is taken")
    func createsAFolder() throws {
        try withTemporaryDirectory { root in
            let (library, outside) = try library(in: root)
            let folders = LibraryFolders(library: library)
            try write(["Comic/Title/1.png": "page"], in: library)

            let top = try folders.createFolder(named: " _작가 ", in: library)
            #expect(top.lastPathComponent == "_작가")
            let inner = try folders.createFolder(named: "김하늘", in: top)
            #expect(inner.deletingLastPathComponent().lastPathComponent == "_작가")
            #expect(try names(in: library) == ["Comic", "_작가"])

            // Taken by a folder, by a file, and in the other spelling of the same name.
            try write(["Comic/file.txt": "x"], in: library)
            let comic = library.appendingPathComponent("Comic")
            #expect(failure { _ = try folders.createFolder(named: "Title", in: comic) } == .nameTaken)
            #expect(failure { _ = try folders.createFolder(named: "file.txt", in: comic) } == .nameTaken)
            #expect(failure { _ = try folders.createFolder(named: "김하늘".decomposedStringWithCanonicalMapping, in: top) } == .nameTaken)
            #expect(failure { _ = try folders.createFolder(named: ".hidden", in: comic) } == .invalidName)
            #expect(failure { _ = try folders.createFolder(named: "a/b", in: comic) } == .invalidName)

            // Not in the library: outside it, through a link, in a hidden folder, nowhere.
            try FileManager.default.createSymbolicLink(at: library.appendingPathComponent("Linked"), withDestinationURL: outside)
            try write([".Hidden/keep.txt": "x"], in: library)
            for parent in [outside, library.appendingPathComponent("Linked"), library.appendingPathComponent(".Hidden"), library.appendingPathComponent("Missing"), root] {
                #expect(failure { _ = try folders.createFolder(named: "New", in: parent) } == .destinationNotAFolder)
            }
            #expect(try tree(outside) == ["keep.txt": Data("outside".utf8)])
            #expect(try tree(comic) == ["Title/1.png": Data("page".utf8), "file.txt": Data("x".utf8)])
        }
    }

    // MARK: Moving

    @Test("Moves a folder whole into another, and into the library's top")
    func movesAFolder() throws {
        try withTemporaryDirectory { root in
            let (library, _) = try library(in: root)
            let folders = LibraryFolders(library: library)
            try write(["Comic/별빛/1권/1.png": "one", "Comic/별빛/1권/.hidden": "h", "Comic/별빛/notes.txt": "n", "Comic/_작가/김하늘/keep.txt": "k"], in: library)
            let before = try tree(library.appendingPathComponent("Comic/별빛"))

            let moved = try folders.move(library.appendingPathComponent("Comic/별빛"), into: library.appendingPathComponent("Comic/_작가/김하늘"))

            #expect(moved.standardizedFileURL.path == library.appendingPathComponent("Comic/_작가/김하늘/별빛").standardizedFileURL.path)
            #expect(try tree(moved) == before)
            #expect(try names(in: library.appendingPathComponent("Comic")) == ["_작가"])

            // Up to the top of the library.
            let top = try folders.move(moved, into: library)
            #expect(try tree(top) == before)
            #expect(try names(in: library) == ["Comic", "별빛"])
            #expect(try names(in: library.appendingPathComponent("Comic/_작가/김하늘")) == ["keep.txt"])
        }
    }

    @Test("A move replaces nothing: it takes the first free name")
    func moveKeepsBoth() throws {
        try withTemporaryDirectory { root in
            let (library, _) = try library(in: root)
            let folders = LibraryFolders(library: library)
            try write(["Title/1.png": "moved", "Shelf/Title/1.png": "first", "Shelf/Title 2/1.png": "second"], in: library)

            let moved = try folders.move(library.appendingPathComponent("Title"), into: library.appendingPathComponent("Shelf"))

            #expect(moved.lastPathComponent == "Title 3")
            #expect(try tree(library) == [
                "Shelf/Title/1.png": Data("first".utf8), "Shelf/Title 2/1.png": Data("second".utf8), "Shelf/Title 3/1.png": Data("moved".utf8),
            ])
        }
    }

    @Test("Refuses a move that makes no sense or leaves the library, and changes nothing")
    func moveRefusals() throws {
        try withTemporaryDirectory { root in
            let (library, outside) = try library(in: root)
            let folders = LibraryFolders(library: library)
            try write(["Shelf/Title/Inner/1.png": "x", "Shelf/Title 10/1.png": "x", "Other/1.png": "x", ".Hidden/In/1.png": "x", "file.txt": "x"], in: library)
            try FileManager.default.createSymbolicLink(at: library.appendingPathComponent("Linked"), withDestinationURL: outside)
            let before = try tree(library)
            let title = library.appendingPathComponent("Shelf/Title")
            let other = library.appendingPathComponent("Other")

            // Into itself, into a folder inside itself, and where it already is.
            #expect(failure { _ = try folders.move(title, into: title) } == .intoItself)
            #expect(failure { _ = try folders.move(title, into: title.appendingPathComponent("Inner")) } == .intoItself)
            #expect(failure { _ = try folders.move(title, into: library.appendingPathComponent("Shelf")) } == .alreadyThere)
            #expect(failure { _ = try folders.move(other, into: library) } == .alreadyThere)
            // "Title 10" is not inside "Title".
            #expect(failure { _ = try folders.move(title, into: library.appendingPathComponent("Shelf/Title 10")) } == nil)
            _ = try folders.move(library.appendingPathComponent("Shelf/Title 10/Title"), into: library.appendingPathComponent("Shelf"))

            // What is moved must be a folder browsing reaches, and not the library.
            for source in [library, outside, root, library.appendingPathComponent("Linked"), library.appendingPathComponent(".Hidden"),
                           library.appendingPathComponent(".Hidden/In"), library.appendingPathComponent("file.txt"), library.appendingPathComponent("Missing")] {
                #expect(failure { _ = try folders.move(source, into: other) } == .notAFolderOfTheLibrary, "\(source.lastPathComponent)")
            }
            // Where it goes must be the library or a folder browsing reaches.
            for destination in [outside, root, library.appendingPathComponent("Linked"), library.appendingPathComponent(".Hidden"),
                                library.appendingPathComponent("file.txt"), library.appendingPathComponent("Missing")] {
                #expect(failure { _ = try folders.move(title, into: destination) } == .destinationNotAFolder, "\(destination.lastPathComponent)")
            }

            #expect(try tree(library) == before)
            #expect(try tree(outside) == ["keep.txt": Data("outside".utf8)])
        }
    }

    @Test("Moves by either spelling of the library's path and of a Hangul name")
    func moveAcceptsTheAppsSpellings() throws {
        try withTemporaryDirectory { root in
            let (documents, _) = try library(in: root)
            let composed = "감성 서가".precomposedStringWithCanonicalMapping
            let decomposed = composed.decomposedStringWithCanonicalMapping
            for path in ["/" + composed, "/" + decomposed + " 둘", "/Title"] {
                #expect((documents.path + path).withCString { mkdir($0, 0o755) } == 0)
            }
            try write(["Title/1.png": "page"], in: documents)
            var libraries = [documents]
            let otherSpelling = URL(fileURLWithPath: "/private" + documents.path, isDirectory: true)
            if !documents.path.hasPrefix("/private"), FileManager.default.fileExists(atPath: otherSpelling.path) { libraries.append(otherSpelling) }

            for (library, other) in zip(libraries, libraries.reversed()) {
                let folders = LibraryFolders(library: library)
                // Into a shelf stored composed, named decomposed by a path in the other spelling.
                var moved = try folders.move(library.appendingPathComponent("Title"), into: other.appendingPathComponent(decomposed, isDirectory: true))
                #expect(try names(in: documents.appendingPathComponent(composed)) == ["Title"])
                // On into a shelf stored decomposed, named composed, and back to the top.
                moved = try folders.move(moved, into: library.appendingPathComponent(composed + " 둘", isDirectory: true))
                #expect(try names(in: documents.appendingPathComponent(decomposed + " 둘")) == ["Title"])
                moved = try folders.move(moved, into: other)
                #expect(try tree(moved) == ["1.png": Data("page".utf8)])
            }
            #expect(libraries.count == 2 || !documents.path.hasPrefix("/var/"))
        }
    }

    // MARK: Deleting

    @Test("Deletes a folder with everything in it, and nothing else")
    func deletesAFolder() throws {
        try withTemporaryDirectory { root in
            let (library, outside) = try library(in: root)
            let folders = LibraryFolders(library: library)
            try write([
                "Shelf/Gone/1권/1.png": "x", "Shelf/Gone/._1.png": "apple double", "Shelf/Gone/.hidden/deep": "x",
                "Shelf/Gone 2/1.png": "kept", "Shelf/keep.txt": "kept", "Top/1.png": "kept",
            ], in: library)
            // A link inside what is deleted goes; what it points at stays.
            try FileManager.default.createSymbolicLink(at: library.appendingPathComponent("Shelf/Gone/link"), withDestinationURL: outside)

            try folders.delete(library.appendingPathComponent("Shelf/Gone"))

            #expect(try tree(library) == ["Shelf/Gone 2/1.png": Data("kept".utf8), "Shelf/keep.txt": Data("kept".utf8), "Top/1.png": Data("kept".utf8)])
            #expect(try names(in: library) == ["Shelf", "Top"])
            #expect(try tree(outside) == ["keep.txt": Data("outside".utf8)])
        }
    }

    @Test("Refuses to delete what is not a folder inside the library that browsing reaches")
    func deleteRefusals() throws {
        try withTemporaryDirectory { root in
            let (library, outside) = try library(in: root)
            let folders = LibraryFolders(library: library)
            try write(["Shelf/Title/1.png": "x", ".Hidden/In/1.png": "x", "file.txt": "x", ".orihon-import-ABC/content/1.png": "x"], in: library)
            try FileManager.default.createSymbolicLink(at: library.appendingPathComponent("Linked"), withDestinationURL: outside)
            try FileManager.default.createSymbolicLink(at: library.appendingPathComponent("Shelf/LinkedIn"), withDestinationURL: outside)
            let before = try tree(library)

            for target in [library, root, outside, root.appendingPathComponent("Documents/../Outside"),
                           library.appendingPathComponent("Linked"), library.appendingPathComponent("Shelf/LinkedIn"),
                           library.appendingPathComponent("Shelf/../Shelf/Title/../.."), library.appendingPathComponent(".Hidden"),
                           library.appendingPathComponent(".Hidden/In"), library.appendingPathComponent(".orihon-import-ABC"),
                           library.appendingPathComponent("file.txt"), library.appendingPathComponent("Missing"),
                           library.appendingPathComponent("")] {
                #expect(failure { try folders.delete(target) } == .notAFolderOfTheLibrary, "\(target.path)")
            }

            #expect(try tree(library) == before)
            #expect(try tree(outside) == ["keep.txt": Data("outside".utf8)])
        }
    }

    /// What is acted on is the folder at the checked path, not the URL as given. With `L` a link
    /// to a folder beside the library, `Documents/L/../B` is, to the file system, a folder
    /// beside the library; tidied by its spelling alone it would read as `Documents/B`. Either
    /// way nothing outside the library may be touched. From an independent review's probe.
    @Test("A path through a link and \"..\" never reaches outside the library")
    func dotDotThroughALink() throws {
        try withTemporaryDirectory { root in
            let (library, outside) = try library(in: root)
            let folders = LibraryFolders(library: library)
            try write(["B/1.png": "inside", "Other/1.png": "x"], in: library)
            try write(["B/1.png": "beside the library"], in: root)
            try FileManager.default.createSymbolicLink(at: library.appendingPathComponent("L"), withDestinationURL: outside)
            let sly = URL(fileURLWithPath: library.path + "/L/../B", isDirectory: true)
            let besideBefore = try tree(root.appendingPathComponent("B"))

            try? folders.delete(sly)
            _ = try? folders.move(sly, into: library.appendingPathComponent("Other"))
            _ = try? folders.createFolder(named: "New", in: sly)
            _ = try? folders.move(library.appendingPathComponent("Other"), into: sly)

            #expect(try tree(root.appendingPathComponent("B")) == besideBefore)
            #expect(try tree(outside) == ["keep.txt": Data("outside".utf8)])
            #expect(try names(in: root) == ["B", "Documents", "Outside"])
        }
    }

    @Test("A deletion that cannot finish leaves the library, stays hidden, and is finished later")
    func deletionThatCannotFinish() throws {
        try withTemporaryDirectory { root in
            let (library, _) = try library(in: root)
            let folders = LibraryFolders(library: library)
            try write(["Stuck/Inner/1.png": "x", "Kept/1.png": "kept"], in: library)
            // What is inside cannot be removed while its folder may not be written to.
            let inner = library.appendingPathComponent("Stuck/Inner")
            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: inner.path)

            #expect(failure { try folders.delete(library.appendingPathComponent("Stuck")) } == .deletionUnfinished)

            let left = try names(in: library)
            #expect(left.filter { !$0.hasPrefix(".") } == ["Kept"])
            let staging = try #require(left.first { $0.hasPrefix(".orihon-delete-") })
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: library.appendingPathComponent(staging).appendingPathComponent("Inner").path)

            LibraryFolders.removeStaleStaging(in: library)
            #expect(try names(in: library) == ["Kept"])
        }
    }

    @Test("Deletes a folder holding files and folders a Mac marked locked, and one marked locked itself")
    func deletesWhatAMacLocked() throws {
        try withTemporaryDirectory { root in
            let (library, outside) = try library(in: root)
            let folders = LibraryFolders(library: library)
            try write([
                "Shelf/Gone/1권/1.png": "x", "Shelf/Gone/1권/._1.png": "apple double", "Shelf/Gone/2권/1.png": "x",
                "Shelf/Itself/1.png": "x", "Shelf/Kept/1.png": "kept",
            ], in: library)
            // A link inside what is deleted: its own mark is nothing to do with what it points at.
            try FileManager.default.createSymbolicLink(at: library.appendingPathComponent("Shelf/Gone/link"), withDestinationURL: outside)
            // A locked file, a hidden locked file, and a locked folder, which nothing can be removed from.
            for path in ["Shelf/Gone/1권/1.png", "Shelf/Gone/1권/._1.png", "Shelf/Gone/2권", "Shelf/Itself"] {
                try setLockedMark(true, at: library.appendingPathComponent(path))
            }
            // Whatever happens below, so the temporary directory can be removed.
            defer {
                for path in ["Shelf/Gone/1권/1.png", "Shelf/Gone/1권/._1.png", "Shelf/Gone/2권", "Shelf/Itself"] {
                    try? setLockedMark(false, at: library.appendingPathComponent(path))
                }
            }

            try folders.delete(library.appendingPathComponent("Shelf/Gone"))
            try folders.delete(library.appendingPathComponent("Shelf/Itself"))

            #expect(try tree(library) == ["Shelf/Kept/1.png": Data("kept".utf8)])
            #expect(try names(in: library) == ["Shelf"])
            #expect(try tree(outside) == ["keep.txt": Data("outside".utf8)])
        }
    }

    @Test("A deletion cut short over a locked file is finished later")
    func finishesADeletionWithALockedFile() throws {
        try withTemporaryDirectory { root in
            let (library, _) = try library(in: root)
            // As a deletion by the build before 2026-11-27 left it: out of the library, not removed.
            try write([".orihon-delete-OLD/1권/1.png": "x", "Kept/1.png": "kept"], in: library)
            let locked = library.appendingPathComponent(".orihon-delete-OLD/1권/1.png")
            try setLockedMark(true, at: locked)
            defer { try? setLockedMark(false, at: locked) }

            LibraryFolders.removeStaleStaging(in: library)

            #expect(try names(in: library) == ["Kept"])
        }
    }

    @Test("A folder inside a locked shelf is not deleted, and keeps its own mark: the shelf was not what was confirmed")
    func aLockedParentIsLeftAlone() throws {
        try withTemporaryDirectory { root in
            let (library, _) = try library(in: root)
            let folders = LibraryFolders(library: library)
            try write(["Shelf/Book/1.png": "x", "Shelf/Marked/1.png": "x"], in: library)
            let shelf = library.appendingPathComponent("Shelf")
            let marked = library.appendingPathComponent("Shelf/Marked")
            try setLockedMark(true, at: marked)
            try setLockedMark(true, at: shelf)
            defer {
                try? setLockedMark(false, at: shelf)
                try? setLockedMark(false, at: marked)
            }

            #expect(throws: POSIXError.self) { try folders.delete(library.appendingPathComponent("Shelf/Book")) }
            #expect(throws: POSIXError.self) { try folders.delete(marked) }

            #expect(try hasLockedMark(at: shelf))
            // Its mark was cleared to try, and put back when it could not leave.
            #expect(try hasLockedMark(at: marked))
            #expect(try tree(library) == ["Shelf/Book/1.png": Data("x".utf8), "Shelf/Marked/1.png": Data("x".utf8)])
            #expect(try names(in: library) == ["Shelf"])
        }
    }

    @Test("Clearing marks to finish a deletion leaves a file's other hard link as it was")
    func aHardLinkOutsideKeepsItsMark() throws {
        try withTemporaryDirectory { root in
            let (library, outside) = try library(in: root)
            let folders = LibraryFolders(library: library)
            try write(["Gone/own.png": "x"], in: library)
            let kept = outside.appendingPathComponent("keep.txt")
            let shared = library.appendingPathComponent("Gone/shared.txt")
            try FileManager.default.linkItem(at: kept, to: shared)
            // One file of the folder's own is marked, so the first removal fails and marks are
            // cleared; the shared file is marked under both its names.
            try setLockedMark(true, at: library.appendingPathComponent("Gone/own.png"))
            try setLockedMark(true, at: kept)
            defer { try? setLockedMark(false, at: kept) }

            #expect(failure { try folders.delete(library.appendingPathComponent("Gone")) } == .deletionUnfinished)

            #expect(try hasLockedMark(at: kept))
            #expect(try Data(contentsOf: kept) == Data("outside".utf8))
            #expect(try names(in: library).filter { !$0.hasPrefix(".") }.isEmpty)
        }
    }

    @Test("A leftover that is a link is removed as a link; what it points at stays")
    func staleStagingThatIsALink() throws {
        try withTemporaryDirectory { root in
            let (library, outside) = try library(in: root)
            try FileManager.default.createSymbolicLink(at: library.appendingPathComponent(".orihon-delete-LINK"), withDestinationURL: outside)

            LibraryFolders.removeStaleStaging(in: library)

            #expect(try names(in: library).isEmpty)
            #expect(try tree(outside) == ["keep.txt": Data("outside".utf8)])
        }
    }

    /// Foundation's own calls would store a composed Hangul name decomposed, as separate jamo.
    @Test("A new folder is stored under the name exactly as typed")
    func newFolderKeepsItsSpelling() throws {
        try withTemporaryDirectory { root in
            let (library, _) = try library(in: root)
            let folders = LibraryFolders(library: library)
            let composed = "김하늘 작가".precomposedStringWithCanonicalMapping
            let decomposed = "박바다".decomposedStringWithCanonicalMapping
            _ = try folders.createFolder(named: composed, in: library)
            let shelf = try folders.createFolder(named: decomposed, in: library)
            _ = try folders.createFolder(named: composed, in: shelf)

            let top = try names(in: library)
            #expect(top.contains { $0.unicodeScalars.elementsEqual(composed.unicodeScalars) })
            #expect(top.contains { $0.unicodeScalars.elementsEqual(decomposed.unicodeScalars) })
            #expect(try names(in: shelf).first?.unicodeScalars.elementsEqual(composed.unicodeScalars) == true)
        }
    }

    @Test("A moved folder keeps the name it is stored under, however the caller spelled it")
    func moveKeepsTheStoredSpelling() throws {
        try withTemporaryDirectory { root in
            let (library, _) = try library(in: root)
            let composed = "감성".precomposedStringWithCanonicalMapping
            let decomposed = composed.decomposedStringWithCanonicalMapping
            #expect((library.path + "/" + composed).withCString { mkdir($0, 0o755) } == 0)
            try write(["Shelf/keep.txt": "x"], in: library)

            let moved = try LibraryFolders(library: library).move(
                library.appendingPathComponent(decomposed, isDirectory: true), into: library.appendingPathComponent("Shelf"))

            let stored = try names(in: library.appendingPathComponent("Shelf")).filter { $0 != "keep.txt" }
            #expect(stored.count == 1)
            #expect(stored.first?.unicodeScalars.elementsEqual(composed.unicodeScalars) == true)
            #expect(moved.lastPathComponent == composed)

            // A name stored decomposed stays decomposed, moved by its composed spelling, and
            // "Name 2" keeps the spelling too.
            let other = "서가".decomposedStringWithCanonicalMapping
            for folder in ["/" + other, "/Twice", "/Twice/" + other] {
                #expect((library.path + folder).withCString { mkdir($0, 0o755) } == 0)
            }
            let again = try LibraryFolders(library: library).move(
                library.appendingPathComponent(other.precomposedStringWithCanonicalMapping, isDirectory: true),
                into: library.appendingPathComponent("Twice"))
            #expect(again.lastPathComponent == other + " 2")
            let twice = try names(in: library.appendingPathComponent("Twice"))
            #expect(twice.contains { $0.unicodeScalars.elementsEqual((other + " 2").unicodeScalars) })
            #expect(twice.contains { $0.unicodeScalars.elementsEqual(other.unicodeScalars) })
        }
    }

    @Test("A deletion cut short is hidden, and finished later; nothing else hidden is touched")
    func finishesDeletionsCutShort() throws {
        try withTemporaryDirectory { root in
            let (library, _) = try library(in: root)
            try write([
                ".orihon-delete-ABC/Vol 1/1.png": "half gone", ".orihon-delete-DEF/x": "half gone",
                ".orihon-import-123/content/1.png": "the importer's", ".orihon-restore-456/content/1.png": "the vault's",
                ".orihon-deleted/keep": "not ours", "Title/1.png": "kept", ".other": "kept",
            ], in: library)

            LibraryFolders.removeStaleStaging(in: library)

            #expect(try names(in: library) == [".orihon-deleted", ".orihon-import-123", ".orihon-restore-456", ".other", "Title"])
        }
    }

    // MARK: What is remembered by path

    @Test("A book's ID follows its folder to the new path, and no other book's does")
    func rePathedIDs() {
        func moved(_ id: String) -> String? { BookID.rePathed(id, fromFolderAt: "Comic/별빛", to: "Comic/_작가/김하늘/별빛 2") }
        #expect(moved("folder:Comic/별빛") == "folder:Comic/_작가/김하늘/별빛 2")
        #expect(moved("folder:Comic/별빛/1권") == "folder:Comic/_작가/김하늘/별빛 2/1권")
        #expect(moved("folder:Comic/별빛/1권/_컬러") == "folder:Comic/_작가/김하늘/별빛 2/1권/_컬러")
        // In the other spelling of the names on the way.
        #expect(moved("folder:Comic/별빛/1권".decomposedStringWithCanonicalMapping) == "folder:Comic/_작가/김하늘/별빛 2/1권")
        // A sibling whose name only begins the same way, the parent, and a book elsewhere.
        #expect(moved("folder:Comic/별빛 외전") == nil)
        #expect(moved("folder:Comic") == nil)
        #expect(moved("folder:Other/별빛") == nil)
        #expect(BookID.rePathed("folder:Title/Ch 1", fromFolderAt: "Title", to: "Shelf/Title") == "folder:Shelf/Title/Ch 1")
        // The old path given in the other spelling, and a folder whose name begins with a mark.
        #expect(BookID.rePathed("folder:Comic/별빛/1권", fromFolderAt: "Comic/별빛".decomposedStringWithCanonicalMapping, to: "새 곳") == "folder:새 곳/1권")
        #expect(BookID.rePathed("folder:Comic/\u{301}Marked/Ch 1", fromFolderAt: "Comic/\u{301}Marked", to: "Shelf/\u{301}Marked") == "folder:Shelf/\u{301}Marked/Ch 1")
        #expect(BookID.rePathed("folder:Comic/\u{301}Marked", fromFolderAt: "Comic", to: "Top") == "folder:Top/\u{301}Marked")
    }

    @Test("Places and options follow a moved folder, replacing what an older folder left at the new path")
    func settingsFollowAMove() throws {
        let scratch = try ScratchDefaults()
        let store = BookSettingsStore(defaults: scratch.defaults)
        func settings(page: Int) -> BookSettings {
            var settings = BookSettings()
            settings.lastPage = page
            settings.lastOpened = Date(timeIntervalSinceReferenceDate: Double(page))
            return settings
        }
        store.save(settings(page: 3), forBookID: "folder:Comic/별빛")
        store.save(settings(page: 7), forBookID: "folder:Comic/별빛/1권")
        store.save(settings(page: 9), forBookID: "folder:Comic/별빛 외전")
        store.save(settings(page: 11), forBookID: "folder:Other")
        // Left by a folder that used to be where this one is going.
        store.save(settings(page: 99), forBookID: "folder:Shelf/별빛/1권")
        store.save(settings(page: 98), forBookID: "folder:Shelf/별빛/Gone")

        store.moveSettings(fromFolderAt: "Comic/별빛", to: "Shelf/별빛")

        #expect(store.settings(forBookID: "folder:Shelf/별빛") == settings(page: 3))
        #expect(store.settings(forBookID: "folder:Shelf/별빛/1권") == settings(page: 7))
        #expect(store.settings(forBookID: "folder:Shelf/별빛/Gone") == BookSettings())
        #expect(store.settings(forBookID: "folder:Comic/별빛") == BookSettings())
        #expect(store.settings(forBookID: "folder:Comic/별빛/1권") == BookSettings())
        #expect(store.settings(forBookID: "folder:Comic/별빛 외전") == settings(page: 9))
        #expect(store.settings(forBookID: "folder:Other") == settings(page: 11))
        #expect(scratch.keys.count == 4)
    }

    @Test("Favorites follow a moved folder and keep when they were added")
    func favoritesFollowAMove() throws {
        let scratch = try ScratchDefaults()
        let store = FavoritesStore(defaults: scratch.defaults)
        func date(_ seconds: Double) -> Date { Date(timeIntervalSinceReferenceDate: seconds) }
        store.add("folder:Comic/별빛", at: date(10))
        store.add("folder:Other", at: date(20))
        store.add("folder:Comic/별빛/1권", at: date(30))
        store.add("folder:Comic/별빛 외전", at: date(40))
        store.add("folder:Shelf/별빛/1권", at: date(50))

        store.moveFavorites(fromFolderAt: "Comic/별빛", to: "Shelf/별빛")

        #expect(store.entries == [
            FavoriteEntry(bookID: "folder:Shelf/별빛", added: date(10)),
            FavoriteEntry(bookID: "folder:Other", added: date(20)),
            FavoriteEntry(bookID: "folder:Shelf/별빛/1권", added: date(30)),
            FavoriteEntry(bookID: "folder:Comic/별빛 외전", added: date(40)),
        ])
    }
}
