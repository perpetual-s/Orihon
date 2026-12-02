import Foundation
import Testing
@testable import OrihonCore

@Suite("Folder import: comic files inside the folder")
struct FolderImportComicFilesTests {
    /// A CBZ of `pages` page images, each holding its own name.
    private func cbz(_ pages: [String]) -> Data {
        TestZip(pages.map { .file($0, "page " + $0) }).data()
    }

    private func write(_ files: [String: Data], in folder: URL) throws {
        for (path, data) in files {
            let url = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
    }

    private func importFolder(
        _ source: URL, into library: URL, converting: Bool = true, progress: ((FolderImporter.Progress) -> Void)? = nil
    ) throws -> FolderImporter.Imported {
        try FolderImporter().importFolder(
            at: source, into: library, library: library, convertingComicFilesWith: converting ? ComicFileImporter() : nil,
            progress: progress)
    }

    @Test("A series kept as a folder of comic files arrives as a shelf of books")
    func convertsComicFiles() throws {
        try withTemporaryDirectory { root in
            let (library, elsewhere) = try importPlaces(in: root)
            let source = elsewhere.appendingPathComponent("별빛 시리즈", isDirectory: true)
            try write([
                "1권.cbz": cbz(["001.jpg", "002.jpg"]),
                "2권.CBZ": cbz(["a.png"]),
                "외전/3권.zip": cbz(["x/1.jpg", "x/2.jpg"]),
                "notes.txt": Data("n".utf8),
            ], in: source)
            let before = try fileTree(source)

            let imported = try importFolder(source, into: library)

            #expect(imported.unconvertedFiles.isEmpty)
            #expect(try fileTree(imported.folder) == [
                "1권/001.jpg": Data("page 001.jpg".utf8), "1권/002.jpg": Data("page 002.jpg".utf8),
                "2권/a.png": Data("page a.png".utf8),
                // The archive's single wrapping folder is dropped, as for one picked by itself.
                "외전/3권/1.jpg": Data("page x/1.jpg".utf8), "외전/3권/2.jpg": Data("page x/2.jpg".utf8),
                "notes.txt": Data("n".utf8),
            ])
            // The library shows them as books, which a copied archive is not: two books and a
            // shelf holding the third.
            let shelf = try #require(LibraryScanner().entry(forFolder: imported.folder))
            #expect(shelf.kind == .shelf(itemCount: 3))
            #expect(LibraryScanner().entry(forFolder: imported.folder.appendingPathComponent("1권"))?.kind == .book(pageCount: 2))
            // The source is only read, and nothing is left behind.
            #expect(try fileTree(source) == before)
            #expect(try storedNames(in: library) == ["별빛 시리즈"])
        }
    }

    @Test("Without a converter a folder is copied file for file, as it always was")
    func copiesWithoutAConverter() throws {
        try withTemporaryDirectory { root in
            let (library, elsewhere) = try importPlaces(in: root)
            let source = elsewhere.appendingPathComponent("Series", isDirectory: true)
            let archive = cbz(["001.jpg"])
            try write(["Vol 1.cbz": archive, "page.jpg": Data("p".utf8)], in: source)

            let imported = try importFolder(source, into: library, converting: false)
            let plain = try FolderImporter().importFolder(at: source, into: library, library: library)

            #expect(imported.unconvertedFiles.isEmpty)
            #expect(try fileTree(imported.folder) == ["Vol 1.cbz": archive, "page.jpg": Data("p".utf8)])
            #expect(try fileTree(plain) == ["Vol 1.cbz": archive, "page.jpg": Data("p".utf8)])
        }
    }

    @Test("A comic file's folder takes a name nothing beside it has")
    func namesDoNotCollide() throws {
        try withTemporaryDirectory { root in
            let (library, elsewhere) = try importPlaces(in: root)
            let source = elsewhere.appendingPathComponent("Series", isDirectory: true)
            try write([
                "Vol 1/own.jpg": Data("folder".utf8),
                "Vol 1.cbz": cbz(["c.jpg"]),
                "Vol 1.zip": cbz(["z.jpg"]),
                // Sorts before the folder "vol 2" below, and on a disk that ignores letter case
                // would take its name.
                "Vol 2.cbz": cbz(["v.jpg"]),
                "vol 2/own.jpg": Data("lower".utf8),
                // A file with no extension holds the name too.
                "Vol 3": Data("plain file".utf8),
                "Vol 3.cbz": cbz(["t.jpg"]),
            ], in: source)

            let imported = try importFolder(source, into: library)

            #expect(imported.unconvertedFiles.isEmpty)
            #expect(try fileTree(imported.folder) == [
                "Vol 1/own.jpg": Data("folder".utf8),
                "Vol 1 2/c.jpg": Data("page c.jpg".utf8),
                "Vol 1 3/z.jpg": Data("page z.jpg".utf8),
                "Vol 2 2/v.jpg": Data("page v.jpg".utf8),
                "vol 2/own.jpg": Data("lower".utf8),
                "Vol 3": Data("plain file".utf8),
                "Vol 3 2/t.jpg": Data("page t.jpg".utf8),
            ])
        }
    }

    @Test("A comic file that cannot be turned into pages is copied as it is, and reported")
    func unconvertedFilesAreCopiedAndReported() throws {
        try withTemporaryDirectory { root in
            let (library, elsewhere) = try importPlaces(in: root)
            let source = elsewhere.appendingPathComponent("Series", isDirectory: true)
            let good = cbz(["001.jpg"])
            var truncated = cbz(["001.jpg", "002.jpg"])
            truncated.removeLast(30)
            // Its directory is whole and its second page's bytes are not what the directory says:
            // found only while it is being written, after the first page is.
            var spoiled = TestZip([.file("001.jpg", "one"), TestZip.Entry(name: "002.jpg", data: noise(5000), method: 0)])
            spoiled.entries[1].crc = 1
            let rar = Data("Rar!\u{1A}\u{07}\u{01}\u{00}".utf8) + Data(count: 64)
            let noPages = TestZip([.file("fonts/a.ttf", "font")]).data()
            let notAZip = Data("just text".utf8)
            try write([
                "1 good.cbz": good, "2 truncated.cbz": truncated, "3 spoiled.cbz": spoiled.data(), "4 old.cbr": rar,
                "5 fonts.zip": noPages, "6 words.pdf": notAZip, "sub/7 more.cb7": notAZip,
            ], in: source)

            let imported = try importFolder(source, into: library)

            #expect(imported.unconvertedFiles.sorted() == [
                "2 truncated.cbz", "3 spoiled.cbz", "4 old.cbr", "5 fonts.zip", "6 words.pdf", "sub/7 more.cb7",
            ])
            // Each of them is there as the file it was, and nothing half written is.
            #expect(try fileTree(imported.folder) == [
                "1 good/001.jpg": Data("page 001.jpg".utf8),
                "2 truncated.cbz": truncated, "3 spoiled.cbz": spoiled.data(), "4 old.cbr": rar,
                "5 fonts.zip": noPages, "6 words.pdf": notAZip, "sub/7 more.cb7": notAZip,
            ])
        }
    }

    @Test("What a file is, is told from its content: a CBR that is a ZIP becomes a book")
    func contentDecides() throws {
        try withTemporaryDirectory { root in
            let (library, elsewhere) = try importPlaces(in: root)
            let source = elsewhere.appendingPathComponent("Series", isDirectory: true)
            try write(["Vol 1.cbr": cbz(["001.jpg"]), "page.zipper": cbz(["x.jpg"])], in: source)

            let imported = try importFolder(source, into: library)

            #expect(imported.unconvertedFiles.isEmpty)
            let tree = try fileTree(imported.folder)
            #expect(tree["Vol 1/001.jpg"] == Data("page 001.jpg".utf8))
            // A name that is not a comic file's is not opened to look.
            #expect(tree["page.zipper"] != nil)
        }
    }

    @Test("A PDF inside the folder becomes a book of its pages")
    func convertsAPDF() throws {
        try withTemporaryDirectory { root in
            let (library, elsewhere) = try importPlaces(in: root)
            let source = elsewhere.appendingPathComponent("Series", isDirectory: true)
            let page = TestPDF.Page(mediaBox: (width: 60, height: 90), content: "0 0 1 rg 10 10 30 40 re f")
            try write(["Vol 1.pdf": TestPDF([page, page, page]).data()], in: source)

            let imported = try importFolder(source, into: library)

            #expect(imported.unconvertedFiles.isEmpty)
            #expect(try storedNames(in: imported.folder.appendingPathComponent("Vol 1")) == ["001.jpg", "002.jpg", "003.jpg"])
        }
    }

    @Test("Progress counts a comic file as one file until it is opened, and as its pages after")
    func progressGrowsWithPages() throws {
        try withTemporaryDirectory { root in
            let (library, elsewhere) = try importPlaces(in: root)
            let source = elsewhere.appendingPathComponent("Series", isDirectory: true)
            try write(["a.jpg": Data("a".utf8), "b.cbz": cbz(["1.jpg", "2.jpg", "3.jpg"]), "c.jpg": Data("c".utf8)], in: source)
            var reported: [FolderImporter.Progress] = []

            _ = try importFolder(source, into: library) { reported.append($0) }

            #expect(reported.first == FolderImporter.Progress(completedFiles: 0, totalFiles: 3))
            #expect(reported.last == FolderImporter.Progress(completedFiles: 5, totalFiles: 5))
            #expect(reported.map(\.completedFiles) == Array(0...5))
            #expect(reported.allSatisfy { $0.completedFiles <= $0.totalFiles })
        }
    }

    @Test("A cancelled import leaves nothing, in the middle of a comic file too")
    func cancellationLeavesNothing() async throws {
        try await withTemporaryDirectory { root in
            let (library, elsewhere) = try importPlaces(in: root)
            let source = elsewhere.appendingPathComponent("Series", isDirectory: true)
            try write(["Vol 1.cbz": cbz((1...40).map { "\($0).jpg" })], in: source)
            let task = Task.detached {
                try FolderImporter().importFolder(
                    at: source, into: library, library: library, convertingComicFilesWith: ComicFileImporter()
                ) { progress in
                    // Once the archive's pages have begun.
                    if progress.completedFiles == 5 { withUnsafeCurrentTask { $0?.cancel() } }
                }
            }
            await #expect(throws: CancellationError.self) { try await task.value }
            #expect(try storedNames(in: library).isEmpty)
        }
    }

    @Test("Names that a disk ignoring case treats as one are not both taken: full case folding, not lowercasing")
    func namesFoldAsACaseInsensitiveDiskDoes() throws {
        try withTemporaryDirectory { root in
            let (library, elsewhere) = try importPlaces(in: root)
            let source = elsewhere.appendingPathComponent("Series", isDirectory: true)
            // "ß" folds to "ss" and the ligature "ﬁ" to "fi". Lowercasing kept each pair apart,
            // and a disk that ignores case then stopped the import with "file exists".
            try write([
                "STRASSE/own.jpg": Data("folder".utf8),
                "Straße.cbz": cbz(["s.jpg"]),
                "file/own.jpg": Data("folder".utf8),
                "ﬁle.cbz": cbz(["f.jpg"]),
            ], in: source)

            let imported = try importFolder(source, into: library)

            #expect(imported.unconvertedFiles.isEmpty)
            #expect(try fileTree(imported.folder) == [
                "STRASSE/own.jpg": Data("folder".utf8),
                "Straße 2/s.jpg": Data("page s.jpg".utf8),
                "file/own.jpg": Data("folder".utf8),
                "ﬁle 2/f.jpg": Data("page f.jpg".utf8),
            ])
        }
    }

    @Test("A comic file whose folder the library would not list is copied as the file it is")
    func aNameTheLibraryHidesIsNotMadeAFolder() throws {
        try withTemporaryDirectory { root in
            let (library, elsewhere) = try importPlaces(in: root)
            let source = elsewhere.appendingPathComponent("Series", isDirectory: true)
            let archive = cbz(["001.jpg"])
            try write(["__MACOSX.cbz": archive, "page.jpg": Data("p".utf8)], in: source)

            let imported = try importFolder(source, into: library)

            // Made a folder, its pages would lie in "__MACOSX", which nothing shows or counts.
            #expect(imported.unconvertedFiles == ["__MACOSX.cbz"])
            #expect(try fileTree(imported.folder) == ["__MACOSX.cbz": archive, "page.jpg": Data("p".utf8)])
        }
    }

    @Test("An archive whose names are too long for where it is unpacked stops only itself")
    func aNameTooLongLeavesTheFileUnconverted() throws {
        try withTemporaryDirectory { root in
            let (library, elsewhere) = try importPlaces(in: root)
            let source = elsewhere.appendingPathComponent("Series", isDirectory: true)
            // Thirty folders of forty letters: longer than any path the system takes. A second
            // book at the top keeps the first folder from being dropped as a mere wrapper.
            let deep = Array(repeating: String(repeating: "n", count: 40), count: 30).joined(separator: "/")
            let long = cbz(["top/001.jpg", deep + "/001.jpg"])
            try write(["good.cbz": cbz(["001.jpg"]), "long.cbz": long], in: source)

            let imported = try importFolder(source, into: library)

            #expect(imported.unconvertedFiles == ["long.cbz"])
            // Picked by itself it says why it cannot be imported; here the rest still arrives,
            // and nothing of its half-made folder does.
            #expect(try fileTree(imported.folder) == ["good/001.jpg": Data("page 001.jpg".utf8), "long.cbz": long])
        }
    }

    @Test("A name taken for a folder that was not made after all is free for the next file")
    func aFailedConversionGivesItsNameBack() throws {
        try withTemporaryDirectory { root in
            let (library, elsewhere) = try importPlaces(in: root)
            let source = elsewhere.appendingPathComponent("Series", isDirectory: true)
            var spoiled = TestZip([.file("001.jpg", "one"), TestZip.Entry(name: "002.jpg", data: noise(5000), method: 0)])
            spoiled.entries[1].crc = 1
            try write(["A.cbz": spoiled.data(), "A.zip": cbz(["z.jpg"])], in: source)

            let imported = try importFolder(source, into: library)

            #expect(imported.unconvertedFiles == ["A.cbz"])
            #expect(try fileTree(imported.folder) == ["A.cbz": spoiled.data(), "A/z.jpg": Data("page z.jpg".utf8)])
        }
    }

    @Test("The count still ends at its total when a comic file fails while its pages are written")
    func progressEndsAtItsTotalAfterAFailedConversion() throws {
        try withTemporaryDirectory { root in
            let (library, elsewhere) = try importPlaces(in: root)
            let source = elsewhere.appendingPathComponent("Series", isDirectory: true)
            var spoiled = TestZip([.file("001.jpg", "one"), TestZip.Entry(name: "002.jpg", data: noise(5000), method: 0)])
            spoiled.entries[1].crc = 1
            try write(["a.jpg": Data("a".utf8), "b.cbz": spoiled.data(), "c.jpg": Data("c".utf8)], in: source)
            var reported: [FolderImporter.Progress] = []

            _ = try importFolder(source, into: library) { reported.append($0) }

            // It was counted as two pages while it was open, and is one file again once copied.
            #expect(reported.contains { $0.totalFiles == 4 })
            #expect(reported.last == FolderImporter.Progress(completedFiles: 3, totalFiles: 3))
            #expect(reported.allSatisfy { $0.completedFiles <= $0.totalFiles })
        }
    }

    /// Every file below `path` by its path below it, with its size, read with the system's own
    /// calls and the names' own bytes: Foundation cannot reach a name this test is about.
    private func storedFiles(below path: String, prefix: String = "") -> [String: Int] {
        var found: [String: Int] = [:]
        guard let directory = opendir(path) else { return found }
        defer { closedir(directory) }
        while let entry = readdir(directory) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) { String(cString: $0) }
            }
            if name == "." || name == ".." { continue }
            var status = stat()
            guard lstat(path + "/" + name, &status) == 0 else { continue }
            if status.st_mode & S_IFMT == S_IFDIR {
                found.merge(storedFiles(below: path + "/" + name, prefix: prefix + name + "/")) { first, _ in first }
            } else {
                found[prefix + name] = Int(status.st_size)
            }
        }
        return found
    }

    @Test("Nothing of a comic file that failed half written reaches the library, under a name Foundation cannot address either")
    func aFailedConversionUnderALongHangulNameLeavesNoFolder() throws {
        try withTemporaryDirectory { root in
            let (library, elsewhere) = try importPlaces(in: root)
            let source = elsewhere.appendingPathComponent("Series", isDirectory: true)
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            // 86 syllables: one name the disk takes as it is, and 258 units once Foundation
            // spells it decomposed, which is past what a name may be. Asked whether the folder
            // begun under that name existed, Foundation said no; its removal was skipped and
            // the half-written book was placed beside the copied file.
            let name = String(repeating: "각", count: 86)
            var spoiled = TestZip([.file("001.jpg", "one"), TestZip.Entry(name: "002.jpg", data: noise(5000), method: 0)])
            spoiled.entries[1].crc = 1
            let archive = spoiled.data()
            let file = fopen(source.path + "/" + name + ".cbz", "wb")
            try #require(file != nil)
            #expect(archive.withUnsafeBytes { fwrite($0.baseAddress, 1, $0.count, file) } == archive.count)
            fclose(file)
            #expect(!FileManager.default.fileExists(atPath: source.path + "/" + name + ".cbz"), "the test needs a name Foundation cannot address")

            let imported = try importFolder(source, into: library)

            #expect(imported.unconvertedFiles == [name + ".cbz"])
            #expect(storedFiles(below: imported.folder.path) == [name + ".cbz": archive.count])
            #expect(try storedNames(in: library) == ["Series"])
        }
    }
}
