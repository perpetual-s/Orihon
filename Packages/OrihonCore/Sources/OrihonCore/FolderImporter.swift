import Foundation

/// Copies a folder the owner picked outside the library, in another app's files say, into a
/// library folder, so manga can be added on the phone without a Mac and without showing the
/// library in the Files app (see the design: why Documents is not there).
///
/// The source is only read. The copy is built in a hidden staging folder and renamed into place
/// in one step, under the folder's own name or "Name 2", "Name 3", …, so the library shows the
/// folder complete or not at all and nothing already there is replaced. A failure or a
/// cancellation removes the staging folder and leaves the library as it was.
///
/// What is copied is what the library would list: folders and regular files with visible names.
/// Hidden names, `__MACOSX` and symbolic links are left out: a link found when a folder is listed
/// is not followed, and a file replaced by a link before it is copied is copied as the link, which
/// the library does not show. A file still in iCloud and not on the phone stops the import
/// instead of being skipped as the hidden placeholder it is, which would bring in a book with
/// pages missing.
///
/// The folder imported into must be the library or a folder that browsing it reaches under its
/// own name (`LibraryScanner.reachesFolder`), checked before the copy and again just before the
/// move, since a long copy leaves time for a shelf to be renamed, removed or replaced by a link:
/// the copy must not land where the library would never show it.
///
/// A comic kept as one file inside the folder (a PDF, a CBZ, an EPUB) is turned into a folder of
/// its pages where it lay, as it would be if it were picked by itself, when the import is given
/// a `ComicFileImporter` (`importFolder(at:into:library:convertingComicFilesWith:progress:)`):
/// a series kept as a folder of PDFs would otherwise arrive as a shelf that shows nothing, since
/// the library lists folders of images (an independent review, 2026-11-28). One that cannot be
/// turned into pages is copied as the file it is, and counted for the owner to be told.
public struct FolderImporter: Sendable {
    public struct Progress: Equatable, Sendable {
        /// Files copied so far.
        public let completedFiles: Int
        /// Files in the whole folder.
        public let totalFiles: Int
    }

    public enum Failure: Error, Equatable {
        /// What was picked is not a folder that can be read, or its name is one the library
        /// would not list.
        case sourceNotAFolder
        /// The folder to import into is not there, or is no longer a folder the library shows.
        case destinationNotAFolder
        /// The picked folder is the library, holds it or lies inside it.
        case overlapsLibrary
        /// The folder holds no file the library would list.
        case nothingToImport
        /// A file in the folder is in iCloud and has not been downloaded to this device.
        case notDownloaded
        /// Folders are nested deeper than `depthLimit`.
        case tooDeep
    }

    /// How deep below the picked folder a file may lie. Far past any real library; it only keeps
    /// a malformed tree from being walked without end.
    public static let depthLimit = 32

    /// Hidden so the library scan, a search's walk and the Finder's Files list skip it. A comic
    /// file's import stages under the same prefix (`ImportStaging`).
    static let stagingPrefix = ImportStaging.prefix

    public init() {}

    /// Copies the folder at `source` into `destination`, a folder of the library, and returns
    /// the new folder. `library` is the library's root (Documents), which holds the staging
    /// folder so the final move is a rename on one volume.
    ///
    /// `progress` is called on the calling thread with no files done, then after each file.
    /// Throws `CancellationError` if the calling task is cancelled, a `Failure`, or the file
    /// system's own error (no space left, say). Does file I/O; call it off the main thread.
    public func importFolder(
        at source: URL, into destination: URL, library: URL, progress: ((Progress) -> Void)? = nil
    ) throws -> URL {
        try importFolder(at: source, into: destination, library: library, convertingComicFilesWith: nil, progress: progress).folder
    }

    /// What an import made.
    public struct Imported: Equatable, Sendable {
        /// The new folder in the library.
        public let folder: URL
        /// The comic files in it that could not be turned into folders of pages and were copied
        /// as the files they are, which the library does not show: each by its path below the
        /// folder. Damaged or protected files, RAR and 7z archives, and files with a comic
        /// file's extension that hold no page.
        public let unconvertedFiles: [String]
    }

    /// As `importFolder(at:into:library:progress:)`, and with a `converter` every comic file in
    /// the folder (by its extension, then by its content: `ComicFileImporter.fileExtensions`)
    /// becomes a folder of its pages where it lay, named for the file without its extension, or
    /// "Name 2", … where a folder or file beside it has that name. Without one, files are
    /// copied as they are.
    ///
    /// The total a `progress` reports grows as comic files are opened: each counts as one file
    /// until then, and as its pages after.
    public func importFolder(
        at source: URL, into destination: URL, library: URL, convertingComicFilesWith converter: ComicFileImporter?,
        progress: ((Progress) -> Void)? = nil
    ) throws -> Imported {
        // The name as it is stored, which a URL's own last component may spell otherwise.
        let name = (try? source.resourceValues(forKeys: [.nameKey]).name) ?? source.lastPathComponent
        guard LibraryScanner.isListed(name: name), !name.isEmpty, name != "/", Self.isFolderItself(source) else {
            throw Failure.sourceNotAFolder
        }
        try Self.checkDestination(destination, in: library)
        guard !Self.overlap(source, library) else { throw Failure.overlapsLibrary }

        let entries = try Self.entries(below: source)
        let fileCount = entries.count(where: { !$0.isFolder })
        guard fileCount > 0 else { throw Failure.nothingToImport }

        var names = converter == nil ? SiblingNames() : SiblingNames(entries.map(\.path))
        var unconverted: [String] = []
        // Checked again just before the move, as it is then: the copy may have taken long. The
        // copy goes to the folder as that check found it, not to the URL that was passed in.
        let folder = try ImportStaging.build(in: library, named: name, destination: { try Self.checkDestination(destination, in: library) }) { staging in
            var completed = 0
            var total = fileCount
            progress?(Progress(completedFiles: 0, totalFiles: total))
            let fileDone = {
                completed += 1
                progress?(Progress(completedFiles: completed, totalFiles: total))
            }
            for entry in entries {
                try Task.checkCancellation()
                // Paths as strings, each name as the listing gave it, so every folder and file
                // is stored under exactly the name it had (see `copyFile`).
                if entry.isFolder {
                    try staging.makeFolder(entry.path)
                    continue
                }
                let from = source.path + "/" + entry.path
                if let converter, ComicFileImporter.hasComicFileExtension(entry.path) {
                    let counted = (completed, total)
                    let converted = try Self.convert(
                        fileAtPath: from, entry.path, with: converter, in: staging, names: &names,
                        opened: { pages in
                            // One file until now; its pages from here on.
                            total += pages - 1
                        }, fileDone: fileDone)
                    if converted { continue }
                    // It is one file after all: the pages counted of it are taken back, so the
                    // count still ends at its total.
                    (completed, total) = counted
                    unconverted.append(entry.path)
                }
                try Self.copyFile(atPath: from, toPath: staging.path(of: entry.path))
                fileDone()
            }
        }
        return Imported(folder: folder, unconvertedFiles: unconverted)
    }

    /// Removes staging folders an import left in `library` when the app was stopped in the
    /// middle of one, a comic file's import's included. Only for when no import is running: it
    /// removes every one it finds.
    public static func removeStaleStaging(in library: URL) {
        ImportStaging.removeStale(in: library)
    }

    // MARK: Reading the source

    /// A folder or file below the picked folder, by its path below it.
    private struct Entry {
        let path: String
        let isFolder: Bool
    }

    /// Everything to copy, each folder before what it holds: a folder is noted when its parent
    /// is read, and read itself only later.
    ///
    /// A Foundation listing is enough here: it silently drops `._*` names, which are hidden
    /// names this leaves out anyway, and nothing is deleted or moved on the strength of it.
    private static func entries(below source: URL) throws -> [Entry] {
        var entries: [Entry] = []
        var pending: [(url: URL, path: String, depth: Int)] = [(source, "", 0)]
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        while let folder = pending.popLast() {
            try Task.checkCancellation()
            guard folder.depth < depthLimit else { throw Failure.tooDeep }
            // Hidden files are listed too, so that a placeholder for a file still in iCloud is
            // seen and not taken for a file that is simply absent.
            let children = try FileManager.default.contentsOfDirectory(at: folder.url, includingPropertiesForKeys: keys)
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            for child in children {
                let name = child.lastPathComponent
                if let waiting = nameWaitingInCloud(name), LibraryScanner.isListed(name: waiting) { throw Failure.notDownloaded }
                guard LibraryScanner.isListed(name: name) else { continue }
                let values = try child.resourceValues(forKeys: Set(keys))
                guard values.isSymbolicLink != true else { continue }
                let path = folder.path.isEmpty ? name : folder.path + "/" + name
                if values.isDirectory == true {
                    entries.append(Entry(path: path, isFolder: true))
                    pending.append((child, path, folder.depth + 1))
                } else if values.isRegularFile == true {
                    entries.append(Entry(path: path, isFolder: false))
                }
            }
        }
        return entries
    }

    // MARK: Comic files inside the folder

    /// The names taken in each folder of the source, so that a comic file's folder gets a name
    /// nothing beside it has. Names are compared as a disk that ignores letter case and Unicode
    /// spelling would, the stricter of the two kinds of disk a library is kept on: by full case
    /// folding of the decomposed name, under which "Straße" and "STRASSE" are one name, as they
    /// are to a case-insensitive APFS volume (a simulator's, a Mac's). Lowercasing alone kept
    /// them apart, and the import then stopped at the disk's "file exists" (found in review,
    /// 2026-11-28).
    private struct SiblingNames {
        private var taken: [String: Set<String>] = [:]

        init() {}

        /// `paths` are every folder and file below the source, by their paths below it.
        init(_ paths: [String]) {
            for path in paths {
                let parent = PathNames.parent(of: path) ?? ""
                taken[parent, default: []].insert(Self.folded(PathNames.of(path).last ?? path))
            }
        }

        /// The first of "Name", "Name 2", "Name 3", … that nothing in the folder at `parent`
        /// has, which is then taken.
        mutating func free(_ name: String, inFolderAt parent: String) -> String {
            var attempt = 1
            while true {
                let candidate = attempt == 1 ? name : "\(name) \(attempt)"
                if taken[parent, default: []].insert(Self.folded(candidate)).inserted { return candidate }
                attempt += 1
            }
        }

        /// Gives back a name `free` handed out, for a folder that was not made after all.
        mutating func release(_ name: String, inFolderAt parent: String) {
            taken[parent]?.remove(Self.folded(name))
        }

        private static func folded(_ name: String) -> String {
            name.decomposedStringWithCanonicalMapping.folding(options: .caseInsensitive, locale: nil)
        }
    }

    /// Turns the comic file at `from`, which lies at `path` below the source, into a folder of
    /// its pages at the same place in `staging`, and says whether it did. False when the file
    /// is not one that can be turned into pages: nothing of it is left in the staging folder
    /// then, and the caller copies it as the file it is. That is so when
    /// - it is not a comic file after all, is damaged or protected, is in a format not read, or
    ///   has no page in it (`ComicFileImporter.Failure`);
    /// - its folder would have a name the library does not list ("__MACOSX.cbz"), which would
    ///   put its pages where nothing shows them and nothing counts them;
    /// - a name inside it is too long for the place it is being unpacked to, or one of its pages
    ///   is too large to draw (`isOwnTrouble`). Picked by itself such a file says so; inside a
    ///   folder it must not cost the owner the other books (found in review, 2026-11-28: one
    ///   archive of long names stopped a whole folder's import).
    ///
    /// What is not a matter of this one file is thrown on and stops the whole import: a
    /// cancellation, the file system's other errors (no space left), and a PDF that cannot be
    /// started because an earlier one is still stopping, which would otherwise make every PDF
    /// after it arrive unconverted.
    private static func convert(
        fileAtPath from: String, _ path: String, with converter: ComicFileImporter, in staging: ImportStaging,
        names: inout SiblingNames, opened: (Int) -> Void, fileDone: () -> Void
    ) throws -> Bool {
        let fileName = PathNames.of(path).last ?? path
        let wanted = ComicFileImporter.folderName(forFileNamed: fileName)
        guard LibraryScanner.isListed(name: wanted) else { return false }
        let unpacking: ComicFileImporter.Unpacking
        do {
            unpacking = try converter.unpacking(ofFileAtPath: from)
        } catch let error where isOwnTrouble(error) {
            return false
        }
        let parent = PathNames.parent(of: path) ?? ""
        let folderName = names.free(wanted, inFolderAt: parent)
        let folderPath = parent.isEmpty ? folderName : parent + "/" + folderName
        var folderWasMade = false
        do {
            try staging.makeFolder(folderPath)
            folderWasMade = true
            opened(unpacking.fileCount)
            try unpacking.fill(staging.inside(folderPath), fileDone)
            return true
        } catch let error where isOwnTrouble(error) {
            // Found only while it was being written (a checksum that does not match, a page
            // that does not open, a name too long): what was written of it leaves the content,
            // and the file is copied instead. Whether there is anything to take out is known
            // from having made it, never asked of the disk (see `ImportStaging.discard`). If it
            // cannot be taken out the import stops, since a folder half made must not reach the
            // library.
            if folderWasMade { try staging.discard(folderPath) }
            names.release(folderName, inFolderAt: parent)
            return false
        }
    }

    /// Whether `error`, met while one comic file was being turned into pages, is that file's own
    /// trouble and no reason to stop importing the folder it is in.
    private static func isOwnTrouble(_ error: any Error) -> Bool {
        if let failure = error as? ComicFileImporter.Failure { return failure != .previousPDFStillStopping }
        if let error = error as? POSIXError { return error.code == .ENAMETOOLONG || error.code == .ENOMEM }
        return false
    }

    // MARK: Copying

    /// Copies one file with its contents, dates, permissions and extended attributes, as
    /// `FileManager.copyItem` does, by the same system call (`copyfile`), which shares the
    /// file's blocks with the original where the volume can (`COPYFILE_CLONE`), never follows a
    /// link standing where the file was, and fails if anything is at the destination.
    ///
    /// One thing is not carried over: the mark a Mac sets with "Locked" in a file's Info window,
    /// which the call copies with the rest. The copy is the library's, and a file carrying the
    /// mark could be neither deleted nor taken away by a lock (`LibraryFolders.removeTree`).
    ///
    /// Called directly, with the paths' own bytes, because `FileManager` hands the system a path
    /// in its "file system representation", which spells a composed name decomposed: every
    /// Hangul title and page imported through it was stored as separate jamo (found
    /// 2026-11-27; measured on macOS 27.2). The app compares names by canonical equivalence and
    /// did not mind, but these are the owner's files and their names are not the app's to change.
    private static func copyFile(atPath from: String, toPath to: String) throws {
        let result = from.withCString { source in
            to.withCString { destination in
                copyfile(source, destination, nil, copyfile_flags_t(COPYFILE_ALL | COPYFILE_CLONE))
            }
        }
        guard result == 0 else { throw POSIXError.current() }
        LibraryFolders.clearLockedMark(atPath: to)
    }

    /// The name of the file a placeholder stands for, where iCloud Drive left ".Name.icloud" in
    /// place of a file that is not on the device; `nil` for any other name. A placeholder for a
    /// name the library would not list (".DS_Store") is no reason to refuse the folder.
    private static func nameWaitingInCloud(_ name: String) -> String? {
        let scalars = name.unicodeScalars
        let suffix = ".icloud".unicodeScalars
        guard scalars.first == ".", scalars.count > suffix.count + 1, scalars.suffix(suffix.count).elementsEqual(suffix) else { return nil }
        return String(String.UnicodeScalarView(scalars.dropFirst().dropLast(suffix.count)))
    }

    /// Whether `url` is a folder, and not a link to one: what is picked is copied under its own
    /// name, and a link's would be the name of something else.
    private static func isFolderItself(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]) else { return false }
        return values.isDirectory == true && values.isSymbolicLink != true
    }

    /// The folder imported into must be `library` or a folder inside it that browsing reaches
    /// (`LibraryFolders.checkIsLibraryFolder`, the rule a move and a new folder go by too).
    /// Returns where the system finds it, by the checked names.
    @discardableResult
    private static func checkDestination(_ destination: URL, in library: URL) throws -> String {
        do {
            return try LibraryFolders.checkIsLibraryFolder(destination, in: library)
        } catch is LibraryFolders.Failure {
            throw Failure.destinationNotAFolder
        }
    }

    /// Whether either folder is the other or inside it, by their real paths, so a path through
    /// `/var` and one through `/private/var` are seen as the same place.
    private static func overlap(_ first: URL, _ second: URL) -> Bool {
        guard let a = realComponents(first), let b = realComponents(second) else { return false }
        return a.starts(with: b) || b.starts(with: a)
    }

    private static func realComponents(_ url: URL) -> [String]? {
        guard let resolved = url.withUnsafeFileSystemRepresentation({ realpath($0!, nil) }) else { return nil }
        defer { free(resolved) }
        return URL(fileURLWithFileSystemRepresentation: resolved, isDirectory: true, relativeTo: nil).pathComponents
    }
}
