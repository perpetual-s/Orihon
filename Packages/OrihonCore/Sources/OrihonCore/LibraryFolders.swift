import Foundation

/// What the owner does to the library's own folders from inside the app: make a new folder, move
/// a folder into another, delete a folder.
///
/// Every folder acted on, and every folder acted in, must be the library itself or a folder that
/// browsing it reaches under its own name (`LibraryScanner.reachesFolder`): a listed folder,
/// never a link, never hidden, with every folder on the way the same. That is worked out from how
/// the path is spelled, never by resolving it, so a link is seen as a link. The check and the
/// change it guards are two steps, as everywhere in the app; closing that would mean working by
/// file descriptor, against someone who already has Finder access to the library.
///
/// Names are kept exactly as they are. Foundation's own file calls hand the system a path in its
/// "file system representation", which spells a composed name decomposed: a Hangul title made or
/// moved through them would be stored as separate jamo (measured on macOS 27.2: `mkdir` and
/// `rename` given the string's own bytes keep a composed name, `FileManager.createDirectory`,
/// `copyItem` and a URL's file system representation store it decomposed). Nothing in the app
/// minds, since it compares names by canonical equivalence, but the library is the owner's files
/// and may be copied to a system that does. So a folder is made and renamed here with the path's
/// own bytes, and a moved folder keeps the name it is stored under.
///
/// Nothing is ever replaced: a folder is made or moved in by a call that fails if the name is
/// taken. Deleting is the one thing here that cannot be undone, and this type is, with the
/// vault's verified lock, one of only two places in the app allowed to delete a folder of the
/// owner's (see the design). The app asks before it calls `delete`.
public struct LibraryFolders: Sendable {
    public enum Failure: Error, Equatable {
        /// What was to be moved or deleted is not a folder inside the library that browsing
        /// reaches; the library itself is not one either.
        case notAFolderOfTheLibrary
        /// The folder to make a folder in, or to move into, is not the library or a folder
        /// browsing reaches.
        case destinationNotAFolder
        /// A folder cannot be moved into itself or into a folder inside it.
        case intoItself
        /// The folder is already in the folder it was to be moved into.
        case alreadyThere
        /// The name is empty, hidden, or holds a character a folder name here may not.
        case invalidName
        /// Something of that name is already there.
        case nameTaken
        /// The folder is out of the library but could not be removed entirely. What is left is
        /// hidden, and removed the next time `removeStaleStaging` runs.
        case deletionUnfinished
    }

    /// The library's root (Documents).
    public let library: URL

    public init(library: URL) {
        self.library = library
    }

    /// Hidden, so the library scan, a search's walk and Finder's Files list skip it.
    static let deleteStagingPrefix = ".orihon-delete-"

    // MARK: A new folder

    /// The name a new folder gets for what the owner typed, or `nil` if it cannot be one:
    /// trimmed of surrounding space, not empty, not `__MACOSX`, at most 255 bytes, and
    ///
    /// - not beginning with a period, by scalar: the scanner's own test is by character and
    ///   takes a period joined to a combining mark for a visible name, but its first byte is a
    ///   period, so Finder on a Mac would hide the folder;
    /// - not beginning with a combining mark, which would join whatever is written before it;
    /// - holding no "/", no ":" (which Finder shows as "/"), and no control, format or line
    ///   separator character: a line break in a name cannot be written to the favorites file,
    ///   and a direction override makes the card that asks before a deletion show a name that
    ///   is not the folder's.
    public static func validName(_ proposed: String) -> String? {
        let name = proposed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = name.unicodeScalars.first, name.utf8.count <= 255, LibraryScanner.isListed(name: name),
              first != ".", !isCombiningMark(first),
              !name.unicodeScalars.contains(where: { $0 == "/" || $0 == ":" || isUnprintable($0) })
        else { return nil }
        return name
    }

    private static func isCombiningMark(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark: true
        default: false
        }
    }

    private static func isUnprintable(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator: true
        default: false
        }
    }

    /// Makes an empty folder called `proposed` (as `validName` gives it) in `parent`, a folder of
    /// the library, and returns it. Fails with `nameTaken` rather than touch what is there.
    public func createFolder(named proposed: String, in parent: URL) throws -> URL {
        guard let name = Self.validName(proposed) else { throw Failure.invalidName }
        try Self.checkIsLibraryFolder(parent, in: library)
        guard let parentPath = path(of: parent) else { throw Failure.destinationNotAFolder }
        // With the name's own bytes, as typed (see the type's description).
        let folder = systemPath(parentPath) + "/" + name
        let result = folder.withCString { mkdir($0, 0o755) }
        guard result == 0 else {
            if errno == EEXIST { throw Failure.nameTaken }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return URL(fileURLWithPath: folder, isDirectory: true)
    }

    // MARK: Moving

    /// Moves `folder`, a folder inside the library, into `destination`, the library or a folder
    /// of it, and returns where it is now. It keeps its name, or takes "Name 2", "Name 3", …
    /// when that is taken there, so nothing is replaced; the caller can tell by the name.
    ///
    /// The move is one rename, so the folder is in the one place or the other and never in both
    /// or neither. What the app remembers about the folder by its path (places, favorites) is
    /// the caller's to move (`BookSettingsStore.moveSettings`, `FavoritesStore.moveFavorites`).
    public func move(_ folder: URL, into destination: URL) throws -> URL {
        let folderPath = try pathOfFolderInside(folder)
        try Self.checkIsLibraryFolder(destination, in: library)
        guard let destinationPath = path(of: destination) else { throw Failure.destinationNotAFolder }
        guard !BookID.isPath(destinationPath, atOrBelow: folderPath) else { throw Failure.intoItself }
        guard (PathNames.parent(of: folderPath) ?? "") != destinationPath else { throw Failure.alreadyThere }
        let checked = systemPath(folderPath)
        // Under the name as it is stored, whichever way the caller spelled it.
        let stored = try? URL(fileURLWithPath: checked, isDirectory: true).resourceValues(forKeys: [.nameKey]).name
        guard let name = stored ?? PathNames.of(folderPath).last else { throw Failure.notAFolderOfTheLibrary }
        let moved = try Self.renameToFreeName(atPath: checked, named: name, inFolderAtPath: systemPath(destinationPath))
        return URL(fileURLWithPath: moved, isDirectory: true)
    }

    // MARK: Deleting

    /// Deletes `folder`, a folder inside the library, with everything in it. This cannot be
    /// undone; the app asks first.
    ///
    /// The folder leaves the library in one step, by a rename to a hidden name at the top of the
    /// library, and is removed from there, so the library never shows a folder half deleted. If
    /// the removal is cut short, by an error (`deletionUnfinished`) or by the app being stopped,
    /// what is left is hidden and `removeStaleStaging` finishes the job.
    ///
    /// Does file I/O that can take long for a large folder; call it off the main thread.
    public func delete(_ folder: URL) throws {
        let folderPath = try pathOfFolderInside(folder)
        let checked = systemPath(folderPath)
        let staging = library.path + "/" + Self.deleteStagingPrefix + UUID().uuidString
        do {
            try Self.renameExclusive(atPath: checked, toPath: staging)
        } catch let error as POSIXError where error.code == .EPERM {
            // The folder itself may carry a Mac's "locked" mark, which refuses a rename as it
            // does a removal (see `removeTree`). The owner confirmed deleting this folder, so
            // its mark is cleared for that; if it still cannot leave the library (the shelf it
            // is in carries the mark too, and was not what was confirmed), it stays as it was,
            // mark and all.
            let marks = Self.clearLockedMark(atPath: checked)
            do {
                try Self.renameExclusive(atPath: checked, toPath: staging)
            } catch {
                if let marks { _ = checked.withCString { lchflags($0, marks) } }
                throw error
            }
        }
        do {
            try Self.removeTree(atPath: staging)
        } catch {
            throw Failure.deletionUnfinished
        }
    }

    /// Finishes deletions that were cut short: removes every delete staging folder in `library`.
    /// Only for when no deletion is running.
    public static func removeStaleStaging(in library: URL) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: library.path) else { return }
        for name in names where name.hasPrefix(deleteStagingPrefix) {
            try? removeTree(atPath: library.path + "/" + name)
        }
    }

    /// Removes what is at `path` with everything in it: a delete staging folder, already out of
    /// the library, holding only what the owner confirmed deleting.
    ///
    /// A file or folder can carry the mark a Mac sets with "Locked" in its Info window (the
    /// user-immutable flag, or the append-only one beside it), and the mark travels with a copy,
    /// an import's included until 2026-11-27. Such a file cannot be removed and nothing can be
    /// removed from such a folder, so the removal stops there, every time it is tried: a review
    /// found a folder with one locked file left hidden and half deleted for good. When the
    /// removal fails, the marks are therefore cleared throughout what is being removed, and it
    /// is done once more. Nothing else is changed to force a removal: a folder that may not be
    /// written to still stops it.
    static func removeTree(atPath path: String) throws {
        do {
            try FileManager.default.removeItem(atPath: path)
        } catch {
            clearLockedMarks(inTreeAtPath: path)
            try FileManager.default.removeItem(atPath: path)
        }
    }

    /// The flags that keep a file from being removed or renamed, and a folder from being changed,
    /// which the file's owner may set and clear.
    private static let lockedMarks = UInt32(UF_IMMUTABLE | UF_APPEND)

    /// Clears the "locked" mark of what is at `path` itself, a link's own and not its target's,
    /// and returns the flags it had, to put back if need be. Does nothing and returns `nil` when
    /// it carries none.
    @discardableResult
    static func clearLockedMark(atPath path: String) -> UInt32? {
        var status = stat()
        guard path.withCString({ lstat($0, &status) }) == 0, status.st_flags & lockedMarks != 0,
              path.withCString({ lchflags($0, status.st_flags & ~lockedMarks) }) == 0
        else { return nil }
        return status.st_flags
    }

    /// Clears the "locked" mark of everything at and below `path`, and of nothing else. Walked
    /// with `fts`, which reports every name (a Foundation listing drops `._*` names), each
    /// folder before what it holds, and never goes through a link. Two things inside the tree
    /// are left as they are, because changing them would reach outside it (an independent
    /// review, 2026-11-27): a file with another hard link, whose mark is the other name's too,
    /// and anything on another volume mounted inside. Neither can arise in an app's Documents;
    /// if one did, the removal would stay unfinished, as before.
    private static func clearLockedMarks(inTreeAtPath path: String) {
        guard let root = strdup(path) else { return }
        defer { free(root) }
        guard let walk = fts_open([root, nil], FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else { return }
        defer { fts_close(walk) }
        var volume: dev_t?
        while let entry = fts_read(walk) {
            switch Int32(entry.pointee.fts_info) {
            case FTS_D, FTS_F, FTS_SL, FTS_SLNONE, FTS_DEFAULT:
                guard let status = entry.pointee.fts_statp?.pointee else { continue }
                // The first entry is `path` itself.
                if volume == nil { volume = status.st_dev }
                let isSharedFile = Int32(entry.pointee.fts_info) == FTS_F && status.st_nlink > 1
                guard status.st_dev == volume, !isSharedFile, status.st_flags & lockedMarks != 0 else { continue }
                _ = lchflags(entry.pointee.fts_path, status.st_flags & ~lockedMarks)
            default:
                // A folder on the way back up, or something that could not be read.
                continue
            }
        }
    }

    // MARK: Checks shared with the importer

    /// `url`'s path below the library by its spelling, `""` for the library itself; `nil` when it
    /// is neither the library nor inside it.
    func path(of url: URL) -> String? {
        BookID.relativePath(ofPath: url.path, inDocumentsSpelled: BookID.spellings(of: library))
    }

    /// Where the system finds the folder at a path below the library that has passed the
    /// checks: the library's own path and the checked path, as a string. What is renamed, removed
    /// or made is always this, never the URL the caller gave: that one may hold ".." or a link,
    /// and what the checks saw of it rests on how Foundation tidies a path. A string and not a
    /// URL, because a name appended to a URL comes out decomposed (see the type's description).
    private func systemPath(_ path: String) -> String {
        path.isEmpty ? library.path : library.path + "/" + path
    }

    /// Of several folders by their paths below the library, the positions of those to act on:
    /// each folder once, and none that lies inside another of them, since it goes with that one.
    public static func outermost(of paths: [String]) -> [Int] {
        var kept: [Int] = []
        for (index, path) in paths.enumerated() {
            let isInsideAnother = paths.enumerated().contains { other, otherPath in
                other != index && BookID.isPath(path, atOrBelow: otherPath) && (path != otherPath || other < index)
            }
            if !isInsideAnother { kept.append(index) }
        }
        return kept
    }

    /// The path below the library of a folder that is inside it, not the library itself, and
    /// that browsing reaches.
    private func pathOfFolderInside(_ folder: URL) throws -> String {
        guard let path = path(of: folder), !path.isEmpty, LibraryScanner().reachesFolder(atPath: path, in: library) else {
            throw Failure.notAFolderOfTheLibrary
        }
        return path
    }

    /// Throws `destinationNotAFolder` unless `folder` is `library` or a folder inside it that
    /// browsing reaches. Returns where the system finds the folder, built from the library's
    /// path and the checked names as `systemPath` builds it: what is then put into the folder
    /// goes there, never to the URL the caller gave.
    @discardableResult
    static func checkIsLibraryFolder(_ folder: URL, in library: URL) throws -> String {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: library.path, isDirectory: &isDirectory), isDirectory.boolValue,
              let path = BookID.relativePath(ofPath: folder.path, inDocumentsSpelled: BookID.spellings(of: library)),
              path.isEmpty || LibraryScanner().reachesFolder(atPath: path, in: library)
        else { throw Failure.destinationNotAFolder }
        return LibraryFolders(library: library).systemPath(path)
    }

    /// Renames what is at `itemPath` to the first free name among "Name", "Name 2", "Name 3", …
    /// in the folder at `folderPath`, and returns where it is now. An exclusive rename makes the
    /// check and the move one step, so what is already there is never replaced. The vault
    /// restores a folder the same way; the two packages share no code by design.
    static func renameToFreeName(atPath itemPath: String, named name: String, inFolderAtPath folderPath: String) throws -> String {
        var attempt = 1
        while true {
            let target = folderPath + "/" + (attempt == 1 ? name : "\(name) \(attempt)")
            do {
                try renameExclusive(atPath: itemPath, toPath: target)
                return target
            } catch let error as POSIXError where error.code == .EEXIST {
                attempt += 1
            }
        }
    }

    /// Renames what is at `itemPath` to `targetPath`, failing with `EEXIST` if anything is there.
    /// The paths go to the system with their own bytes, so the target's name is stored exactly
    /// as it is spelled here (see the type's description).
    static func renameExclusive(atPath itemPath: String, toPath targetPath: String) throws {
        let result = itemPath.withCString { from in
            targetPath.withCString { to in
                renamex_np(from, to, UInt32(RENAME_EXCL))
            }
        }
        guard result == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}

// MARK: - What is remembered by path

extension BookID {
    /// The ID a book has once the folder at `oldPath` has become the folder at `newPath`: the
    /// same place below the new folder. `nil` for a book that is not that folder or inside it.
    public static func rePathed(_ id: String, fromFolderAt oldPath: String, to newPath: String) -> String? {
        guard let path = folderPath(of: id), let below = PathNames.path(path, below: oldPath) else { return nil }
        return folder(relativePath: joined(newPath, below))
    }
}

extension BookSettingsStore {
    /// Moves what is remembered about the folder at `oldPath` and every book below it to
    /// `newPath`, where the folder has been moved: each book keeps its place, options and date.
    /// An entry already under `newPath` is replaced: the folder was not there before the move, so
    /// such an entry is one left by a folder long gone.
    public func moveSettings(fromFolderAt oldPath: String, to newPath: String) {
        let moving = settings(atOrBelow: oldPath)
        removeSettings { BookID.isFolderBook($0, atOrBelow: oldPath) || BookID.isFolderBook($0, atOrBelow: newPath) }
        for (bookID, settings) in moving {
            guard let moved = BookID.rePathed(bookID, fromFolderAt: oldPath, to: newPath) else { continue }
            save(settings, forBookID: moved)
        }
    }
}

extension FavoritesStore {
    /// Moves the favorites of the folder at `oldPath` and of everything below it to `newPath`,
    /// where the folder has been moved, each keeping when it was added. A favorite already
    /// under `newPath` is replaced, as a settings entry there is.
    public func moveFavorites(fromFolderAt oldPath: String, to newPath: String) {
        let moving = entries(atOrBelow: oldPath)
        removeFavorites { BookID.isFolderBook($0, atOrBelow: oldPath) || BookID.isFolderBook($0, atOrBelow: newPath) }
        insert(moving.compactMap { entry in
            BookID.rePathed(entry.bookID, fromFolderAt: oldPath, to: newPath).map { FavoriteEntry(bookID: $0, added: entry.added) }
        })
    }
}
