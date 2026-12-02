import Foundation

/// The hidden folder at the top of the library in which an import is built, and the one rename
/// that puts it in place. A folder's import (`FolderImporter`) and a comic file's
/// (`ComicFileImporter`) both go through here, so they stage, place and clean up alike.
///
/// The staging folder is `.orihon-import-<UUID>` at the top of the library, hidden so the library
/// scan, a search's walk and Finder's list skip it, and on the library's volume, so the final
/// move is a rename. What is built goes into `content` inside it, which is renamed into place in
/// one step, under the import's name or "Name 2", "Name 3", … when that is taken, replacing
/// nothing: the library shows the import complete or not at all. A failure, a cancellation or a
/// destination that is no longer a folder of the library removes the staging folder and leaves
/// the library as it was. One left by the app being stopped is removed by `removeStale`.
///
/// Folders and files are made with the path's own bytes (`mkdir`, `open`): Foundation's own file
/// calls hand the system a path in its "file system representation", which spells a composed
/// Hangul name decomposed, and a URL with a name appended does the same (see `FolderImporter`).
/// Every path below `contentPath` is therefore a string, built from names that the caller has
/// checked.
struct ImportStaging {
    /// The start of every import staging folder's name.
    static let prefix = ".orihon-import-"

    /// The staging folder, `.orihon-import-<UUID>` at the top of the library.
    let folderPath: String
    /// The folder that becomes the import: `content` inside the staging folder.
    let contentPath: String

    private init(library: URL) {
        folderPath = library.path + "/" + Self.prefix + UUID().uuidString
        contentPath = folderPath + "/content"
    }

    private init(folderPath: String, contentPath: String) {
        self.folderPath = folderPath
        self.contentPath = contentPath
    }

    /// The same staging folder, with the folder at `relativePath` inside the content as the
    /// content: for building one import inside another, a comic file found in a folder being
    /// imported, which becomes a folder of its own there. `relativePath` is names joined by "/"
    /// that the caller has checked, and the folder must exist.
    func inside(_ relativePath: String) -> ImportStaging {
        ImportStaging(folderPath: folderPath, contentPath: path(of: relativePath))
    }

    /// Builds an import in a new staging folder in `library` and returns where it was placed.
    ///
    /// `fill` writes the import into `contentPath`. Then `destination` gives the folder to place it
    /// in, checked at that moment rather than before the work, since a long import leaves time
    /// for a shelf to be renamed, removed or replaced by a link; it throws to refuse. The content
    /// is renamed there under `name`, or the first free "Name 2", "Name 3", …
    /// (`LibraryFolders.renameToFreeName`). The staging folder is removed in every case, whatever
    /// `fill` or `destination` throws, so nothing of a failed import stays.
    static func build(
        in library: URL, named name: String, destination: () throws -> String, fill: (ImportStaging) throws -> Void
    ) throws -> URL {
        let staging = ImportStaging(library: library)
        try makeFolder(atPath: staging.folderPath)
        defer { try? FileManager.default.removeItem(atPath: staging.folderPath) }
        try makeFolder(atPath: staging.contentPath)
        try fill(staging)
        let destinationPath = try destination()
        let placed = try LibraryFolders.renameToFreeName(atPath: staging.contentPath, named: name, inFolderAtPath: destinationPath)
        return URL(fileURLWithPath: placed, isDirectory: true)
    }

    /// Removes the staging folders an import left in `library` when the app was stopped in the
    /// middle of one. Only for when no import is running: it removes every one it finds.
    static func removeStale(in library: URL) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: library.path) else { return }
        for name in names where name.hasPrefix(prefix) {
            try? FileManager.default.removeItem(atPath: library.path + "/" + name)
        }
    }

    // MARK: Writing into the content

    /// The path of `relativePath`, names joined by "/" that the caller has checked, inside the
    /// content; the content itself for `""`.
    func path(of relativePath: String) -> String {
        relativePath.isEmpty ? contentPath : contentPath + "/" + relativePath
    }

    /// Makes the folder at `relativePath` inside the content, whose parent must exist.
    func makeFolder(_ relativePath: String) throws {
        try Self.makeFolder(atPath: path(of: relativePath))
    }

    /// Takes the folder at `relativePath` out of the content: one that was begun and must not be
    /// part of the import. It is renamed, with the path's own bytes, to a name of its own in the
    /// staging folder beside the content, and goes when the staging folder does.
    ///
    /// Not removed here through Foundation: handed this path, `FileManager` re-spells it
    /// decomposed, and for a long Hangul name or a deep run of them that spelling is past what
    /// the system takes. `fileExists` then answered "no" for a folder that was there, the removal
    /// was skipped, and half a book reached the library (found in review, 2026-11-28). A rename
    /// that fails is thrown, which stops the import with nothing placed.
    func discard(_ relativePath: String) throws {
        try LibraryFolders.renameExclusive(atPath: path(of: relativePath), toPath: folderPath + "/discarded-" + UUID().uuidString)
    }

    /// Creates the file at `relativePath` inside the content, whose folder must exist, and opens
    /// it for writing. Fails if anything is already there, a link included.
    func createFile(_ relativePath: String) throws -> StagedFile {
        try StagedFile(creatingAtPath: path(of: relativePath))
    }

    /// `mkdir` with the path's own bytes; fails if anything is there already.
    static func makeFolder(atPath path: String) throws {
        guard path.withCString({ mkdir($0, 0o755) }) == 0 else { throw POSIXError.current() }
    }
}

/// A file being written into a staging folder, by its descriptor. Closed by `close()`, which
/// reports a failed write-back, or when it is let go.
final class StagedFile {
    private var descriptor: Int32

    /// Creates the file at `path` with the path's own bytes, failing if anything is there,
    /// and never through a link.
    init(creatingAtPath path: String) throws {
        descriptor = path.withCString { open($0, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644) }
        guard descriptor >= 0 else { throw POSIXError.current() }
    }

    deinit {
        if descriptor >= 0 { Darwin.close(descriptor) }
    }

    /// Writes all of `bytes`, however many calls the system takes.
    func write(_ bytes: UnsafeRawBufferPointer) throws {
        guard var next = bytes.baseAddress else { return }
        var left = bytes.count
        while left > 0 {
            let written = Darwin.write(descriptor, next, left)
            if written < 0 {
                if errno == EINTR { continue }
                throw POSIXError.current()
            }
            left -= written
            next += written
        }
    }

    func write(_ data: Data) throws {
        try data.withUnsafeBytes { try write($0) }
    }

    /// Closes the file, reporting an error the system gives only then.
    func close() throws {
        let result = Darwin.close(descriptor)
        descriptor = -1
        guard result == 0 else { throw POSIXError.current() }
    }
}

extension POSIXError {
    /// The error the last system call left in `errno`.
    static func current() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
