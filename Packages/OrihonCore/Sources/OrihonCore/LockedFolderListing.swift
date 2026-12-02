import Foundation

/// One thing a listing of a locked folder shows: a folder of the arrangement, or a book.
public enum LockedListingEntry: Equatable, Sendable {
    /// A folder directly in the listed one, by its path; `name` is its last name.
    case folder(path: String, name: String)
    /// A book. `title` is what its cell says: its own name in a listing, and in a search's
    /// results the folders between the listed one and the book, then its name, so that two
    /// volumes of different series found together can be told apart.
    case book(LockedBookPlace, title: String)
}

extension LockedArrangement {
    /// What a listing of `folder` (`""` for the top) shows, in `order`: the folders and books lying
    /// directly in it, the folder's own pages first, as the library shows a shelf's.
    ///
    /// While `query` is not blank, the folders directly in it whose name matches and every book at
    /// or below it whose title below the folder matches, in one flat list: a search finds a book
    /// wherever it lies. The title is taken below the folder, so a search inside a series does not
    /// match every volume by the series' own name.
    ///
    /// A folder is dated and counted as read by the newest of the books at or below it, as a
    /// visible shelf counts its most recently opened book; a folder holding no book has neither,
    /// and sorts after the rest. `date` and `lastRead` are asked only when `order` sorts by them.
    public func listing(
        of folder: String, matching query: String, order: LibraryOrder,
        date: (LockedBookKey) -> Date?, lastRead: (LockedBookKey) -> Date?
    ) -> [LockedListingEntry] {
        let search = LibrarySearch(query)
        let folderEntries = folders(in: folder)
            .filter { search.matches($0) }
            .map { LockedListingEntry.folder(path: LockedFolders.path(of: $0, in: folder), name: $0) }
        let bookEntries = search.isEmpty
            ? books(in: folder).map { LockedListingEntry.book($0, title: $0.name) }
            : books(atOrBelow: folder).compactMap { book -> LockedListingEntry? in
                let title = Self.title(of: book, below: folder)
                return search.matches(title) ? .book(book, title: title) : nil
            }
        let ownPages = bookEntries.filter { Self.isOwnPages($0, of: folder) }
        let rest = folderEntries + bookEntries.filter { !Self.isOwnPages($0, of: folder) }

        func newest(_ dates: (LockedBookKey) -> Date?, of entry: LockedListingEntry) -> Date? {
            switch entry {
            case .folder(let path, _): books(atOrBelow: path).compactMap { dates($0.key) }.max()
            case .book(let book, _): dates(book.key)
            }
        }
        let nameRanks = LibraryOrder.nameRanks(of: rest.map(\.title))
        let sorted = order.sorted(Array(rest.enumerated())) { indexed in
            LibrarySortKeys(
                nameRank: nameRanks[indexed.offset], addedRank: indexed.offset,
                date: order.key == .date ? newest(date, of: indexed.element) : nil,
                lastRead: order.key == .lastRead ? newest(lastRead, of: indexed.element) : nil)
        }.map(\.element)
        return ownPages + sorted
    }

    /// The names of the folders directly in `folder`, in natural name order (Finder's): the rows
    /// of the picker a move chooses its destination in.
    public func folderNamesByName(in folder: String) -> [String] {
        folders(in: folder).sorted(by: naturallyPrecedes)
    }

    /// The books whose covers a cell for `folder` shows: its own pages first when it has them,
    /// as a visible shelf's cover is its first book, then the other books at or below it, at most
    /// `limit` in all.
    public func coverBooks(of folder: String, limit: Int) -> [LockedBookPlace] {
        let below = books(atOrBelow: folder)
        let own = below.filter { $0.folder == folder && $0.isOwnPages }
        return Array((own + below.filter { !($0.folder == folder && $0.isOwnPages) }).prefix(limit))
    }

    /// `book`'s title as seen from `folder`, which holds it: the names below the folder, then its
    /// own, or for the folder's own pages the folder's name.
    static func title(of book: LockedBookPlace, below folder: String) -> String {
        let names = book.pathNames
        let depth = folder.isEmpty ? 0 : PathNames.of(folder).count
        let below = names.dropFirst(depth)
        return below.isEmpty ? book.name : below.joined(separator: " › ")
    }

    private static func isOwnPages(_ entry: LockedListingEntry, of folder: String) -> Bool {
        if case .book(let book, _) = entry { return book.folder == folder && book.isOwnPages }
        return false
    }
}

extension LockedListingEntry {
    /// What the entry is called in its listing.
    public var title: String {
        switch self {
        case .folder(_, let name): name
        case .book(_, let title): title
        }
    }
}
