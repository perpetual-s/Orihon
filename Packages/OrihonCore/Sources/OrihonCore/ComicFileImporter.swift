import Foundation

/// Imports a comic that is a single file (a ZIP or CBZ, an EPUB, or a PDF) by turning it into a
/// folder of page images in the library, so from then on it is a book like any other: read,
/// searched, moved, locked (see the design, "Importing comic files").
///
/// Which kind a file is, is told from its first bytes, never its name. A ZIP is unpacked as an
/// imported folder would be copied (`ArchiveLayout`): visible files and folders with their
/// structure, links left out, a single wrapping folder dropped. An EPUB becomes its page images
/// in reading order (`EPUBPages`), and a PDF one image a page (`PDFPages`), each named by its
/// position (`001.jpg`, …) so the library's order is the book's. RAR and 7z files are recognised
/// and refused, as a format the app does not read.
///
/// The import is placed as a folder's is (`ImportStaging`): built in the hidden staging folder
/// at the top of the library, then renamed into place in one step under the file's name without
/// its extension, or "Name 2", "Name 3", …, replacing nothing; the folder imported into must be
/// the library or one browsing reaches, checked before the work and again before the move; any
/// failure or cancellation leaves the library as it was. Names are written with their own bytes.
/// The picked file is only read.
public struct ComicFileImporter: Sendable {
    /// Files written so far (pages, for an EPUB or a PDF) and in all.
    public typealias Progress = FolderImporter.Progress

    /// Formats recognised by their content but not read.
    public enum UnreadFormat: Equatable, Sendable {
        case rar
        case sevenZip
    }

    public enum Failure: Error, Equatable {
        /// What was picked is not a file that can be read, or its name is one the library would
        /// not list.
        case sourceNotAFile
        /// The folder to import into is not there, or is no longer a folder the library shows.
        case destinationNotAFolder
        /// By its content the file is none of the kinds read: not a ZIP, CBZ, EPUB or PDF.
        case notAComicFile
        /// A RAR or 7z file (CBR, CB7), which the app does not read.
        case unreadFormat(UnreadFormat)
        /// The file is damaged: a directory or a document that does not parse, a checksum that
        /// does not match, data that ends early, a PDF that does not open.
        case damaged
        /// The file, or a page in it, needs a password.
        case passwordProtected
        /// A page in the archive is compressed by a method not read here (only stored and
        /// deflated are, which is what CBZ and EPUB writers use).
        case unsupportedCompression
        /// The file is one part of an archive split across several files; only the picked one
        /// can be read.
        case partOfSplitArchive
        /// The file holds no page image the library would show.
        case nothingToImport
        /// A PDF's import was cancelled while a page of it was being made, and that page is still
        /// being made: a page CoreGraphics cannot finish drawing goes on until the app is closed.
        /// No PDF is imported until it ends; other files and folders still are.
        case previousPDFStillStopping
    }

    /// The extensions of the files this reads or recognises, lowercased, which the folder's name
    /// leaves out: "Title.cbz" becomes "Title".
    public static let fileExtensions: Set<String> = ["zip", "cbz", "epub", "pdf", "rar", "cbr", "7z", "cb7"]

    /// Whether a file of this name or path is one to try as a comic file when it is found inside
    /// a folder being imported: by its extension, so that the hundreds of thousands of page
    /// images in a library are not each opened to look. What it really is, is then told from its
    /// content.
    static func hasComicFileExtension(_ path: String) -> Bool {
        let name = PathNames.of(path).last ?? path
        return PageFileNames.fileExtension(of: name).map { fileExtensions.contains($0.lowercased()) } ?? false
    }

    /// The workers a PDF's pages are made by, and those given up on.
    private let pageWorkers: PageWorkers

    public init() {
        pageWorkers = .shared
    }

    /// An importer whose PDF pages are counted by `pageWorkers`, apart from every other import:
    /// for tests that leave a page's worker running.
    init(pageWorkers: PageWorkers) {
        self.pageWorkers = pageWorkers
    }

    /// Imports the file at `source` into `destination`, a folder of the library, and returns the
    /// new folder. `library` is the library's root (Documents), which holds the staging folder so
    /// the final move is a rename on one volume.
    ///
    /// `progress` is called on the calling thread with nothing done, then after each file
    /// written. Throws `CancellationError` if the calling task is cancelled (between files, and
    /// between chunks of a large one), a `Failure`, or the file system's own error (no space
    /// left, say). Does file I/O and decoding that take long for a large file; call it off the
    /// main thread.
    public func importFile(
        at source: URL, into destination: URL, library: URL, progress: ((Progress) -> Void)? = nil
    ) throws -> URL {
        // The name as it is stored, which a URL's own last component may spell otherwise.
        let fileName = (try? source.resourceValues(forKeys: [.nameKey]).name) ?? source.lastPathComponent
        let name = Self.folderName(forFileNamed: fileName)
        guard LibraryScanner.isListed(name: fileName), !name.isEmpty, LibraryScanner.isListed(name: name), Self.isFileItself(source) else {
            throw Failure.sourceNotAFile
        }
        try Self.checkDestination(destination, in: library)
        let unpacking = try unpacking(ofFileAtPath: source.path)
        return try ImportStaging.build(in: library, named: name, destination: { try Self.checkDestination(destination, in: library) }) { staging in
            progress?(Progress(completedFiles: 0, totalFiles: unpacking.fileCount))
            var completed = 0
            try unpacking.fill(staging) {
                completed += 1
                progress?(Progress(completedFiles: completed, totalFiles: unpacking.fileCount))
            }
        }
    }

    /// A comic file opened and checked: how many files it becomes, and how to write them.
    struct Unpacking {
        /// The files it makes: pages, for an EPUB or a PDF.
        let fileCount: Int
        /// Writes them into the staging folder's content, calling its second argument after
        /// each. Looks for the task's cancellation as it goes.
        let fill: (ImportStaging, () -> Void) throws -> Void
    }

    /// Opens the file at `path` and works out what it becomes, by its content. Throws a
    /// `Failure` for a file that is none of the kinds read, is damaged or protected, or holds
    /// no page. A folder's import uses this for the comic files it finds (`FolderImporter`).
    func unpacking(ofFileAtPath path: String) throws -> Unpacking {
        let file = try ReadOnlyFile(path: path)
        switch ComicFileKind.detect(try file.head(ComicFileKind.headLength)) {
        case nil: throw Failure.notAComicFile
        case .rar: throw Failure.unreadFormat(.rar)
        case .sevenZip: throw Failure.unreadFormat(.sevenZip)
        case .pdf: return try unpackingPDF(at: URL(fileURLWithPath: path))
        case .zip:
            let archive = try ZipArchive(file: file)
            return try EPUBPages.isEPUB(archive) ? try unpackingEPUB(archive) : try unpackingArchive(archive)
        }
    }

    /// The name of the folder a file of this name is imported as: the name without its
    /// extension, when that is one of `fileExtensions` and something is left; otherwise the
    /// name itself ("Vol. 1" stays "Vol. 1").
    public static func folderName(forFileNamed name: String) -> String {
        guard let fileExtension = PageFileNames.fileExtension(of: name), fileExtensions.contains(fileExtension.lowercased()) else {
            return name
        }
        let stem = String(String.UnicodeScalarView(name.unicodeScalars.dropLast(fileExtension.unicodeScalars.count + 1)))
        return stem.isEmpty ? name : stem
    }

    // MARK: The three kinds

    /// A ZIP or CBZ: what the library would list, with its folders.
    private func unpackingArchive(_ archive: ZipArchive) throws -> Unpacking {
        let layout = try ArchiveLayout(archive.entries.map {
            ArchiveLayout.Item(path: $0.path, isFolder: $0.isDirectory, isNotAFileOrFolder: $0.isSymbolicLink || $0.isSpecial)
        })
        guard layout.files.contains(where: { PageFileNames.isPage($0.path) }) else { throw Failure.nothingToImport }
        // Before anything is written: every file to unpack can be read.
        for file in layout.files { try archive.checkReadable(archive.entries[file.item]) }
        return Unpacking(fileCount: layout.files.count) { staging, fileDone in
            for folder in layout.folders {
                do {
                    try staging.makeFolder(folder)
                } catch let error as POSIXError where error.code == .EEXIST {
                    // The same folder by another letter case, on a disk that ignores case.
                }
            }
            for file in layout.files {
                try Task.checkCancellation()
                let output: StagedFile
                do {
                    output = try staging.createFile(file.path)
                } catch let error as POSIXError where error.code == .EEXIST || error.code == .ENOTDIR {
                    // A second file by one name in another letter case, on a disk that ignores
                    // case: the first is kept, as for any name the archive holds twice.
                    fileDone()
                    continue
                }
                try archive.extract(archive.entries[file.item], to: output)
                try output.close()
                fileDone()
            }
        }
    }

    /// An EPUB: its page images in reading order, each named by its position.
    private func unpackingEPUB(_ archive: ZipArchive) throws -> Unpacking {
        let pages = try EPUBPages.pages(in: archive)
        guard !pages.isEmpty else { throw Failure.nothingToImport }
        for page in pages { try archive.checkReadable(archive.entries[page.entry]) }
        return Unpacking(fileCount: pages.count) { staging, fileDone in
            for (position, page) in pages.enumerated() {
                try Task.checkCancellation()
                let output = try staging.createFile(PageFileNames.name(ofPage: position + 1, of: pages.count, fileExtension: page.fileExtension))
                try archive.extract(archive.entries[page.entry], to: output)
                try output.close()
                fileDone()
            }
        }
    }

    /// A PDF: one JPEG a page, each named by its position.
    private func unpackingPDF(at source: URL) throws -> Unpacking {
        let pages = try PDFPages(url: source, workers: pageWorkers)
        guard pages.count > 0 else { throw Failure.nothingToImport }
        return Unpacking(fileCount: pages.count) { staging, fileDone in
            for number in 1...pages.count {
                try Task.checkCancellation()
                let jpeg = try pages.page(number).jpeg
                let output = try staging.createFile(PageFileNames.name(ofPage: number, of: pages.count, fileExtension: "jpg"))
                try output.write(jpeg)
                try output.close()
                fileDone()
            }
        }
    }

    // MARK: Checks

    /// Whether `url` is a regular file, and not a link to one: what is picked is imported under
    /// its own name, and a link's would be the name of something else.
    private static func isFileItself(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return false }
        return values.isRegularFile == true && values.isSymbolicLink != true
    }

    /// The folder imported into must be `library` or a folder inside it that browsing reaches
    /// (`LibraryFolders.checkIsLibraryFolder`). Returns where the system finds it, by the checked
    /// names.
    @discardableResult
    private static func checkDestination(_ destination: URL, in library: URL) throws -> String {
        do {
            return try LibraryFolders.checkIsLibraryFolder(destination, in: library)
        } catch is LibraryFolders.Failure {
            throw Failure.destinationNotAFolder
        }
    }
}
