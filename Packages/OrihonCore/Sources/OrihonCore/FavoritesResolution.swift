import Foundation

/// A favorite as the Favorites tab shows it.
public enum Favorite: Hashable, Sendable {
    /// A visible book or shelf, by its path below Documents.
    case folder(relativePath: String)
    /// A locked book.
    case lockedBook(LockedBookKey)
    /// A directory inside a locked folder with books below it, shown as one cell that lists them.
    case lockedShelf(LockedBookKey)
}

/// What the vault lets the Favorites tab know about locked books right now.
public enum LockedBookListing: Sendable {
    /// The vault is locked, or its books could not be listed. Locked favorites are neither shown
    /// nor dropped: nothing about them may be on screen, and they still exist.
    case unavailable
    /// The vault is open and lists these books. `itemsWithNoListedBook` are items that exist
    /// but have no book among them: damaged ones, whose books cannot be listed, and ones that
    /// hold no book at all. Their favorites are kept, not shown, since the items still exist and
    /// removing a lock gives a favorite back to its folder.
    case listed(books: Set<LockedBookKey>, itemsWithNoListedBook: Set<UUID>)
}

/// Which favorites to show, in the order given (the order they were added), and which no longer
/// exist.
///
/// While the vault is locked, a locked favorite is not shown and leaves no trace in the result:
/// the list reads exactly as if it had never been added. That is the lock's promise that the
/// library shows no hint of locked content, applied to favorites.
public struct FavoritesResolution: Equatable, Sendable {
    public var shown: [Favorite] = []
    /// Favorites whose folder or locked book is gone, to be removed from their store quietly.
    public var gone: [String] = []

    /// `folderExists` says whether a folder favorite's path below Documents still exists. IDs
    /// of a kind this version does not know are kept but not shown.
    public static func resolve(
        _ bookIDs: [String],
        lockedBooks: LockedBookListing,
        folderExists: (String) -> Bool
    ) -> FavoritesResolution {
        var result = FavoritesResolution()
        let locked = LockedDirectories(lockedBooks)
        for id in bookIDs {
            if let path = BookID.folderPath(of: id) {
                if folderExists(path) {
                    result.shown.append(.folder(relativePath: path))
                } else {
                    result.gone.append(id)
                }
            } else if let key = BookID.lockedKey(of: id), let locked {
                switch locked.kind(of: key) {
                case .book: result.shown.append(.lockedBook(key))
                case .shelf: result.shown.append(.lockedShelf(key))
                case .gone: result.gone.append(id)
                case .unknown: break
                }
            }
        }
        return result
    }
}

/// The listed locked books grouped by item, to tell what a locked favorite is now.
private struct LockedDirectories {
    enum Kind {
        case book, shelf, gone
        /// In an item with no listed book: it may still exist.
        case unknown
    }

    private let books: Set<LockedBookKey>
    private let booksByItem: [UUID: [LockedBookKey]]
    private let itemsWithNoListedBook: Set<UUID>

    /// `nil` while the vault cannot say anything.
    init?(_ listing: LockedBookListing) {
        guard case .listed(let books, let itemsWithNoListedBook) = listing else { return nil }
        self.books = books
        self.itemsWithNoListedBook = itemsWithNoListedBook
        booksByItem = Dictionary(grouping: books, by: \.itemID)
    }

    /// The reading model applied inside the vault: a directory with a book below it is a shelf,
    /// even with pages of its own; one that is only a book is a book.
    func kind(of key: LockedBookKey) -> Kind {
        if itemsWithNoListedBook.contains(key.itemID) { return .unknown }
        if booksByItem[key.itemID, default: []].contains(where: { $0 != key && key.contains($0) }) { return .shelf }
        return books.contains(key) ? .book : .gone
    }
}
