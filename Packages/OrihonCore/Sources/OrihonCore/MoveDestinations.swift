import Foundation

/// Which folders a screen offers as the destination of a move, worked out from paths alone, so a
/// picker can ask it for each of thousands of rows without touching the disk. It follows what
/// `LibraryFolders.move` refuses: a folder moved into itself or into a folder inside it
/// (`intoItself`), and one moved into the folder it is already in (`alreadyThere`).
///
/// Paths are below the library, `""` for the library itself, as `BookID.folderPath` gives them.
/// Names are compared as Swift compares strings, so a composed and a decomposed spelling are the
/// same name, and name by name (`PathNames`), so "Vol 1" does not hold "Vol 10".
public struct MoveDestinations: Sendable {
    private let moving: Set<String>
    /// The folders the moving folders are in now.
    private let parents: Set<String>

    public init(movingFoldersAt paths: [String]) {
        self.init(movingFoldersAt: paths, booksIn: [])
    }

    /// For locked books and the folders of their arrangement (`LockedFolders`), whose paths are
    /// built the same way, `""` being the top of the locked books: `bookFolders` are the folders
    /// the books being moved lie in now. A book holds nothing, so it never keeps a folder from
    /// being a destination; it only counts where it already is.
    public init(movingFoldersAt paths: [String], booksIn bookFolders: [String]) {
        moving = Set(paths)
        parents = Set(paths.map { PathNames.parent(of: $0) ?? "" }).union(bookFolders)
    }

    /// Whether the folder at `path` can be browsed into and moved into: it is neither one of the
    /// folders being moved nor inside one. The library itself always can.
    public func canHold(_ path: String) -> Bool {
        guard !path.isEmpty else { return true }
        var atOrAbove = ""
        for name in PathNames.of(path) {
            atOrAbove = BookID.childPath(of: atOrAbove, named: name)
            if moving.contains(atOrAbove) { return false }
        }
        return true
    }

    /// Whether moving into the folder at `path` would move anything: it can hold the folders, and
    /// it is not where every one of them, and every book, already is.
    public func canMove(into path: String) -> Bool {
        guard !parents.isEmpty, canHold(path) else { return false }
        return parents.count > 1 || !parents.contains(path)
    }
}
