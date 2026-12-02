import Foundation
import OrihonCore
import OrihonVault

/// Keeping the vault's record of locked content in line with the vault, and the one-time import
/// of what earlier builds kept in UserDefaults.
extension AppModel {
    /// After a complete listing: imports what earlier builds left outside the vault, then forgets
    /// items that are gone and favorites that no longer name anything. Only a complete listing
    /// can say something is gone, and a lock, a removed lock or a deletion that ran since the
    /// listing was taken has moved state the listing does not show yet. The listing must also be
    /// this session's: the import waits for a save, during which the vault can lock and open
    /// again, and pruning against another session's listing would forget what it does not show.
    func reconcileLockedContent(listedAfterMove movesAtListing: Int, inSession epoch: Int) async {
        let listingIsCurrent = {
            self.lockedContent.isOpen && !self.lockIsDeferred && self.activity == nil
                && epoch == self.sessionEpoch && movesAtListing == self.lockedStateMoves
        }
        guard listingIsCurrent() else { return }
        await importLegacyLockedState()
        guard listingIsCurrent() else { return }
        let present = Set(lockedItems.map(\.id)).union(damagedItemIDs)
        let lockedFavorites = lockedContent.state.favorites.keys.map(BookID.locked)
        let gone = FavoritesResolution.resolve(lockedFavorites, lockedBooks: lockedBookListing, folderExists: { _ in true })
            .gone.compactMap(BookID.lockedKey(of:))
        lockedContent.update { state in
            state.removeItems(notIn: present)
            for key in gone { state.removeFavorite(key) }
        }
    }

    /// Moves what builds before the vault kept a record left in UserDefaults (`book.vault:`
    /// settings and `vault:` favorites) into the record, then deletes it there. Nothing is
    /// deleted until the record holding the imported entries is on disk (`saveNow()`), so an
    /// import cut short finds the old entries still there and runs again, changing nothing it
    /// already did; a record from a newer version, which this version never writes, keeps them
    /// waiting. Entries of damaged or missing items are dropped on purpose (`importLegacy`).
    private func importLegacyLockedState() async {
        let legacy = LegacyLockedState(
            settings: settingsStore.legacyLockedSettings(), favorites: favorites.legacyLockedFavorites())
        guard !legacy.isEmpty else { return }
        let directories = Dictionary(uniqueKeysWithValues: lockedItems.map { item in
            (item.id, Dictionary(item.books.compactMap { book in book.pages.first.map { ($0.index, book.relativeDirectory) } },
                                 uniquingKeysWith: { first, _ in first }))
        })
        lockedContent.update { $0.importLegacy(legacy, firstFileDirectories: directories) }
        guard await lockedContent.saveNow() else { return }
        settingsStore.removeLegacyLockedSettings()
        favorites.removeLegacyList()
    }
}
