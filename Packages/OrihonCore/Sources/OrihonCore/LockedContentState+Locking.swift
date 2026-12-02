import Foundation

/// Per-book settings and favorites of visible folders, as the UserDefaults stores hold them:
/// settings by `folder:` book ID, favorites with when each was added.
public struct VisibleBookState: Equatable, Sendable {
    public var settings: [String: BookSettings]
    public var favorites: [FavoriteEntry]

    public init(settings: [String: BookSettings] = [:], favorites: [FavoriteEntry] = []) {
        self.settings = settings
        self.favorites = favorites
    }
}

/// How state crosses the vault's boundary when a folder is locked or its lock is removed.
///
/// Locking moves what the visible stores hold at or below the folder into the record, after
/// which the app deletes it there, so nothing outside the vault names the locked folder (the
/// lock's leak checklist). Removing a lock is the mirror image: the item's state goes back to the
/// restored folder's path, whatever name the vault had to give it, and the record forgets the
/// item. A favorite keeps the time it was added both ways, so it keeps its place in Favorites.
extension LockedContentState {
    /// Takes in the folder at `folderPath` (below Documents), now vault item `itemID`, from
    /// `visible`, which may hold anything; only what is at or below the folder is taken.
    /// `bookDirectories` are the item's books: a settings entry of anything else has nothing to
    /// describe. A favorite of any folder is taken, a shelf's included. Where the folder lay is
    /// remembered too, for putting it back (`origin(of:)`).
    public mutating func takeIn(
        lockOfFolderAt folderPath: String, intoItem itemID: UUID, bookDirectories: Set<String>, visible: VisibleBookState
    ) {
        recordOrigin(of: itemID, lockedFromFolderAt: folderPath)
        for (bookID, settings) in visible.settings {
            guard let directory = Self.directory(of: bookID, inFolderAt: folderPath), bookDirectories.contains(directory)
            else { continue }
            save(settings, for: LockedBookKey(itemID: itemID, directory: directory))
        }
        for favorite in visible.favorites {
            guard let directory = Self.directory(of: favorite.bookID, inFolderAt: folderPath) else { continue }
            addFavorite(LockedBookKey(itemID: itemID, directory: directory), at: favorite.added)
        }
    }

    /// Gives back everything about `itemID`, whose folder was restored at `folderPath`, and
    /// forgets the item. Favorites come back in the order they were added, a favorite of the old
    /// list dated so it shows nothing of its locked neighbours
    /// (`FavoritesStore.visibleDate(ofReturning:)`).
    public mutating func giveBack(item itemID: UUID, restoredAt folderPath: String) -> VisibleBookState {
        var visible = VisibleBookState()
        for (key, settings) in books where key.itemID == itemID {
            visible.settings[BookID.folder(relativePath: BookID.joined(folderPath, key.directory))] = settings
        }
        visible.favorites = FavoriteEntry.inOrderAdded(favorites.compactMap { key, added in
            key.itemID == itemID
                ? FavoriteEntry(
                    bookID: BookID.folder(relativePath: BookID.joined(folderPath, key.directory)),
                    added: FavoritesStore.visibleDate(ofReturning: added))
                : nil
        })
        removeItems([itemID])
        return visible
    }

    private static func directory(of bookID: String, inFolderAt folderPath: String) -> String? {
        BookID.folderPath(of: bookID).flatMap { LockedBookKey.directory(ofPath: $0, inFolderAt: folderPath) }
    }
}
