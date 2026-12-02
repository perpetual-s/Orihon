import Foundation
import Observation
import OrihonCore

/// Every favorite, observable: visible ones from `FavoritesStore` in UserDefaults, locked ones
/// from the vault's record while it is open (`LockedContent`). Every view showing a star or the
/// Favorites tab updates when one is added, removed, or moved by a lock.
@MainActor
@Observable
final class Favorites {
    /// The visible favorites, oldest first; `folder:` IDs only, never titles of locked content.
    private(set) var visible: [FavoriteEntry]
    @ObservationIgnored private let store: FavoritesStore
    @ObservationIgnored private let lockedContent: LockedContent

    init(store: FavoritesStore = FavoritesStore(), lockedContent: LockedContent) {
        // Earlier builds kept one plain list; this keeps its order and runs once.
        store.upgradeLegacyList()
        self.store = store
        self.lockedContent = lockedContent
        visible = store.entries
    }

    /// Every favorite that may be known now, in the order added: the visible ones, and the
    /// locked ones only while the vault is open.
    var entries: [FavoriteEntry] {
        let locked = lockedContent.state.favorites.map { FavoriteEntry(bookID: BookID.locked($0.key), added: $0.value) }
        return locked.isEmpty ? visible : FavoriteEntry.inOrderAdded(visible + locked)
    }

    var bookIDs: [String] {
        entries.map(\.bookID)
    }

    func contains(_ bookID: String) -> Bool {
        if let key = BookID.lockedKey(of: bookID) { return lockedContent.state.isFavorite(key) }
        return visible.contains { $0.bookID == bookID }
    }

    /// A locked favorite can be changed only while the vault is open, which is the only time one
    /// is on screen.
    func toggle(_ bookID: String) {
        if let key = BookID.lockedKey(of: bookID) {
            lockedContent.update { state in
                if state.isFavorite(key) { state.removeFavorite(key) } else { state.addFavorite(key, at: Date()) }
            }
            return
        }
        if store.contains(bookID) { store.remove(bookID) } else { store.add(bookID) }
        reload()
    }

    /// The visible favorites at or below a folder about to be locked.
    func visibleEntries(atOrBelow relativePath: String) -> [FavoriteEntry] {
        store.entries(atOrBelow: relativePath)
    }

    /// Removes visible favorites: those of a folder now locked, or whose folder is gone. Locked
    /// favorites are kept in line with the vault by `AppModel`.
    func removeVisible(where matches: (String) -> Bool) {
        store.removeFavorites(whereBookID: matches)
        reload()
    }

    /// Moves the visible favorites of a folder that was moved, and of everything below it, to
    /// its new path, each keeping when it was added.
    func moveVisible(fromFolderAt oldPath: String, to newPath: String) {
        store.moveFavorites(fromFolderAt: oldPath, to: newPath)
        reload()
    }

    /// Adds back the favorites a removed lock gives back, in their old places.
    func insertVisible(_ entries: [FavoriteEntry]) {
        store.insert(entries)
        reload()
    }

    /// The favorites of locked books that earlier builds kept in the old list, for the one-time
    /// import, and deleting that list once they are in the vault's record.
    func legacyLockedFavorites() -> [FavoriteEntry] {
        store.legacyLockedFavorites()
    }

    func removeLegacyList() {
        store.removeLegacyList()
    }

    private func reload() {
        let entries = store.entries
        if entries != visible { visible = entries }
    }
}
