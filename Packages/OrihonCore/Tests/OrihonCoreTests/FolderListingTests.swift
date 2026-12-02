import Foundation
import Testing
@testable import OrihonCore

@Suite("Folder listing")
struct FolderListingTests {
    let scanner = LibraryScanner()

    /// The listing a screen shows first must cost one directory listing however many
    /// subfolders there are. A subfolder nobody may list proves it: the full scan has to leave
    /// it out, while the light listing still names it because it never looked inside.
    @Test("The light listing does not list its subfolders")
    func doesNotListSubfolders() throws {
        try withTemporaryDirectory { root in
            try makeTree(["Open/1.png", "Sealed/1.png"], in: root)
            let sealed = root.appendingPathComponent("Sealed")
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: sealed.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sealed.path) }

            #expect(try scanner.folderListing(of: root).subfolders.map(\.name) == ["Open", "Sealed"])
            #expect(try scanner.entries(in: root).map(\.name) == ["Open"])
        }
    }

    @Test("Subfolders come in natural order with their modification dates")
    func namesAndDates() throws {
        try withTemporaryDirectory { root in
            try makeTree(["Vol 10/1.png", "Vol 2/1.png", "Vol 1/", "Shelf/Inner/1.png"], in: root)
            let date = Date(timeIntervalSince1970: 1_700_000_000)
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: root.appendingPathComponent("Vol 2").path)

            let listing = try scanner.folderListing(of: root)
            #expect(listing.subfolders.map(\.name) == ["Shelf", "Vol 1", "Vol 2", "Vol 10"])
            #expect(listing.subfolders.map { $0.url.lastPathComponent } == ["Shelf", "Vol 1", "Vol 2", "Vol 10"])
            #expect(listing.subfolders.allSatisfy { $0.modificationDate != nil })
            #expect(listing.subfolders[2].modificationDate == date)
            #expect(listing.pageURLs.isEmpty)
            #expect(listing.ownPagesEntry == nil)
        }
    }

    @Test("Hidden folders, __MACOSX, files and symbolic links are not subfolders")
    func leavesOutWhatTheLibraryIgnores() throws {
        try withTemporaryDirectory { root in
            try makeTree([".hidden/1.png", "__MACOSX/1.png", "notes.txt", "Real/1.png"], in: root)
            try FileManager.default.createSymbolicLink(
                at: root.appendingPathComponent("Link"), withDestinationURL: root.appendingPathComponent("Real"))
            #expect(try scanner.folderListing(of: root).subfolders.map(\.name) == ["Real"])
        }
    }

    @Test("The folder's own pages are known from the same listing, as the first entry")
    func ownPages() throws {
        try withTemporaryDirectory { root in
            try makeTree(["10.png", "9.png", "._9.png", "Extras/1.png"], in: root)
            let listing = try scanner.folderListing(of: root)
            #expect(listing.pageURLs.map(\.lastPathComponent) == ["9.png", "10.png"])
            let own = try #require(listing.ownPagesEntry)
            #expect(own.isOwnPages)
            #expect(own.kind == .book(pageCount: 2))
            #expect(own.coverURL?.lastPathComponent == "9.png")
            #expect(own == (try scanner.entries(in: root).first))
        }
    }

    @Test("Reading each listed folder gives the same entries as the full scan")
    func detailsMatchTheFullScan() throws {
        try withTemporaryDirectory { root in
            try makeTree(["Book/2.png", "Book/1.png", "Series/Vol 1/1.png", "Mixed/1.png", "Mixed/_컬러/1.png", "Empty/"], in: root)
            let listing = try scanner.folderListing(of: root)
            let lazily = listing.subfolders.compactMap { scanner.entry(forFolder: $0.url) }
            #expect(lazily == (try scanner.entries(in: root)))
        }
    }

    @Test("A single folder is described from its own attributes, as its parent's listing would")
    func listedFolderAlone() throws {
        try withTemporaryDirectory { root in
            try makeTree(["Real/1.png", ".hidden/1.png", "__MACOSX/1.png", "file.png"], in: root)
            try FileManager.default.createSymbolicLink(
                at: root.appendingPathComponent("Link"), withDestinationURL: root.appendingPathComponent("Real"))
            let listed = try #require(try scanner.folderListing(of: root).subfolders.first)
            let alone = try #require(scanner.listedFolder(at: root.appendingPathComponent("Real")))
            #expect(alone.name == listed.name)
            #expect(alone.modificationDate == listed.modificationDate)
            for name in ["Missing", ".hidden", "__MACOSX", "Link", "file.png"] {
                #expect(scanner.listedFolder(at: root.appendingPathComponent(name)) == nil, "\(name)")
            }
        }
    }

    /// Settings and favorites are stored under the ID the reader computes from the folder's
    /// path, so the ID a listing gives its subfolders without touching the disk must be the same,
    /// decomposed Hangul and nested folders included.
    @Test("Subfolder IDs from a listing match the IDs worked out from their paths")
    func childPathsMatchRelativePaths() throws {
        try withTemporaryDirectory { root in
            let decomposed = "바다의 노래".decomposedStringWithCanonicalMapping
            try makeTree(["\(decomposed)/1.png", "Café/1.png", "Shelf/Vol 1/1.png", "Shelf/\(decomposed) 2/1.png"], in: root)
            for folder in [root, root.appendingPathComponent("Shelf")] {
                let folderPath = BookID.relativePath(of: folder, in: root)
                for subfolder in try scanner.folderListing(of: folder).subfolders {
                    #expect(BookID.childPath(of: folderPath, named: subfolder.name) == BookID.relativePath(of: subfolder.url, in: root))
                }
            }
            #expect(BookID.childPath(of: "", named: "Vol 1") == "Vol 1")
            #expect(BookID.childPath(of: "Shelf", named: "Vol 1") == "Shelf/Vol 1")
        }
    }

    @Test("A folder that cannot be listed throws")
    func unreadableThrows() throws {
        try withTemporaryDirectory { root in
            #expect(throws: (any Error).self) { try scanner.folderListing(of: root.appendingPathComponent("Missing")) }
        }
    }
}
