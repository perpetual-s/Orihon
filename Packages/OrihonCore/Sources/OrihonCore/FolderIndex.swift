import Foundation

/// Every folder below a folder's own subfolders, by path, so a search of a listing can also find
/// what lies further down: a library often keeps works inside category and author folders
/// (`<category>/<author>/<work>`), which a search of the top folder's own names never reaches.
///
/// It holds folder names only, never a file name, a date or a cover, and lives in memory only.
/// It is found by one walk of the tree (`walk`) that follows the scanner's rules: hidden names and
/// `__MACOSX` are left out, symbolic links are never followed, and a folder that cannot be read is
/// kept but not looked into. Nothing is counted, moved or deleted on the strength of it; it only
/// says which folders exist, so a plain directory read is enough.
public struct FolderIndex: Sendable {
    /// A folder two or more levels below the walked folder.
    public struct Folder: Sendable {
        /// Its path below the walked folder, `/`-separated, each name as read from disk.
        public let path: String
        /// The search key of its own name, the path's last component.
        fileprivate let key: LibrarySearch.Key
    }

    /// The folders a search shows, at most the number asked for.
    public struct Matches: Sendable {
        /// In the index's order.
        public let folders: [Folder]
        /// More folders matched than `folders` holds.
        public let isCapped: Bool
    }

    /// How many folders one walk may find, at every depth together. Each found folder is read
    /// once to find what it holds, so this bounds the walk's cost and the index's memory. Measured
    /// in a debug build on a Mac (2026-11-27), 5,483 folders holding 150 pages each took 0.35 to
    /// 0.43 s to walk, so the bound would take about 1.5 s there, by estimate, and longer on a
    /// phone; it is several times the thousands of folders a large library has.
    public static let folderLimit = 20_000

    /// How many levels below the walked folder a walk goes. A deep library's shelves are six
    /// levels below Documents (`<library>/<category>/<author>/<series>/<volume>/<extras>`); folders nested
    /// further are rare, and their paths would no longer fit a cell's title.
    public static let depthLimit = 8

    /// The walked folder's path below Documents, `""` for Documents itself.
    public let rootPath: String
    /// Each folder before the folders inside it, siblings in natural name order, which is natural
    /// order of their paths, one name at a time. The walked folder's own subfolders are not here:
    /// its listing shows them already, so a search never shows one twice.
    public private(set) var folders: [Folder]
    /// True when a bound stopped the walk before it found every folder: more than `folderLimit`,
    /// or folders deeper than `depthLimit`.
    public let isCut: Bool

    /// An index that holds nothing, as when nothing has been found yet.
    public init(rootPath: String) {
        self.init(rootPath: rootPath, folders: [], isCut: false)
    }

    private init(rootPath: String, folders: [Folder], isCut: Bool) {
        self.rootPath = rootPath
        self.folders = folders
        self.isCut = isCut
    }

    /// `folder`'s path below Documents, as a listing of its parent would give it: the walked
    /// folder's path joined with the names as read from disk, so its book ID is the one
    /// favorites, saved places and the lock's purges know (`BookID.folder(relativePath:)`).
    public func relativePath(of folder: Folder) -> String {
        BookID.childPath(of: rootPath, named: folder.path)
    }

    /// The folders whose own name matches `search`, never their path, in the index's order, at
    /// most `limit`. Throws `CancellationError` if the calling task is cancelled meanwhile, so a
    /// search for a query no longer typed stops early.
    public func matches(_ search: LibrarySearch, limit: Int) throws -> Matches {
        guard !search.isEmpty else { return Matches(folders: [], isCapped: false) }
        var found: [Folder] = []
        for (offset, folder) in folders.enumerated() {
            if offset % 1_024 == 0 { try Task.checkCancellation() }
            guard search.matches(key: folder.key) else { continue }
            if found.count == limit { return Matches(folders: found, isCapped: true) }
            found.append(folder)
        }
        return Matches(folders: found, isCapped: false)
    }

    /// This index without the folder at `lockedPath` below Documents and everything inside it, for
    /// a folder just locked. Paths are compared by spelling, name by name (`PathNames`), since the
    /// folder is gone: composed and decomposed names are the same name, and a name that begins
    /// with a combining mark is still found below its parent. Everything goes when the walked
    /// folder itself is at or below it.
    public func removingFolder(atOrBelow lockedPath: String) -> FolderIndex {
        if BookID.isPath(rootPath, atOrBelow: lockedPath) { return FolderIndex(rootPath: rootPath) }
        // The locked folder's path below the walked folder, as the index's own paths are.
        guard let belowPath = rootPath.isEmpty ? lockedPath : PathNames.path(lockedPath, below: rootPath) else { return self }
        var index = self
        index.folders.removeAll { BookID.isPath($0.path, atOrBelow: belowPath) }
        return index
    }
}

extension FolderIndex {
    /// Walks the tree below `directory`, whose path below Documents is `rootPath`, a level at a
    /// time, so the bounds leave out the deepest and last folders rather than whole branches.
    ///
    /// Throws when `directory` itself cannot be read, and `CancellationError` when the calling
    /// task is cancelled; either way nothing is returned, so no half-walked index is ever used.
    /// Does file I/O; call it off the main thread.
    public static func walk(
        _ directory: URL, rootPath: String, folderLimit: Int = folderLimit, depthLimit: Int = depthLimit
    ) throws -> FolderIndex {
        let rootSystemPath = directory.withUnsafeFileSystemRepresentation { String(cString: $0!) }
        let rootNames = try sortedSubfolderNames(inFolderAt: rootSystemPath)
        var isCut = rootNames.count > folderLimit
        var nodes: [Node] = []
        for name in rootNames.prefix(folderLimit) {
            nodes.append(Node(name: name, depth: 1, systemPath: rootSystemPath + "/" + name))
        }
        let rootCount = nodes.count

        var next = 0
        while next < nodes.count {
            try Task.checkCancellation()
            let index = next
            next += 1
            let room = folderLimit - nodes.count
            if nodes[index].depth >= depthLimit || room == 0 {
                // Nothing more can be kept below this folder; it is looked into only to tell
                // whether a bound leaves something out, until one is known to.
                if !isCut, hasSubfolder(inFolderAt: nodes[index].systemPath) { isCut = true }
                if isCut && room == 0 { break }
                continue
            }
            // A folder that cannot be read stays in the index, as its parent's listing shows it.
            guard let names = try? sortedSubfolderNames(inFolderAt: nodes[index].systemPath) else { continue }
            if names.count > room { isCut = true }
            let first = nodes.count
            for name in names.prefix(room) {
                nodes.append(Node(name: name, depth: nodes[index].depth + 1, systemPath: nodes[index].systemPath + "/" + name))
            }
            nodes[index].children = first..<nodes.count
        }

        return FolderIndex(rootPath: rootPath, folders: try preorder(nodes, rootCount: rootCount), isCut: isCut)
    }

    /// A folder found by the walk. Found a level at a time, each folder's subfolders together.
    private struct Node {
        let name: String
        /// 1 for the walked folder's own subfolders.
        let depth: Int
        /// Where to read it, for the walk only.
        let systemPath: String
        /// Its subfolders' places in the walk's list, once read.
        var children: Range<Int> = 0..<0
    }

    /// The nodes two or more levels down, each before its subfolders: natural order of paths.
    private static func preorder(_ nodes: [Node], rootCount: Int) throws -> [Folder] {
        var folders: [Folder] = []
        folders.reserveCapacity(max(0, nodes.count - rootCount))
        var stack: [(node: Int, parentPath: String?)] = (0..<rootCount).reversed().map { ($0, nil) }
        var visited = 0
        while let (index, parentPath) = stack.popLast() {
            if visited % 1_024 == 0 { try Task.checkCancellation() }
            visited += 1
            let node = nodes[index]
            let path = parentPath.map { $0 + "/" + node.name } ?? node.name
            if node.depth >= 2 {
                folders.append(Folder(path: path, key: LibrarySearch.key(for: node.name)))
            }
            for child in node.children.reversed() {
                stack.append((child, path))
            }
        }
        return folders
    }

    /// The visible subfolders directly in the folder at `path`, each name as stored on disk, in
    /// natural order. Throws when the folder cannot be read.
    private static func sortedSubfolderNames(inFolderAt path: String) throws -> [String] {
        var names: [String] = []
        try forEachSubfolder(inFolderAt: path) { name in
            names.append(name)
            return true
        }
        return names.sorted(by: naturallyPrecedes)
    }

    /// Whether the folder at `path` holds a visible subfolder; false when it cannot be read.
    private static func hasSubfolder(inFolderAt path: String) -> Bool {
        var found = false
        try? forEachSubfolder(inFolderAt: path) { _ in
            found = true
            return false
        }
        return found
    }

    /// Calls `body` with the name of each visible subfolder directly in the folder at `path`
    /// until it returns false.
    ///
    /// Uses `readdir`, which reports each entry's type with its name: a folder of 300 pages costs
    /// one read of the folder and nothing per page, where Foundation's listing makes a URL and
    /// fetches values for every page (ten times slower over 5,000 books of 150 pages, measured on
    /// a Mac). `lstat`, which never follows a link, is asked only where the file system does not
    /// report the type. A name that is not valid UTF-8 is passed over: it could not be found again
    /// by its path.
    private static func forEachSubfolder(inFolderAt path: String, _ body: (String) -> Bool) throws {
        // Opened without following a link at its own name: a folder the parent's read reported as
        // a folder, and that was replaced by a link before this read, is not listed through it.
        let descriptor = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw currentPOSIXError() }
        guard let stream = fdopendir(descriptor) else {
            let error = currentPOSIXError()
            close(descriptor)
            throw error
        }
        defer { closedir(stream) }
        let nameOffset = MemoryLayout<dirent>.offset(of: \dirent.d_name)!
        while true {
            errno = 0
            guard let entry = readdir(stream) else {
                if errno != 0 { throw currentPOSIXError() }
                return
            }
            let type = entry.pointee.d_type
            // Links report themselves, so a link to a folder is never followed.
            guard type == DT_DIR || type == DT_UNKNOWN else { continue }
            let nameBytes = UnsafeRawBufferPointer(start: UnsafeRawPointer(entry) + nameOffset, count: Int(entry.pointee.d_namlen))
            let name = String(decoding: nameBytes, as: UTF8.self)
            // Decoding replaces invalid sequences, so a lossless round trip means valid UTF-8.
            guard name.utf8.elementsEqual(nameBytes), LibraryScanner.isListed(name: name) else { continue }
            if type == DT_UNKNOWN {
                var info = stat()
                guard lstat(path + "/" + name, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { continue }
            }
            if !body(name) { return }
        }
    }

    private static func currentPOSIXError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
