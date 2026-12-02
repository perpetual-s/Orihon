import Foundation
import Testing
@testable import OrihonCore

@Suite("Comic file importer")
struct ComicFileImporterTests {
    private func cbz(_ entries: [TestZip.Entry]) -> Data {
        TestZip(entries).data()
    }

    @Test("A CBZ is unpacked with its folders, the single wrapping folder dropped, and the file left as it was")
    func unpacksACBZ() throws {
        try withTemporaryDirectory { root in
            let (library, elsewhere) = try importPlaces(in: root)
            let page = noise(ZipArchive.chunkSize + 99)
            let data = cbz([
                .folder("Title"),
                TestZip.Entry(name: "Title/001.jpg", data: page),
                .file("Title/002.png", "two", method: 0),
                .file("Title/ComicInfo.xml", "<ComicInfo/>"),
                .file("Title/Extras/003.webp", "three"),
                .folder("Title/Empty"),
            ])
            let source = elsewhere.appendingPathComponent("Title.cbz")
            try data.write(to: source)
            var reported: [ComicFileImporter.Progress] = []

            let imported = try ComicFileImporter().importFile(at: source, into: library, library: library) { reported.append($0) }

            #expect(imported.lastPathComponent == "Title")
            #expect(try fileTree(imported) == [
                "001.jpg": page, "002.png": Data("two".utf8), "ComicInfo.xml": Data("<ComicInfo/>".utf8),
                "Extras/003.webp": Data("three".utf8), "Empty/": Data(),
            ])
            #expect(try storedNames(in: library) == ["Title"])
            #expect(try Data(contentsOf: source) == data)
            #expect(reported.map(\.completedFiles) == [0, 1, 2, 3, 4])
            #expect(reported.allSatisfy { $0.totalFiles == 4 })
        }
    }

    @Test("Two top folders are kept as a shelf; loose pages beside a folder keep it too")
    func keepsSeveralTopFolders() throws {
        try withTemporaryDirectory { root in
            let shelf = try importComicFile(cbz([.file("Vol 1/1.jpg", "a"), .file("Vol 2/1.jpg", "b")]), named: "Series.zip", in: root)
            #expect(try fileTree(shelf) == ["Vol 1/1.jpg": Data("a".utf8), "Vol 2/1.jpg": Data("b".utf8)])
            let mixed = try importComicFile(cbz([.file("cover.jpg", "c"), .file("Ch 1/1.jpg", "a")]), named: "Mixed.cbz", in: root)
            #expect(try fileTree(mixed) == ["cover.jpg": Data("c".utf8), "Ch 1/1.jpg": Data("a".utf8)])
            // A file at the top named like the folder is not wrapped by it.
            let named = try importComicFile(cbz([.file("Title", "x"), .file("Title/1.jpg", "a"), .file("Other/1.jpg", "b")]), named: "Named.cbz", in: root)
            #expect(try fileTree(named) == ["Title": Data("x".utf8), "Other/1.jpg": Data("b".utf8)])
        }
    }

    @Test("Leaves out hidden names, __MACOSX, links and special files, and anything that would climb out")
    func leavesOutWhatTheLibraryWouldNotList() throws {
        try withTemporaryDirectory { root in
            var fifo = TestZip.Entry(name: "Book/pipe.jpg", data: Data(), method: 0)
            fifo.unixMode = 0o010644
            let imported = try importComicFile(cbz([
                .file("Book/001.jpg", "one"),
                .file("Book/.hidden.jpg", "hidden"),
                .file("Book/.Folder/002.jpg", "hidden folder"),
                .file("__MACOSX/Book/._001.jpg", "resource fork"),
                .file("Book/__MACOSX/x.jpg", "junk"),
                .link("Book/link.jpg", to: "../../../etc/passwd"),
                fifo,
                .file("../escape.jpg", "out"),
                .file("Book/../../escape2.jpg", "out"),
                .file("/etc/absolute.jpg", "out"),
                .file("C:/Windows/drive.jpg", "out"),
                .file("Book\\Back\\slashes.jpg", "windows"),
                .file("Book/./dot/./003.jpg", "dot"),
                .file("Book//double//004.jpg", "double"),
            ]), named: "Book.cbz", in: root)

            #expect(try fileTree(imported) == [
                "001.jpg": Data("one".utf8), "Back/slashes.jpg": Data("windows".utf8),
                "dot/003.jpg": Data("dot".utf8), "double/004.jpg": Data("double".utf8),
            ])
            // Nothing landed beside the library or above it.
            #expect(try storedNames(in: root).sorted() == ["Documents", "Other App"])
            #expect(try storedNames(in: root.appendingPathComponent("Documents")) == ["Book"])
        }
    }

    @Test("A combining mark after a slash does not join the slash to a name")
    func combiningMarksBesideSlashes() throws {
        try withTemporaryDirectory { root in
            // Swift joins "/" and a mark after it into one Character; cut by scalar, the slash
            // still divides the path.
            let mark = "\u{301}"
            let imported = try importComicFile(cbz([
                .file("Book/" + mark + "chapter/1.jpg", "one"),
                .file("Book/" + mark + "../escape.jpg", "a name, not a climb"),
                .file("Book/../" + mark + "/up.jpg", "climbs"),
            ]), named: "Book.cbz", in: root)
            let names = try storedNames(in: imported)
            #expect(names.count == 2)
            #expect(names.contains { $0.unicodeScalars.elementsEqual((mark + "chapter").unicodeScalars) })
            #expect(names.contains { $0.unicodeScalars.elementsEqual((mark + "..").unicodeScalars) })
            #expect(try storedNames(in: root).sorted() == ["Documents", "Other App"])
        }
    }

    /// Foundation stores a composed Hangul name decomposed. The names are the archive's: each is
    /// stored exactly as spelled, composed or decomposed.
    @Test("Every name is stored exactly as the archive spells it, composed or decomposed")
    func keepsEveryNamesSpelling() throws {
        try withTemporaryDirectory { root in
            let composed = "별빛 시리즈".precomposedStringWithCanonicalMapping
            let decomposed = "외전".decomposedStringWithCanonicalMapping
            #expect(!decomposed.unicodeScalars.elementsEqual(decomposed.precomposedStringWithCanonicalMapping.unicodeScalars))
            let (library, elsewhere) = try importPlaces(in: root)
            // Written with the name's own bytes, so the file is stored composed, as on a phone.
            let sourcePath = elsewhere.path + "/" + composed + ".cbz"
            let output = try StagedFile(creatingAtPath: sourcePath)
            try output.write(cbz([
                .file(composed + " 1권/" + composed + " 001.jpg", "a"),
                .file(decomposed + "/" + decomposed + ".jpg", "b"),
            ]))
            try output.close()
            let imported = try ComicFileImporter().importFile(at: URL(fileURLWithPath: sourcePath), into: library, library: library)

            func same(_ a: [String], _ b: [String]) -> Bool {
                a.count == b.count && zip(a, b).allSatisfy { $0.unicodeScalars.elementsEqual($1.unicodeScalars) }
            }
            #expect(same(try storedNames(in: library), [composed]))
            #expect(same(try storedNames(in: imported), [composed + " 1권", decomposed].sorted()))
            #expect(same(try storedNames(in: imported.appendingPathComponent(composed + " 1권")), [composed + " 001.jpg"]))
            #expect(same(try FileManager.default.contentsOfDirectory(atPath: imported.path + "/" + decomposed), [decomposed + ".jpg"]))
        }
    }

    @Test("Names an archive holds twice, or in both spellings, unpack once; a file where a folder is needed is passed over")
    func duplicates() throws {
        try withTemporaryDirectory { root in
            let composed = "표지.jpg".precomposedStringWithCanonicalMapping
            let imported = try importComicFile(cbz([
                .file("Book/1.jpg", "first"),
                .file("Book/1.jpg", "second"),
                .file("Book/" + composed, "composed"),
                .file("Book/" + composed.decomposedStringWithCanonicalMapping, "decomposed"),
                .file("Book/sub", "a file"),
                .file("Book/sub/2.jpg", "under the file"),
            ]), named: "Book.cbz", in: root)
            #expect(try fileTree(imported) == ["1.jpg": Data("first".utf8), composed: Data("composed".utf8), "sub": Data("a file".utf8)])
        }
    }

    @Test("Folders nested tens of thousands deep are laid out in time proportional to their names, and fail cleanly")
    func veryDeepPaths() throws {
        // 30,000 levels in one name of Hangul: laid out by a tree of names. The first version
        // composed and kept every ever longer path, and on this was still at it after 20 s with
        // 2.9 GB in memory (measured on a Mac, 2026-11-28).
        let deep = String(repeating: "가/", count: 30_000) + "001.jpg"
        let start = Date()
        let layout = try ArchiveLayout([ArchiveLayout.Item(path: deep, isFolder: false), ArchiveLayout.Item(path: "b/002.jpg", isFolder: false)])
        #expect(layout.files.count == 2)
        #expect(Array(layout.folders.prefix(3)) == ["가", "가/가", "가/가/가"])
        #expect(Date().timeIntervalSince(start) < 2)
        // A path longer than the system takes is the file system's error, with nothing left.
        try withTemporaryDirectory { (root: URL) throws in
            #expect(throws: POSIXError.self) {
                try importComicFile(cbz([.file(String(repeating: "folder/", count: 600) + "1.jpg", "deep")]), named: "Deep.cbz", in: root)
            }
            #expect(try storedNames(in: root.appendingPathComponent("Documents")).isEmpty)
        }
    }

    @Test("A name taken in the library gets the first free one; nothing is replaced")
    func picksAFreeName() throws {
        try withTemporaryDirectory { root in
            let (library, _) = try importPlaces(in: root)
            try makeTree(["Title/1.jpg", "Title 2/1.jpg"], in: library, contents: Data("kept".utf8))
            let imported = try importComicFile(cbz([.file("1.jpg", "new")]), named: "Title.cbz", in: root)
            #expect(imported.lastPathComponent == "Title 3")
            #expect(try fileTree(library) == [
                "Title/1.jpg": Data("kept".utf8), "Title 2/1.jpg": Data("kept".utf8), "Title 3/1.jpg": Data("new".utf8),
            ])
        }
    }

    @Test("Imports into a shelf, staging at the top of the library")
    func importsIntoAShelf() throws {
        try withTemporaryDirectory { root in
            let (library, _) = try importPlaces(in: root)
            let shelf = library.appendingPathComponent("Comic/_작가", isDirectory: true)
            try FileManager.default.createDirectory(at: shelf, withIntermediateDirectories: true)
            var stagedAtTheTop = false
            let imported = try importComicFile(cbz([.file("1.jpg", "a"), .file("2.jpg", "b")]), named: "Title.cbz", in: root, into: shelf) { _ in
                let top = (try? FileManager.default.contentsOfDirectory(atPath: library.path)) ?? []
                stagedAtTheTop = stagedAtTheTop || top.contains { $0.hasPrefix(".orihon-import-") }
            }
            #expect(stagedAtTheTop)
            #expect(imported.standardizedFileURL.path == shelf.appendingPathComponent("Title").standardizedFileURL.path)
            #expect(try fileTree(library) == ["Comic/_작가/Title/1.jpg": Data("a".utf8), "Comic/_작가/Title/2.jpg": Data("b".utf8)])
        }
    }

    @Test("Imports only into a folder browsing the library reaches, checked before and again before the move")
    func destinationIsChecked() throws {
        try withTemporaryDirectory { root in
            let (library, elsewhere) = try importPlaces(in: root)
            let source = elsewhere.appendingPathComponent("Title.cbz")
            try cbz([.file("1.jpg", "a"), .file("2.jpg", "b")]).write(to: source)
            let outside = root.appendingPathComponent("Outside", isDirectory: true)
            try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(at: library.appendingPathComponent("Linked"), withDestinationURL: outside)
            for destination in [library.appendingPathComponent("Linked"), library.appendingPathComponent("Missing"), outside, root] {
                #expect(throws: ComicFileImporter.Failure.destinationNotAFolder) {
                    try ComicFileImporter().importFile(at: source, into: destination, library: library)
                }
            }

            // A shelf that goes, or is swapped for a link, while the pages are written.
            let shelf = library.appendingPathComponent("Shelf", isDirectory: true)
            for swap in [false, true] {
                try FileManager.default.createDirectory(at: shelf, withIntermediateDirectories: true)
                #expect(throws: ComicFileImporter.Failure.destinationNotAFolder) {
                    try ComicFileImporter().importFile(at: source, into: shelf, library: library) { progress in
                        guard progress.completedFiles == 1 else { return }
                        try? FileManager.default.removeItem(at: shelf)
                        if swap { try? FileManager.default.createSymbolicLink(at: shelf, withDestinationURL: outside) }
                    }
                }
                try? FileManager.default.removeItem(at: shelf)
            }
            #expect(try storedNames(in: outside).isEmpty)
            #expect(try storedNames(in: library) == ["Linked"])
        }
    }

    @Test("A cancelled import leaves the library as it was")
    func cancellationLeavesNothing() async throws {
        try await withTemporaryDirectory { root in
            let (library, elsewhere) = try importPlaces(in: root)
            let source = elsewhere.appendingPathComponent("Title.cbz")
            try cbz([.file("1.jpg", "a"), .file("2.jpg", "b"), .file("3.jpg", "c")]).write(to: source)
            let task = Task {
                try ComicFileImporter().importFile(at: source, into: library, library: library) { progress in
                    if progress.completedFiles == 1 { withUnsafeCurrentTask { $0?.cancel() } }
                }
            }
            await #expect(throws: CancellationError.self) { try await task.value }
            #expect(try storedNames(in: library).isEmpty)

            // Inside one large entry too, between its chunks, stored or deflated.
            try cbz([
                TestZip.Entry(name: "1.jpg", data: noise(ZipArchive.chunkSize * 8)),
                TestZip.Entry(name: "2.jpg", data: noise(ZipArchive.chunkSize * 8), method: 0),
            ]).write(to: source)
            for index in 0..<2 {
                let target = root.path + "/partial-\(index)"
                let inside = Task {
                    let archive = try ZipArchive(file: ReadOnlyFile(path: source.path))
                    withUnsafeCurrentTask { $0?.cancel() }
                    try archive.extract(archive.entries[index], to: try StagedFile(creatingAtPath: target))
                }
                await #expect(throws: CancellationError.self) { try await inside.value }
                #expect(try Data(contentsOf: URL(fileURLWithPath: target)).count < ZipArchive.chunkSize * 2)
            }
        }
    }

    @Test("What stops an import, each with its reason and nothing left behind")
    func refusals() throws {
        try withTemporaryDirectory { root in
            let good = TestZip.Entry(name: "001.jpg", data: noise(4000))
            func with(_ change: (inout TestZip.Entry) -> Void) -> Data {
                var entry = good
                change(&entry)
                return cbz([.file("000.jpg", "first"), entry])
            }
            #expect(comicFileFailure(with { $0.crc = 1 }, in: root) == .damaged)
            #expect(comicFileFailure(with { $0.uncompressedSize = 3999 }, in: root) == .damaged)
            #expect(comicFileFailure(with { $0.uncompressedSize = 4001 }, in: root) == .damaged)
            #expect(comicFileFailure(with { $0.flags |= 1 }, in: root) == .passwordProtected)
            #expect(comicFileFailure(with { $0.method = 12; $0.payload = Data("x".utf8) }, in: root) == .unsupportedCompression)
            let whole = cbz([good])
            #expect(comicFileFailure(whole.prefix(whole.count - 30), in: root) == .damaged)
            #expect(comicFileFailure(whole.prefix(60), in: root) == .damaged)
            var absurd = TestZip([good])
            absurd.zip64End = true
            absurd.declaredCount = 4_000_000_000
            #expect(comicFileFailure(absurd.data(), in: root) == .damaged)

            // Nothing the library shows as a page; nothing at all.
            #expect(comicFileFailure(cbz([.file("notes.txt", "words"), .file(".hidden.jpg", "x")]), in: root) == .nothingToImport)
            #expect(comicFileFailure(cbz([]), in: root) == .nothingToImport)

            // Not a comic file, or one of the formats recognised but not read.
            #expect(comicFileFailure(Data("just some text".utf8), named: "notes.cbz", in: root) == .notAComicFile)
            #expect(comicFileFailure(Data(), named: "empty.cbz", in: root) == .notAComicFile)
            #expect(comicFileFailure(Data([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00]) + noise(100), named: "Book.cbr", in: root) == .unreadFormat(.rar))
            #expect(comicFileFailure(Data([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00]) + noise(100), named: "Book.cbz", in: root) == .unreadFormat(.rar))
            #expect(comicFileFailure(Data([0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]) + noise(100), named: "Book.cb7", in: root) == .unreadFormat(.sevenZip))
        }
    }

    @Test("The kind is told from the content, whatever the extension says")
    func kindByContent() throws {
        try withTemporaryDirectory { root in
            let zipNamedPDF = try importComicFile(cbz([.file("1.jpg", "a")]), named: "Really a zip.pdf", in: root)
            #expect(try fileTree(zipNamedPDF) == ["1.jpg": Data("a".utf8)])
            let jpeg = encode(makeQuadrantImage(width: 16, height: 8), as: .jpeg)
            let pdf = TestPDF([TestPDF.jpegPage(jpeg, pixelWidth: 16, pixelHeight: 8, width: 16, height: 8)]).data()
            let pdfNamedCBZ = try importComicFile(pdf, named: "Really a pdf.cbz", in: root)
            #expect(try fileTree(pdfNamedCBZ) == ["001.jpg": jpeg])
            // A PDF header a little way in, as readers allow.
            let late = try importComicFile(Data(repeating: 0x20, count: 100) + pdf, named: "Late.pdf", in: root)
            #expect(try storedNames(in: late) == ["001.jpg"])
        }
        #expect(ComicFileKind.detect(Array("PK\u{3}\u{4}".utf8)) == .zip)
        #expect(ComicFileKind.detect(Array("PK\u{5}\u{6}".utf8)) == .zip)
        #expect(ComicFileKind.detect(Array(repeating: 0x20, count: 1100) + Array("%PDF-".utf8)) == nil)
        #expect(ComicFileKind.detect([]) == nil)
    }

    @Test("The folder takes the file's name without a comic file's extension; a picked file must be a visible, real file")
    func naming() throws {
        #expect(ComicFileImporter.folderName(forFileNamed: "Title.cbz") == "Title")
        #expect(ComicFileImporter.folderName(forFileNamed: "Title.CBZ") == "Title")
        #expect(ComicFileImporter.folderName(forFileNamed: "Title.v2.epub") == "Title.v2")
        #expect(ComicFileImporter.folderName(forFileNamed: "Vol. 1") == "Vol. 1")
        #expect(ComicFileImporter.folderName(forFileNamed: "Vol. 1.pdf") == "Vol. 1")
        #expect(ComicFileImporter.folderName(forFileNamed: ".cbz") == ".cbz")
        try withTemporaryDirectory { root in
            let (library, elsewhere) = try importPlaces(in: root)
            let data = cbz([.file("1.jpg", "a")])
            try data.write(to: elsewhere.appendingPathComponent(".Hidden.cbz"))
            try data.write(to: elsewhere.appendingPathComponent(".cbz"))
            try data.write(to: elsewhere.appendingPathComponent("Real.cbz"))
            try FileManager.default.createSymbolicLink(at: elsewhere.appendingPathComponent("Alias.cbz"), withDestinationURL: elsewhere.appendingPathComponent("Real.cbz"))
            try FileManager.default.createDirectory(at: elsewhere.appendingPathComponent("Folder.cbz"), withIntermediateDirectories: true)
            for name in [".Hidden.cbz", ".cbz", "Alias.cbz", "Folder.cbz", "Missing.cbz"] {
                #expect(throws: ComicFileImporter.Failure.sourceNotAFile, "\(name)") {
                    try ComicFileImporter().importFile(at: elsewhere.appendingPathComponent(name), into: library, library: library)
                }
            }
            #expect(try storedNames(in: library).isEmpty)
        }
    }

    @Test("Pages are numbered to at least three digits and as many as the count needs")
    func pageNames() {
        #expect(PageFileNames.name(ofPage: 1, of: 12, fileExtension: "jpg") == "001.jpg")
        #expect(PageFileNames.name(ofPage: 12, of: 12, fileExtension: "png") == "012.png")
        #expect(PageFileNames.name(ofPage: 999, of: 999, fileExtension: "jpg") == "999.jpg")
        #expect(PageFileNames.name(ofPage: 7, of: 1000, fileExtension: "jpg") == "0007.jpg")
        #expect(PageFileNames.name(ofPage: 12345, of: 12345, fileExtension: "webp") == "12345.webp")
        // So the library's order by name is the page order.
        let names = (1...1200).map { PageFileNames.name(ofPage: $0, of: 1200, fileExtension: "jpg") }
        #expect(names.sorted() == names)
    }

    @Test("A name too long to store is shortened, keeping its extension, by what the file system counts")
    func shortensLongNames() throws {
        // APFS counts UTF-16 units: 251 syllables and ".jpg" fit, though they are 757 bytes.
        let fits = String(repeating: "나", count: 251) + ".jpg"
        #expect(fits.utf8.count > 255)
        #expect(ArchiveLayout.shortened(fits) == fits)
        let long = String(repeating: "가", count: 300) + ".jpg"
        let short = try #require(ArchiveLayout.shortened(long))
        #expect(short.utf16.count == 255)
        #expect(short == String(repeating: "가", count: 251) + ".jpg")
        // One character of a letter and 400 combining marks is cut between its scalars, never
        // to nothing.
        let oneCharacter = "e" + String(repeating: "\u{301}", count: 400) + ".jpg"
        #expect(oneCharacter.count == 5)
        let cut = try #require(ArchiveLayout.shortened(oneCharacter))
        #expect(cut.utf16.count <= 255 && cut.unicodeScalars.first == "e" && cut.hasSuffix(".jpg"))
        #expect(ArchiveLayout.shortened("short.jpg") == "short.jpg")

        try withTemporaryDirectory { root in
            let imported = try importComicFile(cbz([.file("Book/" + long, "one"), .file("Book/" + fits, "two")]), named: "Book.cbz", in: root)
            let names = try storedNames(in: imported)
            #expect(names.count == 2)
            #expect(names.allSatisfy { $0.utf16.count <= 255 && $0.hasSuffix(".jpg") })
            // The name that fits is stored whole, as spelled.
            #expect(names.contains { $0.unicodeScalars.elementsEqual(fits.unicodeScalars) })
        }
    }

    @Test("What the file system refuses in a name is made something it stores, so a wrong guess never fails an import")
    func storesWhatTheFileSystemWouldRefuse() throws {
        // More than 31 combining marks in a row, a noncharacter, an unassigned code point.
        let marks = "e" + String(repeating: "\u{301}", count: 400) + ".jpg"
        #expect(ArchiveLayout.storable(marks).unicodeScalars.count == 1 + 31 + 4)
        #expect(ArchiveLayout.storable("a\u{FFFF}b\u{378}.jpg") == "a\u{FFFD}b\u{FFFD}.jpg")
        // Only the character with too many marks changes; composed Hangul beside it stays so.
        let mixed = ArchiveLayout.storable("가나" + marks)
        #expect(mixed.unicodeScalars.prefix(2).elementsEqual("가나".unicodeScalars))
        #expect(mixed.unicodeScalars.count == 2 + 1 + 31 + 4)
        // Names the file system takes come back exactly as they were, composed Hangul included.
        for name in ["별빛 1권.jpg", "e\u{301}.jpg", "漫画.png", "😀.jpg"] {
            #expect(ArchiveLayout.storable(name).unicodeScalars.elementsEqual(name.unicodeScalars))
        }
        try withTemporaryDirectory { root in
            // Bytes that the guess reads as GB 18030 and as U+FFFF.
            var guessed = TestZip.Entry(rawName: Array("Book/".utf8) + [0x84, 0x31, 0xA4, 0x39, 0x2E, 0x6A, 0x70, 0x67], data: Data("guessed".utf8))
            guessed.method = 8
            let imported = try importComicFile(cbz([
                .file("Book/" + marks, "marks"), .file("Book/odd\u{FFFE}.jpg", "noncharacter"), guessed,
            ]), named: "Book.cbz", in: root)
            let names = try storedNames(in: imported)
            #expect(names.count == 3)
            #expect(names.contains("\u{FFFD}.jpg"))
            #expect(names.contains("odd\u{FFFD}.jpg"))
        }
    }

    @Test("Staging left by an interrupted file import is removed by the folder importer's clean-up")
    func staleStagingIsShared() throws {
        try withTemporaryDirectory { root in
            let (library, _) = try importPlaces(in: root)
            try makeTree([".orihon-import-ABC/content/001.jpg", "Title/1.jpg"], in: library)
            FolderImporter.removeStaleStaging(in: library)
            #expect(try storedNames(in: library) == ["Title"])
        }
    }
}
