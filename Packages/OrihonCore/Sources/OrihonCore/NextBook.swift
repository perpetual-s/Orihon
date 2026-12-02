import Foundation

/// Which book follows the one open in the reader, so the reader can offer it at the book's last
/// screen (docs/design.md, "Continuing to the next book"): the next book in reading order of the
/// folder tree, each folder's subfolders in natural name order, the order of a series, whatever
/// sort the library is showing.
///
/// What counts as a book here is a folder that is a book, or a shelf with pages of its own, which
/// counts by those pages: the owner's volumes keep colour pages in a folder inside them, and such a
/// volume must neither be passed over nor end the reading. A shelf's own pages continue into it;
/// a book continues to the next book beside it; when the folders beside it run out, reading
/// carries on beside the folder that holds them only if that folder has pages of its own (a
/// volume with extras). A folder that only groups (a series, a category) ends the reading, and
/// Documents is never climbed out of. Folders that are not books (shelves with no pages of their
/// own, folders that cannot be listed, folders with nothing to read) are passed over, not
/// browsed into.
///
/// A visible book continues only to a visible book and a locked one only to a locked one. Nothing
/// wraps around.
public enum NextBookRule {
    /// How many folders are looked at on each level before giving up on it. Telling a book from a
    /// shelf lists the folder, and a shelf can hold thousands, so a long run of folders that are
    /// not books ends that level's search rather than reading the whole shelf.
    public static let searchLimit = 20

    /// One listing of a folder, as far as the rule needs it.
    public struct Listing: Sendable {
        /// Its subfolders' names, in natural order.
        public let subfolders: [String]
        /// Whether images lie directly in it: a folder with them is a volume, one without them
        /// only groups what is inside it.
        public let hasOwnPages: Bool

        public init(subfolders: [String], hasOwnPages: Bool) {
            self.subfolders = subfolders
            self.hasOwnPages = hasOwnPages
        }
    }

    /// The first of `candidates`, in order, in which `book` finds a book, trying at most
    /// `searchLimit` of them.
    public static func firstBook<Candidate, Book>(
        among candidates: some Sequence<Candidate>, book: (Candidate) -> Book?
    ) -> Book? {
        for candidate in candidates.prefix(searchLimit) {
            if let found = book(candidate) { return found }
        }
        return nil
    }

    /// The book after the one at `path`, folder names below Documents (`[]` is Documents itself,
    /// whose loose pages have none). `isShelf` says the open book is a shelf's own pages, as the
    /// library shows it; `listing` lists a folder, `nil` when it cannot be; `book` finds the book
    /// a folder counts as, `nil` for one that is not a book.
    ///
    /// A shelf's own pages first continue to the first book among its subfolders. Then, level by
    /// level, the first book among the folders after the one just left, climbing only while the
    /// folder left behind lies in a folder with pages of its own and that folder is not
    /// Documents. A book's own subfolders are never looked into: the library shows it as a book
    /// because it found nothing in them to read, so nothing there is offered either. Each level
    /// tries at most `searchLimit` folders.
    public static func book<Book>(
        after path: [String], isShelf: Bool, listing: ([String]) -> Listing?, book: ([String]) -> Book?
    ) -> Book? {
        guard !path.isEmpty else { return nil }
        if isShelf {
            guard let own = listing(path) else { return nil }
            if let inside = firstBook(among: own.subfolders.map({ path + [$0] }), book: book) {
                return inside
            }
        }
        var folder = path
        while let name = folder.last {
            let parent = Array(folder.dropLast())
            guard let siblings = listing(parent), let index = siblings.subfolders.firstIndex(of: name) else { return nil }
            if let beside = firstBook(among: siblings.subfolders[(index + 1)...].map({ parent + [$0] }), book: book) {
                return beside
            }
            guard !parent.isEmpty, siblings.hasOwnPages else { return nil }
            folder = parent
        }
        return nil
    }

    /// The locked book after `current` among `books`, every locked book in the vault's order:
    /// items in title order, each item's books in natural order of their directories, a directory
    /// before those inside it. `nil` when there is none, or `current` is not among them.
    ///
    /// The visible rule, over the vault's listing. A locked book is a directory with pages, so a
    /// directory with books below it and pages of its own is a volume with extras: its pages
    /// continue to the first book directly inside it, and when those run out reading carries on
    /// beside it. A directory with no pages of its own only groups: it is passed over, and the
    /// reading ends when the books inside it run out. Items stand side by side as folders do at
    /// the top of Documents: an item's top-level book, or the last book inside an item whose top
    /// level has pages of its own, continues to the next item that has a top-level book. The
    /// listing is in memory, so nothing here is bounded.
    public static func lockedBook(after current: LockedBookKey, among books: [LockedBookKey]) -> LockedBookKey? {
        guard let index = books.firstIndex(of: current) else { return nil }
        let item = books.filter { $0.itemID == current.itemID }
        let directories = Set(item.map(\.directory))
        let booksIn = { (parent: String) in item.filter { parentDirectory(of: $0.directory) == parent } }
        if let inside = booksIn(current.directory).first { return inside }
        var directory = current.directory
        while let parent = parentDirectory(of: directory) {
            let siblings = booksIn(parent)
            if let position = siblings.firstIndex(where: { $0.directory == directory }), position + 1 < siblings.count {
                return siblings[position + 1]
            }
            guard directories.contains(parent) else { return nil }
            directory = parent
        }
        // The item's top level, which has pages of its own: on to the next item that has some.
        return books[(index + 1)...].first { $0.itemID != current.itemID && $0.directory.isEmpty }
    }

    /// The directory holding `directory` inside its item; `nil` for the item's top folder (`""`).
    private static func parentDirectory(of directory: String) -> String? {
        guard !directory.isEmpty else { return nil }
        return PathNames.parent(of: directory) ?? ""
    }
}

extension LibraryScanner {
    /// The visible book that follows the book at `path` below `documents` (`NextBookRule`). A
    /// shelf with pages of its own is offered as those pages (`LibraryEntry.ownPagesBook`), under
    /// the shelf folder's ID, as the reader saves it. `nil` for the pages lying loose at the top
    /// of Documents, when the reading ends, when a folder on the way cannot be listed, and when
    /// the book is no longer where its path says.
    ///
    /// The open folder is read once to tell a book from a shelf's own pages, as the library tells
    /// them. Each level then costs one listing of the folder whose subfolders are tried and one
    /// look into each subfolder tried, at most `NextBookRule.searchLimit` a level; the levels are
    /// the shelf's own subfolders, if it is one, and one for each folder climbed out of, so at
    /// most one more than the depth of the path. Call it off the main thread.
    public func nextBook(afterBookAt path: String, in documents: URL) -> LibraryEntry? {
        let folder = { (components: [String]) in
            components.reduce(documents) { $0.appendingPathComponent($1, isDirectory: true) }
        }
        let components = PathNames.of(path).filter { !$0.isEmpty }
        guard !components.isEmpty, let open = entry(forFolder: folder(components)) else { return nil }
        let isShelf = if case .shelf = open.kind { true } else { false }
        return NextBookRule.book(
            after: components,
            isShelf: isShelf,
            listing: { components in
                guard let listing = try? folderListing(of: folder(components)) else { return nil }
                return NextBookRule.Listing(subfolders: listing.subfolders.map(\.name), hasOwnPages: !listing.pageURLs.isEmpty)
            },
            book: { components in entry(forFolder: folder(components))?.ownPagesBook }
        )
    }
}
