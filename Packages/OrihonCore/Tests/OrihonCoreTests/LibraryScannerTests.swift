import Foundation
import Testing
@testable import OrihonCore

@Suite("Library scanner")
struct LibraryScannerTests {
    let scanner = LibraryScanner()

    @Test("Pages are in natural order: 2 before 10")
    func pagesInNaturalOrder() throws {
        try withTemporaryDirectory { root in
            try makeTree(["Book/10.webp", "Book/2.webp", "Book/1.webp", "Book/11.png", "Book/3.JPG"], in: root)
            let pages = try scanner.pageURLs(inBook: root.appendingPathComponent("Book"))
            #expect(pages.map(\.lastPathComponent) == ["1.webp", "2.webp", "3.JPG", "10.webp", "11.png"])
        }
    }

    @Test("Entries are subfolders in natural order")
    func entriesInNaturalOrder() throws {
        try withTemporaryDirectory { root in
            try makeTree(["Vol 10/1.png", "Vol 2/1.png", "Vol 1/1.png"], in: root)
            #expect(try scanner.entries(in: root).map(\.name) == ["Vol 1", "Vol 2", "Vol 10"])
        }
    }

    @Test("Natural order is the same whatever order the names arrive in")
    func naturalOrderIsDeterministic() {
        let names = ["e\u{301}.png", "\u{e9}.png", "１.png", "1.png", "01.png", "a.png", "A.png", "a  b.png", "a b.png"]
        let expected = names.sorted(by: naturallyPrecedes)
        for _ in 0..<50 {
            #expect(names.shuffled().sorted(by: naturallyPrecedes) == expected)
        }
        #expect(naturallyPrecedes("2.webp", "10.webp"))
        #expect(!naturallyPrecedes("10.webp", "2.webp"))
        #expect(!naturallyPrecedes("same.png", "same.png"))
    }

    @Test("Hidden entries and __MACOSX are ignored")
    func hiddenEntriesIgnored() throws {
        try withTemporaryDirectory { root in
            try makeTree([
                ".hidden/1.png", "__MACOSX/1.png", ".DS_Store",
                "Book/1.png", "Book/.2.png", "Book/._1.png",
                "Shelf/Vol 1/1.png", "Shelf/__MACOSX/", "Shelf/.git/",
            ], in: root)
            let entries = try scanner.entries(in: root)
            #expect(entries.map(\.name) == ["Book", "Shelf"])
            #expect(entries.map(\.kind) == [.book(pageCount: 1), .shelf(itemCount: 1)])
            #expect(try scanner.pageURLs(inBook: root.appendingPathComponent("Book")).map(\.lastPathComponent) == ["1.png"])
        }
    }

    @Test("A folder whose images are all it has to read is a book; anything else is a shelf")
    func bookOrShelf() throws {
        try withTemporaryDirectory { root in
            try makeTree([
                "Book/1.png", "Book/2.png",
                "Mixed/1.png", "Mixed/Extras/1.png",
                "PagesAndEmptyFolder/1.png", "PagesAndEmptyFolder/Extras/",
                "PagesAndNotes/1.png", "PagesAndNotes/Notes/readme.txt",
                "Series/Vol 1/1.png", "Series/Vol 2/1.png",
                "Empty/",
                "Notes/readme.txt",
                "Fake/cover.png/",
            ], in: root)
            let kinds = Dictionary(uniqueKeysWithValues: try scanner.entries(in: root).map { ($0.name, $0.kind) })
            #expect(kinds == [
                "Book": .book(pageCount: 2),
                // Its own pages and the Extras book: a shelf of two, or Extras could never be opened.
                "Mixed": .shelf(itemCount: 2),
                // Subfolders with nothing to read do not turn a book into a shelf.
                "PagesAndEmptyFolder": .book(pageCount: 1),
                "PagesAndNotes": .book(pageCount: 1),
                "Series": .shelf(itemCount: 2),
                "Empty": .shelf(itemCount: 0),
                "Notes": .shelf(itemCount: 0),
                "Fake": .shelf(itemCount: 1),
            ])
        }
    }

    @Test("Browsing into a folder with pages and subfolders shows its own pages first, then the subfolders")
    func ownPagesComeFirst() throws {
        try withTemporaryDirectory { root in
            try makeTree([
                "Manga/002.png", "Manga/001.png",
                "Manga/_컬러/001.png",
                "Manga/Extras/a.png", "Manga/Extras/b.png",
            ], in: root)
            let manga = root.appendingPathComponent("Manga")

            let shelf = try #require(try scanner.entries(in: root).first)
            #expect(shelf.kind == .shelf(itemCount: 3))
            #expect(!shelf.isOwnPages)
            #expect(relativePath(shelf.coverURL, in: root) == "Manga/001.png")

            let inside = try scanner.entries(in: manga)
            #expect(inside.map(\.name) == ["Manga", "_컬러", "Extras"])
            #expect(inside.map(\.isOwnPages) == [true, false, false])
            #expect(inside.map(\.kind) == [.book(pageCount: 2), .book(pageCount: 1), .book(pageCount: 2)])
            #expect(relativePath(inside[0].url, in: root) == "Manga")
            #expect(relativePath(inside[0].coverURL, in: root) == "Manga/001.png")
            // The own-pages book reads exactly the pages lying in the folder, not the subfolders'.
            #expect(try scanner.pageURLs(inBook: inside[0].url).map(\.lastPathComponent) == ["001.png", "002.png"])
        }
    }

    @Test("The book with a folder's own ID is the book itself, or a shelf's own pages as browsing into it shows them")
    func ownPagesBook() throws {
        try withTemporaryDirectory { root in
            try makeTree(["Manga/002.png", "Manga/001.png", "Manga/_컬러/001.png", "Series/Vol 1/1.png", "Book/1.png"], in: root)
            let manga = root.appendingPathComponent("Manga")
            let shelf = try #require(scanner.entry(forFolder: manga))
            #expect(shelf.kind == .shelf(itemCount: 2))
            #expect(shelf.ownPagesBook == (try scanner.folderListing(of: manga).ownPagesEntry))
            #expect(shelf.ownPagesBook?.kind == .book(pageCount: 2))
            let book = try #require(scanner.entry(forFolder: root.appendingPathComponent("Book")))
            #expect(book.ownPagesBook == book)
            // A shelf with no pages of its own holds no book under its own ID.
            #expect(scanner.entry(forFolder: root.appendingPathComponent("Series"))?.ownPagesBook == nil)
        }
    }

    @Test("Image extensions match case-insensitively; other files are not pages")
    func imageExtensions() throws {
        try withTemporaryDirectory { root in
            let images = ["a.PNG", "b.JpEg", "c.WebP", "d.heic", "e.avif", "f.gif", "g.HEIF", "h.jpg"]
            try makeTree((images + ["notes.txt", "noextension", "page.png.txt"]).map { "Book/\($0)" }, in: root)
            let pages = try scanner.pageURLs(inBook: root.appendingPathComponent("Book"))
            #expect(pages.map(\.lastPathComponent) == images)
            #expect(LibraryScanner.imageExtensions == ["webp", "png", "jpg", "jpeg", "avif", "heic", "heif", "gif"])
        }
    }

    @Test("Pages lying directly in the listed folder are one book, listed first")
    func looseImagesAreTheListedFoldersOwnBook() throws {
        try withTemporaryDirectory { root in
            try makeTree(["cover.png", "page.png", "Book/1.png"], in: root)
            let entries = try scanner.entries(in: root)
            #expect(entries.map(\.name) == [root.lastPathComponent, "Book"])
            #expect(entries.map(\.isOwnPages) == [true, false])
            #expect(entries[0].kind == .book(pageCount: 2))
        }
    }

    @Test("A folder with only pages lists just its own book")
    func aPlainBookListsOnlyItself() throws {
        try withTemporaryDirectory { root in
            try makeTree(["1.png", "2.png"], in: root)
            let entries = try scanner.entries(in: root)
            #expect(entries.count == 1)
            #expect(entries[0].isOwnPages)
            #expect(entries[0].kind == .book(pageCount: 2))
        }
    }

    @Test("A book's cover is its first page in natural order")
    func bookCover() throws {
        try withTemporaryDirectory { root in
            try makeTree(["Book/10.png", "Book/9.png"], in: root)
            let entry = try #require(try scanner.entries(in: root).first)
            #expect(relativePath(entry.coverURL, in: root) == "Book/9.png")
            #expect(entry.id == entry.url)
            #expect(entry.url.lastPathComponent == "Book")
        }
    }

    @Test("A shelf's cover is the cover of the first entry inside that has one")
    func shelfCover() throws {
        try withTemporaryDirectory { root in
            try makeTree([
                "Shelf/A/", "Shelf/B/2.png", "Shelf/B/1.png", "Shelf/C/1.png",
                "Author/Empty Series/", "Author/Series/Vol 2/1.png", "Author/Series/Vol 1/5.png",
                "Nothing/Empty/Emptier/",
            ], in: root)
            let covers = Dictionary(uniqueKeysWithValues: try scanner.entries(in: root).map {
                ($0.name, relativePath($0.coverURL, in: root))
            })
            #expect(covers["Shelf"] == "Shelf/B/1.png")
            #expect(covers["Author"] == "Author/Series/Vol 1/5.png")
            #expect(covers["Nothing"] == .some(nil))
        }
    }

    @Test("Behind its cover a shelf shows one cover from each of the next subfolders, a few at most")
    func shelfCoversBehind() throws {
        try withTemporaryDirectory { root in
            try makeTree([
                // Five volumes: the first is the cover, the next two are behind it, no more.
                "Series/Vol 1/1.png", "Series/Vol 2/1.png", "Series/Vol 3/1.png", "Series/Vol 4/1.png", "Series/Vol 5/1.png",
                // In natural order, and one from each subfolder even where one holds several books.
                "Author/B/Vol 10/1.png", "Author/B/Vol 2/1.png", "Author/A/1.png", "Author/Empty/", "Author/C/9.png",
                // Pages of its own are the cover; the subfolders' covers all go behind.
                "Volume/001.png", "Volume/_컬러/c1.png", "Volume/Extras/e1.png", "Volume/More/m1.png",
                "Pair/Only/1.png", "Pair/Other/1.png",
                "Single/Only/1.png",
                "Book/1.png", "Book/2.png",
            ], in: root)
            let entries = Dictionary(uniqueKeysWithValues: try scanner.entries(in: root).map { ($0.name, $0) })
            func behind(_ name: String) -> [String?] { entries[name]?.coversBehind.map { relativePath($0, in: root) } ?? [] }

            #expect(LibraryScanner.coversBehindLimit == 2)
            #expect(relativePath(entries["Series"]?.coverURL, in: root) == "Series/Vol 1/1.png")
            #expect(behind("Series") == ["Series/Vol 2/1.png", "Series/Vol 3/1.png"])
            #expect(relativePath(entries["Author"]?.coverURL, in: root) == "Author/A/1.png")
            #expect(behind("Author") == ["Author/B/Vol 2/1.png", "Author/C/9.png"])
            #expect(relativePath(entries["Volume"]?.coverURL, in: root) == "Volume/001.png")
            #expect(behind("Volume") == ["Volume/_컬러/c1.png", "Volume/Extras/e1.png"])
            #expect(behind("Pair") == ["Pair/Other/1.png"])
            #expect(behind("Single").isEmpty)
            #expect(entries["Book"]?.kind == .book(pageCount: 2))
            #expect(behind("Book").isEmpty)
            // A shelf's own pages are a book, with no other book's cover.
            #expect(entries["Volume"]?.ownPagesBook?.coversBehind.isEmpty == true)
        }
    }

    @Test("An entry kept without its covers names no page, and is otherwise the same folder")
    func entryWithoutCovers() throws {
        try withTemporaryDirectory { root in
            try makeTree(["Volume/001.png", "Volume/A/1.png", "Volume/B/1.png"], in: root)
            let shelf = try #require(try scanner.entries(in: root).first)
            try #require(shelf.coverURL != nil && !shelf.coversBehind.isEmpty)

            let kept = shelf.withoutCovers

            #expect(kept.coverURL == nil)
            #expect(kept.coversBehind.isEmpty)
            #expect(kept.url == shelf.url && kept.name == shelf.name && kept.kind == shelf.kind)
            #expect(kept.shelfPageCount == shelf.shelfPageCount && kept.isOwnPages == shelf.isOwnPages)
        }
    }

    @Test("The covers behind come out of the same bounded search as the cover")
    func shelfCoversBehindShareTheListingBound() throws {
        try withTemporaryDirectory { root in
            let limit = LibraryScanner.coverSearchListingLimit
            // The first book is found at once; the second lies one listing past the limit.
            try makeTree(
                ["Shelf/000/1.png"] + (1..<limit).map { String(format: "Shelf/%03d/", $0) } + [String(format: "Shelf/%03d/1.png", limit)],
                in: root)
            let shelf = try #require(try scanner.entries(in: root).first)
            #expect(relativePath(shelf.coverURL, in: root) == "Shelf/000/1.png")
            #expect(shelf.coversBehind.isEmpty)
        }
    }

    @Test("The shelf cover search stops at a bounded depth")
    func shelfCoverDepthBound() throws {
        try withTemporaryDirectory { root in
            let levels = LibraryScanner.coverSearchDepth
            let reachable = (1...levels).map { "level\($0)" }.joined(separator: "/")
            let tooDeep = (1...levels + 1).map { "level\($0)" }.joined(separator: "/")
            try makeTree(["Reachable/\(reachable)/1.png", "TooDeep/\(tooDeep)/1.png"], in: root)
            let covers = Dictionary(uniqueKeysWithValues: try scanner.entries(in: root).map { ($0.name, $0.coverURL) })
            #expect(covers["Reachable"]??.lastPathComponent == "1.png")
            #expect(covers["TooDeep"] == .some(nil))
        }
    }

    @Test("The shelf cover search lists a bounded number of folders")
    func shelfCoverListingBound() throws {
        try withTemporaryDirectory { root in
            let limit = LibraryScanner.coverSearchListingLimit
            func emptyFolders(_ count: Int) -> [String] { (0..<count).map { String(format: "%03d/", $0) } }
            // The book is the `limit`-th folder listed in one shelf and one past it in the other.
            try makeTree(
                emptyFolders(limit - 1).map { "Within/\($0)" } + ["Within/\(String(format: "%03d", limit - 1))/1.png"]
                    + emptyFolders(limit).map { "Beyond/\($0)" } + ["Beyond/\(String(format: "%03d", limit))/1.png"],
                in: root
            )
            let covers = Dictionary(uniqueKeysWithValues: try scanner.entries(in: root).map { ($0.name, $0.coverURL) })
            #expect(covers["Within"]??.lastPathComponent == "1.png")
            #expect(covers["Beyond"] == .some(nil))
        }
    }

    @Test("Browsing reaches a folder only through folders a listing shows, never through a link")
    func reachesFolder() throws {
        try withTemporaryDirectory { root in
            let documents = root.appendingPathComponent("Documents")
            try makeTree([
                "Documents/Series/Vol 1/1.png", "Documents/Series/.hidden/Vol/1.png", "Documents/__MACOSX/Vol/1.png",
                "Documents/notes.txt", "Elsewhere/Private/1.png",
            ], in: root)
            try FileManager.default.createSymbolicLink(
                at: documents.appendingPathComponent("Link"), withDestinationURL: root.appendingPathComponent("Elsewhere"))
            try FileManager.default.createSymbolicLink(
                at: documents.appendingPathComponent("Series/Inside"), withDestinationURL: documents.appendingPathComponent("Series/Vol 1"))

            #expect(scanner.reachesFolder(atPath: "Series", in: documents))
            #expect(scanner.reachesFolder(atPath: "Series/Vol 1", in: documents))
            // Through a link, though the last folder is a real one.
            #expect(!scanner.reachesFolder(atPath: "Link/Private", in: documents))
            #expect(!scanner.reachesFolder(atPath: "Link", in: documents))
            #expect(!scanner.reachesFolder(atPath: "Series/Inside", in: documents))
            // Never listed, missing, not a folder, or not a path below Documents.
            #expect(!scanner.reachesFolder(atPath: "Series/.hidden/Vol", in: documents))
            #expect(!scanner.reachesFolder(atPath: "__MACOSX/Vol", in: documents))
            #expect(!scanner.reachesFolder(atPath: "Series/Vol 9", in: documents))
            #expect(!scanner.reachesFolder(atPath: "notes.txt", in: documents))
            #expect(!scanner.reachesFolder(atPath: "", in: documents))
            #expect(!scanner.reachesFolder(atPath: "../Elsewhere/Private", in: documents))
            #expect(!scanner.reachesFolder(atPath: "Series//Vol 1", in: documents))
            #expect(!scanner.reachesFolder(atPath: "Series/./Vol 1", in: documents))
        }
    }

    @Test("A folder whose name begins with a combining mark does not carry a path past a link")
    func reachesFolderTakesThePathApartAtEverySlash() throws {
        try withTemporaryDirectory { root in
            let documents = root.appendingPathComponent("Documents")
            // Swift reads the slash and the mark after it as one Character that is not "/".
            let marked = "\u{301}Private"
            try makeTree(["Documents/Series/\(marked)/1.png", "Elsewhere/\(marked)/1.png"], in: root)
            try FileManager.default.createSymbolicLink(
                at: documents.appendingPathComponent("Link"), withDestinationURL: root.appendingPathComponent("Elsewhere"))
            try #require(FileManager.default.fileExists(atPath: documents.appendingPathComponent("Link/\(marked)/1.png").path))

            #expect(!scanner.reachesFolder(atPath: "Link/\(marked)", in: documents))
            #expect(scanner.reachesFolder(atPath: "Series/\(marked)", in: documents))
        }
    }

    @Test("A folder is reached only under the name it has on disk, whatever the disk does with letter case")
    func reachesFolderUnderItsOwnName() throws {
        try withTemporaryDirectory { root in
            try makeTree(["Series/Vol 1/1.png", "만화/가/1.png"], in: root)
            #expect(scanner.reachesFolder(atPath: "Series/Vol 1", in: root))
            // True on the Mac's disk, which ignores case, before the name was compared.
            #expect(!scanner.reachesFolder(atPath: "series/vol 1", in: root))
            #expect(!scanner.reachesFolder(atPath: "Series/VOL 1", in: root))
            // The two spellings of a Hangul name are one name.
            #expect(scanner.reachesFolder(atPath: "만화/가".precomposedStringWithCanonicalMapping, in: root))
            #expect(scanner.reachesFolder(atPath: "만화/가".decomposedStringWithCanonicalMapping, in: root))
        }
    }

    @Test("Symbolic links are not followed")
    func symbolicLinksIgnored() throws {
        try withTemporaryDirectory { root in
            let fileManager = FileManager.default
            try makeTree(["Real/1.png", "Shelf/"], in: root)
            let real = root.appendingPathComponent("Real")
            try fileManager.createSymbolicLink(at: root.appendingPathComponent("Link"), withDestinationURL: real)
            try fileManager.createSymbolicLink(
                at: real.appendingPathComponent("2.png"), withDestinationURL: real.appendingPathComponent("1.png")
            )
            try fileManager.createSymbolicLink(at: root.appendingPathComponent("Shelf/Linked"), withDestinationURL: real)
            try fileManager.createSymbolicLink(at: root.appendingPathComponent("Shelf/Loop"), withDestinationURL: root)

            let entries = try scanner.entries(in: root)
            #expect(entries.map(\.name) == ["Real", "Shelf"])
            #expect(entries.map(\.kind) == [.book(pageCount: 1), .shelf(itemCount: 0)])
            #expect(entries.last?.coverURL == nil)
            #expect(try scanner.pageURLs(inBook: real).map(\.lastPathComponent) == ["1.png"])
        }
    }

    @Test("An unreadable subfolder is skipped; an unreadable scanned folder throws")
    func unreadableFolders() throws {
        try withTemporaryDirectory { root in
            try makeTree(["Book/1.png", "Locked/1.png"], in: root)
            let locked = root.appendingPathComponent("Locked")
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }

            #expect(try scanner.entries(in: root).map(\.name) == ["Book"])
            #expect(throws: (any Error).self) { try scanner.entries(in: locked) }
            #expect(throws: (any Error).self) { try scanner.pageURLs(inBook: locked) }
        }
    }

    @Test("A missing folder throws")
    func missingFolderThrows() throws {
        try withTemporaryDirectory { root in
            #expect(throws: (any Error).self) { try scanner.entries(in: root.appendingPathComponent("Missing")) }
            #expect(throws: (any Error).self) { try scanner.pageURLs(inBook: root.appendingPathComponent("Missing")) }
        }
    }

    @Test("A single folder's entry is the one its parent's listing has")
    func entryForOneFolder() throws {
        try withTemporaryDirectory { root in
            try makeTree(["Book/2.png", "Book/1.png", "Shelf/Vol 1/1.png", "Shelf/Vol 2/1.png", "Mixed/1.png", "Mixed/_컬러/1.png"], in: root)
            let listed = try scanner.entries(in: root)
            for entry in listed {
                #expect(scanner.entry(forFolder: entry.url) == entry)
            }
            let book = try #require(scanner.entry(forFolder: root.appendingPathComponent("Book")))
            #expect(book.kind == .book(pageCount: 2))
            #expect(scanner.entry(forFolder: root.appendingPathComponent("Shelf"))?.kind == .shelf(itemCount: 2))
            #expect(scanner.entry(forFolder: root.appendingPathComponent("Mixed"))?.kind == .shelf(itemCount: 2))
        }
    }

    @Test("A single folder the library would not list has no entry")
    func noEntryForUnlistedFolders() throws {
        try withTemporaryDirectory { root in
            try makeTree(["Real/1.png", ".hidden/1.png", "__MACOSX/1.png", "file.png"], in: root)
            try FileManager.default.createSymbolicLink(
                at: root.appendingPathComponent("Link"), withDestinationURL: root.appendingPathComponent("Real"))
            for name in ["Missing", ".hidden", "__MACOSX", "Link", "file.png"] {
                #expect(scanner.entry(forFolder: root.appendingPathComponent(name)) == nil, "\(name)")
            }
        }
    }
}
