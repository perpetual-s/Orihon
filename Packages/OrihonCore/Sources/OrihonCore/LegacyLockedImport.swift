import Foundation

/// What builds before the vault kept a record left in UserDefaults about locked books: settings
/// under `book.vault:<item>:<index>` keys and favorites as `vault:<item>:<index>` entries in the
/// old favorites list, where `<index>` is the book's first file in the item.
///
/// It is moved into the record at the first unlock after upgrading and then deleted from
/// UserDefaults (`BookSettingsStore.removeLegacyLockedSettings()`,
/// `FavoritesStore.removeLegacyList()`), record first, so an interrupted import loses nothing
/// and simply runs again.
public struct LegacyLockedState: Equatable, Sendable {
    /// By the old book ID.
    public var settings: [String: BookSettings]
    /// The old book IDs, timed by their place in the old list (`FavoritesStore.legacyLockedFavorites()`).
    public var favorites: [FavoriteEntry]

    public init(settings: [String: BookSettings], favorites: [FavoriteEntry]) {
        self.settings = settings
        self.favorites = favorites
    }

    public var isEmpty: Bool {
        settings.isEmpty && favorites.isEmpty
    }
}

extension LockedContentState {
    /// Merges what earlier builds kept. `firstFileDirectories[item][index]` is the directory of
    /// the book whose first file has that index, as the vault lists the item now.
    ///
    /// What the record already has wins, so importing again (after an import interrupted between
    /// saving the record and deleting the old entries) changes nothing. An entry naming no book of
    /// a listed item, because the item is gone or damaged, is dropped, and its old copy is then
    /// deleted with the rest. That is deliberate: the import runs once, an item damaged at that
    /// moment cannot be read to say which book an index was, carrying unmapped entries would add a
    /// permanent field to the record for a book that is in practice gone, and leaving the old
    /// `vault:` keys in UserDefaults instead would keep a trace outside the vault.
    public mutating func importLegacy(_ legacy: LegacyLockedState, firstFileDirectories: [UUID: [Int: String]]) {
        func key(of legacyID: String) -> LockedBookKey? {
            guard let (itemID, index) = BookID.legacyLockedBook(of: legacyID),
                  let directory = firstFileDirectories[itemID]?[index]
            else { return nil }
            return LockedBookKey(itemID: itemID, directory: directory)
        }
        for (legacyID, settings) in legacy.settings {
            if let key = key(of: legacyID), self.settings(for: key) == nil {
                save(settings, for: key)
            }
        }
        for favorite in legacy.favorites {
            if let key = key(of: favorite.bookID) {
                addFavorite(key, at: favorite.added)
            }
        }
    }
}
