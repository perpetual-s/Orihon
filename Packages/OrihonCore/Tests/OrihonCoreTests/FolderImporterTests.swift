import Foundation
import Testing
@testable import OrihonCore

@Suite("Folder importer")
struct FolderImporterTests {
    /// Every regular file below `root` by its path, hidden ones included, with its bytes; a
    /// folder holding nothing as its path with a trailing slash.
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

    /// A library folder and, beside it, somewhere else to pick from.
    private func places(in root: URL) throws -> (library: URL, elsewhere: URL) {
        let library = root.appendingPathComponent("Documents", isDirectory: true)
        let elsewhere = root.appendingPathComponent("Other App", isDirectory: true)
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        return (library, elsewhere)
    }

    private func write(_ files: [String: String], in folder: URL) throws {
        for (path, text) in files {
            let url = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
    }

    @Test("Copies what the library would list, byte for byte, and leaves the source as it was")
    func copiesTheVisibleTree() throws {
        try withTemporaryDirectory { root in
            let (library, elsewhere) = try places(in: root)
            let source = elsewhere.appendingPathComponent("별빛 시리즈", isDirectory: true)
            try write([
                "1권/001.png": "page one", "1권/002.png": "page two", "2권/_컬러/1.webp": "colour",
                "notes.txt": "not a page", ".DS_Store": "finder", "1권/.hidden.png": "hidden", "__MACOSX/1권/x": "junk",
            ], in: source)
            try FileManager.default.createDirectory(at: source.appendingPathComponent("Empty"), withIntermediateDirectories: false)
            try FileManager.default.createSymbolicLink(at: source.appendingPathComponent("Link"), withDestinationURL: elsewhere)
            try FileManager.default.createSymbolicLink(
                at: source.appendingPathComponent("1권/link.png"), withDestinationURL: source.appendingPathComponent("notes.txt"))
            let before = try tree(source)
            var reported: [FolderImporter.Progress] = []

            let imported = try FolderImporter().importFolder(at: source, into: library, library: library) { reported.append($0) }

            #expect(imported.standardizedFileURL.path == library.appendingPathComponent("별빛 시리즈").standardizedFileURL.path)
            #expect(try tree(imported) == [
                "1권/001.png": Data("page one".utf8), "1권/002.png": Data("page two".utf8), "2권/_컬러/1.webp": Data("colour".utf8),
                "notes.txt": Data("not a page".utf8), "Empty/": Data(),
            ])
            // Nothing else in the library, the staging folder included.
            #expect(try names(in: library) == ["별빛 시리즈"])
            #expect(try tree(source) == before)
            #expect(reported.map(\.completedFiles) == [0, 1, 2, 3, 4])
            #expect(reported.allSatisfy { $0.totalFiles == 4 })
        }
    }

    /// Foundation's own copy stores a composed Hangul name decomposed, as separate jamo. The
    /// names are the owner's: each folder and file keeps exactly the spelling it had.
    @Test("Every folder and file is stored under the name exactly as it was, composed or decomposed")
    func keepsEveryNamesSpelling() throws {
        try withTemporaryDirectory { root in
            let (library, elsewhere) = try places(in: root)
            let composed = "별빛 시리즈".precomposedStringWithCanonicalMapping
            let decomposed = "외전".decomposedStringWithCanonicalMapping
            // Made with the exact bytes, so each name is stored in the spelling given.
            func make(_ path: String, file: Bool = false) {
                let full = elsewhere.path + "/" + path
                if file {
                    #expect(full.withCString { creat($0, 0o644) } >= 0)
                } else {
                    #expect(full.withCString { mkdir($0, 0o755) } == 0)
                }
            }
            make(composed)
            make(composed + "/" + composed + " 1권")
            make(composed + "/" + composed + " 1권/" + composed + " 001.png", file: true)
            make(composed + "/" + decomposed)
            make(composed + "/" + decomposed + "/" + decomposed + ".png", file: true)
            let source = URL(fileURLWithPath: elsewhere.path + "/" + composed, isDirectory: true)

            let imported = try FolderImporter().importFolder(at: source, into: library, library: library)

            func stored(_ folder: String) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder).sorted() }
            func same(_ a: [String], _ b: [String]) -> Bool {
                a.count == b.count && zip(a, b).allSatisfy { $0.unicodeScalars.elementsEqual($1.unicodeScalars) }
            }
            #expect(same(try stored(library.path), [composed]))
            let top = library.path + "/" + composed
            #expect(same(try stored(top), [composed + " 1권", decomposed].sorted()))
            #expect(same(try stored(top + "/" + composed + " 1권"), [composed + " 001.png"]))
            #expect(same(try stored(top + "/" + decomposed), [decomposed + ".png"]))
            #expect(imported.lastPathComponent == composed)
        }
    }

    @Test("A copied file keeps its contents, date and permissions")
    func keepsAFilesAttributes() throws {
        try withTemporaryDirectory { root in
            let (library, elsewhere) = try places(in: root)
            let source = elsewhere.appendingPathComponent("Title", isDirectory: true)
            try write(["1.png": "page one"], in: source)
            let page = source.appendingPathComponent("1.png")
            let then = Date(timeIntervalSince1970: 1_000_000_000)
            try FileManager.default.setAttributes([.modificationDate: then, .posixPermissions: 0o640], ofItemAtPath: page.path)

            let imported = try FolderImporter().importFolder(at: source, into: library, library: library)

            let attributes = try FileManager.default.attributesOfItem(atPath: imported.appendingPathComponent("1.png").path)
            #expect(attributes[.modificationDate] as? Date == then)
            #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o640)
            #expect(try Data(contentsOf: imported.appendingPathComponent("1.png")) == Data("page one".utf8))
            // The original is as it was.
            #expect(try FileManager.default.attributesOfItem(atPath: page.path)[.modificationDate] as? Date == then)
        }
    }

    @Test("A copy does not carry the mark a Mac sets with Locked, which would keep it from being deleted")
    func copiesWithoutTheLockedMark() throws {
        try withTemporaryDirectory { root in
            let (library, elsewhere) = try places(in: root)
            let source = elsewhere.appendingPathComponent("Book", isDirectory: true)
            try write(["1.png": "one", "2.png": "two"], in: source)
            let locked = source.appendingPathComponent("1.png")
            try setLockedMark(true, at: locked)
            defer { try? setLockedMark(false, at: locked) }

            let imported = try FolderImporter().importFolder(at: source, into: library, library: library)

            #expect(try tree(imported) == ["1.png": Data("one".utf8), "2.png": Data("two".utf8)])
            #expect(try !hasLockedMark(at: imported.appendingPathComponent("1.png")))
            // The source is only read: its mark stays.
            #expect(try hasLockedMark(at: locked))
            // So what was imported can be deleted again.
            try LibraryFolders(library: library).delete(imported)
            #expect(try names(in: library).isEmpty)
        }
    }

    @Test("Takes the first free name and replaces nothing")
    func picksAFreeName() throws {
        try withTemporaryDirectory { root in
            let (library, elsewhere) = try places(in: root)
            let source = elsewhere.appendingPathComponent("Title", isDirectory: true)
            try write(["1.png": "new"], in: source)
            try write(["Title/1.png": "first", "Title 2/1.png": "second"], in: library)

            let imported = try FolderImporter().importFolder(at: source, into: library, library: library)

            #expect(imported.lastPathComponent == "Title 3")
            #expect(try tree(library) == [
                "Title/1.png": Data("first".utf8), "Title 2/1.png": Data("second".utf8), "Title 3/1.png": Data("new".utf8),
            ])
        }
    }

    @Test("Imports into a shelf, staging at the top of the library")
    func importsIntoAShelf() throws {
        try withTemporaryDirectory { root in
            let (library, elsewhere) = try places(in: root)
            let source = elsewhere.appendingPathComponent("Title", isDirectory: true)
            try write(["1.png": "page"], in: source)
            let shelf = library.appendingPathComponent("Comic/_작가", isDirectory: true)
            try FileManager.default.createDirectory(at: shelf, withIntermediateDirectories: true)
            var stagedAtTheTop = false

            let imported = try FolderImporter().importFolder(at: source, into: shelf, library: library) { _ in
                let top = (try? FileManager.default.contentsOfDirectory(atPath: library.path)) ?? []
                let inShelf = (try? FileManager.default.contentsOfDirectory(atPath: shelf.path)) ?? ["?"]
                stagedAtTheTop = top.contains { $0.hasPrefix(".orihon-import-") } && inShelf.isEmpty
            }

            #expect(stagedAtTheTop)
            #expect(imported.standardizedFileURL.path == shelf.appendingPathComponent("Title").standardizedFileURL.path)
            #expect(try names(in: library) == ["Comic"])
            #expect(try tree(library) == ["Comic/_작가/Title/1.png": Data("page".utf8)])
        }
    }

    @Test("A copy that fails part way leaves the library as it was")
    func failureLeavesNothing() throws {
        try withTemporaryDirectory { root in
            let (library, elsewhere) = try places(in: root)
            let source = elsewhere.appendingPathComponent("Title", isDirectory: true)
            try write(["a.png": "one", "b.png": "two", "c.png": "three"], in: source)
            let unreadable = source.appendingPathComponent("b.png")
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: unreadable.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: unreadable.path) }
            try write(["Kept/1.png": "kept"], in: library)
            var copied = 0

            #expect(throws: (any Error).self) {
                try FolderImporter().importFolder(at: source, into: library, library: library) { copied = $0.completedFiles }
            }

            // It got as far as the file it could not read, and nothing of that stays.
            #expect(copied == 1)
            #expect(try names(in: library) == ["Kept"])
            #expect(try tree(library) == ["Kept/1.png": Data("kept".utf8)])
        }
    }

    @Test("A cancelled import leaves the library as it was")
    func cancellationLeavesNothing() async throws {
        try await withTemporaryDirectory { root in
            let (library, elsewhere) = try places(in: root)
            let source = elsewhere.appendingPathComponent("Title", isDirectory: true)
            try write(["a.png": "one", "b.png": "two", "c.png": "three"], in: source)

            let task = Task {
                try FolderImporter().importFolder(at: source, into: library, library: library) { progress in
                    if progress.completedFiles == 1 { withUnsafeCurrentTask { $0?.cancel() } }
                }
            }
            await #expect(throws: CancellationError.self) { try await task.value }
            #expect(try names(in: library).isEmpty)
        }
    }

    @Test("Refuses what it cannot import, and says which")
    func refusals() throws {
        try withTemporaryDirectory { root in
            let (library, elsewhere) = try places(in: root)
            let importer = FolderImporter()
            func failure(_ source: URL, into destination: URL? = nil) -> FolderImporter.Failure? {
                do {
                    _ = try importer.importFolder(at: source, into: destination ?? library, library: library)
                    return nil
                } catch {
                    return error as? FolderImporter.Failure
                }
            }

            // Not a folder, not there, or a name the library would not list.
            try write(["file.png": "x", ".Hidden/1.png": "x", "__MACOSX/1.png": "x", "Good/1.png": "x"], in: elsewhere)
            #expect(failure(elsewhere.appendingPathComponent("file.png")) == .sourceNotAFolder)
            #expect(failure(elsewhere.appendingPathComponent("Missing")) == .sourceNotAFolder)
            #expect(failure(elsewhere.appendingPathComponent(".Hidden")) == .sourceNotAFolder)
            #expect(failure(elsewhere.appendingPathComponent("__MACOSX")) == .sourceNotAFolder)
            #expect(failure(elsewhere.appendingPathComponent("Good"), into: library.appendingPathComponent("Missing")) == .destinationNotAFolder)

            // The library itself, a folder in it, and a folder holding it.
            try write(["Shelf/Title/1.png": "x"], in: library)
            #expect(failure(library) == .overlapsLibrary)
            #expect(failure(library.appendingPathComponent("Shelf/Title")) == .overlapsLibrary)
            #expect(failure(root) == .overlapsLibrary)

            // Nothing the library would list.
            try write(["Only Hidden/.DS_Store": "x", "Only Hidden/Sub/.x": "x"], in: elsewhere)
            try FileManager.default.createDirectory(at: elsewhere.appendingPathComponent("Bare"), withIntermediateDirectories: false)
            #expect(failure(elsewhere.appendingPathComponent("Only Hidden")) == .nothingToImport)
            #expect(failure(elsewhere.appendingPathComponent("Bare")) == .nothingToImport)

            // A page still in iCloud, anywhere below: the book would come in with a page missing.
            try write(["Cloud/1.png": "here", "Cloud/Ch 2/.2.png.icloud": "placeholder"], in: elsewhere)
            #expect(failure(elsewhere.appendingPathComponent("Cloud")) == .notDownloaded)

            // Nested without end.
            let deep = (0...FolderImporter.depthLimit).map { "d\($0)" }.joined(separator: "/")
            try write(["Deep/\(deep)/1.png": "x"], in: elsewhere)
            #expect(failure(elsewhere.appendingPathComponent("Deep")) == .tooDeep)
            let allowed = (1..<FolderImporter.depthLimit).map { "d\($0)" }.joined(separator: "/")
            try write(["Allowed/\(allowed)/1.png": "x"], in: elsewhere)
            #expect(failure(elsewhere.appendingPathComponent("Allowed")) == nil)

            // Nothing of any refusal stays, and what was there is untouched.
            #expect(try names(in: library) == ["Allowed", "Shelf"])
        }
    }

    @Test("Imports only into the library or a folder that browsing it reaches")
    func destinationMustBeAFolderOfTheLibrary() throws {
        try withTemporaryDirectory { root in
            let (library, elsewhere) = try places(in: root)
            let source = elsewhere.appendingPathComponent("Title", isDirectory: true)
            try write(["1.png": "page"], in: source)
            let outside = root.appendingPathComponent("Outside", isDirectory: true)
            try write(["Outside/Inner/keep.txt": "x", "Documents/Shelf/Deep/keep.txt": "x", "Documents/.Hidden/keep.txt": "x"], in: root)
            // A shelf replaced by a link to a folder beside the library, and a link on the way.
            try FileManager.default.createSymbolicLink(at: library.appendingPathComponent("Linked"), withDestinationURL: outside)
            func refused(into destination: URL) -> Bool {
                do {
                    _ = try FolderImporter().importFolder(at: source, into: destination, library: library)
                    return false
                } catch {
                    return error as? FolderImporter.Failure == .destinationNotAFolder
                }
            }

            #expect(refused(into: library.appendingPathComponent("Linked")))
            #expect(refused(into: library.appendingPathComponent("Linked/Inner")))
            #expect(refused(into: library.appendingPathComponent(".Hidden")))
            #expect(refused(into: library.appendingPathComponent("Missing")))
            #expect(refused(into: outside))
            #expect(refused(into: root))
            #expect(try tree(outside) == ["Inner/keep.txt": Data("x".utf8)])
            #expect(try names(in: library) == [".Hidden", "Linked", "Shelf"])

            // The library itself and a real folder two levels down are fine.
            _ = try FolderImporter().importFolder(at: source, into: library, library: library)
            _ = try FolderImporter().importFolder(at: source, into: library.appendingPathComponent("Shelf/Deep"), library: library)
            #expect(try names(in: library) == [".Hidden", "Linked", "Shelf", "Title"])
            #expect(try names(in: library.appendingPathComponent("Shelf/Deep")) == ["Title", "keep.txt"])
        }
    }

    /// The check that keeps a copy out of a link must not refuse a real shelf. On a phone the
    /// library is reached as `/var/...` while a listing hands shelves back as `/private/var/...`,
    /// and a Hangul name may be stored composed or decomposed while a URL spells it the other
    /// way. The temporary directory on a Mac has the same two spellings. From an independent
    /// review's probe, which found every one of these accepted.
    @Test("Accepts shelves as the app spells them: either spelling of the library's path and of a Hangul name")
    func acceptsDestinationsAsTheAppSpellsThem() throws {
        try withTemporaryDirectory { root in
            let (documents, elsewhere) = try places(in: root)
            let source = elsewhere.appendingPathComponent("Title", isDirectory: true)
            try write(["1.png": "page"], in: source)
            let composed = "감성 서가".precomposedStringWithCanonicalMapping
            let decomposed = composed.decomposedStringWithCanonicalMapping
            #expect(!composed.unicodeScalars.elementsEqual(decomposed.unicodeScalars))
            // Made with the exact bytes, so each name is stored in the spelling given.
            for path in ["/Comic", "/Comic/" + composed, "/Comic/" + composed + "/Inner", "/" + decomposed, "/" + decomposed + "/Inner"] {
                #expect((documents.path + path).withCString { mkdir($0, 0o755) } == 0)
            }

            var libraries = [documents]
            let otherSpelling = URL(fileURLWithPath: "/private" + documents.path, isDirectory: true)
            if !documents.path.hasPrefix("/private"), FileManager.default.fileExists(atPath: otherSpelling.path) {
                libraries.append(otherSpelling)
            }
            var accepted = 0
            for library in libraries {
                // Each shelf's URL from its parent's listing, as browsing the library makes them.
                func browse(_ names: [String]) throws -> URL {
                    var url = library
                    for name in names {
                        let listed = try #require(try LibraryScanner().folderListing(of: url).subfolders.first { $0.name == name })
                        url = try #require(LibraryScanner().entry(forFolder: listed.url)).url
                    }
                    return url
                }
                let destinations = [
                    library,
                    try browse(["Comic"]),
                    try browse(["Comic", composed]),
                    try browse(["Comic", composed, "Inner"]),
                    try browse([decomposed]),
                    try browse([decomposed, "Inner"]),
                    // As a shelf opened from Favorites is spelled: the library plus a saved path,
                    // here in the other spelling from the one on disk.
                    library.appendingPathComponent("Comic/" + decomposed, isDirectory: true),
                    library.appendingPathComponent(composed, isDirectory: true),
                ]
                for destination in destinations {
                    let imported = try FolderImporter().importFolder(at: source, into: destination, library: library)
                    #expect(try tree(imported) == ["1.png": Data("page".utf8)])
                    try FileManager.default.removeItem(at: imported)
                    accepted += 1
                }
            }
            #expect(accepted == libraries.count * 8)
            // On a Mac both spellings of the path are there to try; say so if this ran with one.
            #expect(libraries.count == 2 || !documents.path.hasPrefix("/var/"))

            // The two spellings crossed: the library named one way and the shelf the other, as
            // when one URL was resolved and the other was not.
            for (library, other) in zip(libraries, libraries.reversed()) where libraries.count == 2 {
                for path in ["", "Comic", "Comic/" + composed + "/Inner", decomposed] {
                    let destination = path.isEmpty ? other : other.appendingPathComponent(path, isDirectory: true)
                    let imported = try FolderImporter().importFolder(at: source, into: destination, library: library)
                    #expect(try tree(imported) == ["1.png": Data("page".utf8)])
                    try FileManager.default.removeItem(at: imported)
                }
            }
        }
    }

    @Test("A shelf swapped for a link while the copy runs does not receive it")
    func destinationIsCheckedAgainBeforeTheMove() throws {
        try withTemporaryDirectory { root in
            let (library, elsewhere) = try places(in: root)
            let source = elsewhere.appendingPathComponent("Title", isDirectory: true)
            try write(["a.png": "one", "b.png": "two"], in: source)
            let shelf = library.appendingPathComponent("Shelf", isDirectory: true)
            let outside = root.appendingPathComponent("Outside", isDirectory: true)
            try FileManager.default.createDirectory(at: shelf, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)

            #expect(throws: FolderImporter.Failure.destinationNotAFolder) {
                try FolderImporter().importFolder(at: source, into: shelf, library: library) { progress in
                    // After the first file: the shelf goes and a link stands in its place.
                    guard progress.completedFiles == 1 else { return }
                    try? FileManager.default.removeItem(at: shelf)
                    try? FileManager.default.createSymbolicLink(at: shelf, withDestinationURL: outside)
                }
            }

            #expect(try names(in: outside).isEmpty)
            #expect(try names(in: library) == ["Shelf"])
        }
    }

    @Test("A placeholder for a hidden file is no reason to refuse, and a picked link is not a folder")
    func hiddenPlaceholderAndPickedLink() throws {
        try withTemporaryDirectory { root in
            let (library, elsewhere) = try places(in: root)
            let source = elsewhere.appendingPathComponent("Title", isDirectory: true)
            try write(["1.png": "page", "..DS_Store.icloud": "placeholder", "Sub/.._hidden.png.icloud": "placeholder"], in: source)

            let imported = try FolderImporter().importFolder(at: source, into: library, library: library)
            #expect(try tree(imported) == ["1.png": Data("page".utf8), "Sub/": Data()])

            // A link to a folder would come in under the link's name, holding something else.
            let link = elsewhere.appendingPathComponent("Alias", isDirectory: true)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
            #expect(throws: FolderImporter.Failure.sourceNotAFolder) {
                try FolderImporter().importFolder(at: link, into: library, library: library)
            }
            #expect(try names(in: library) == ["Title"])
        }
    }

    @Test("Staging left by an interrupted import is removed, and nothing else")
    func removesStaleStaging() throws {
        try withTemporaryDirectory { root in
            let (library, _) = try places(in: root)
            try write([
                ".orihon-import-ABC/content/Title/1.png": "half", ".orihon-import-DEF/x": "half",
                ".orihon-restore-123/content/1.png": "the vault's", "Title/1.png": "kept", ".other": "kept",
            ], in: library)

            FolderImporter.removeStaleStaging(in: library)

            #expect(try names(in: library) == [".orihon-restore-123", ".other", "Title"])
        }
    }
}
