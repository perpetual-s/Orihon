import Foundation
import OrihonCore
import OrihonVault
import UIKit

/// Locking folders, removing locks, and deleting damaged items.
///
/// Each runs to the end even if the app leaves the foreground meanwhile: the vault then only
/// presents as locked until the operation has handed its state over, and locks when it ends
/// (`runLongOperation`, `lockVault()`).
extension AppModel {
    /// Encrypts the folder into the vault, which deletes the original once the copy verifies.
    func lock(_ entry: LibraryEntry) async {
        let lockedNotice = VaultMessages.lockFailed(folderName: entry.name, error: VaultError.locked)
        guard await recordIsWritable(orElse: lockedNotice), let vault else { return }
        let folderURL = entry.url
        let folderPath = BookID.relativePath(of: folderURL, in: documents)
        // Never the library itself: the vault removes what it has locked, which would be
        // Documents with every folder in it. No screen offers it; this is the last check.
        guard !folderPath.isEmpty else { return }
        let ran = await runLongOperation(
            String(localized: "Locking “\(entry.name)”", comment: "Progress while a folder is encrypted. The placeholder is the folder's name.")) { progress in
            do {
                let item = try await perform { try vault.addFolder(at: folderURL, progress: progress) }
                // First, so the folder leaves every listing at once, before the hand-over's save.
                forgetLockedFolder(atPath: folderPath)
                await takeIntoVault(folderAt: folderPath, item: item.id, bookDirectories: Self.bookDirectories(of: item))
            } catch VaultError.originalNotRemoved(let itemID) {
                forgetLockedFolder(atPath: folderPath)
                // Locked, so the books' settings and favorites move as on success. The item is read
                // straight from the vault, not from the listing, which a lock of the session would
                // discard.
                let items = try? await perform { try vault.items() }
                // With no books to move to, settings are lost, but no key may keep naming a locked
                // folder.
                let directories = items?.first(where: { $0.id == itemID }).map(Self.bookDirectories(of:)) ?? []
                await takeIntoVault(folderAt: folderPath, item: itemID, bookDirectories: directories)
                notice = VaultMessages.originalNotRemoved(folderName: entry.name)
            } catch {
                notice = VaultMessages.lockFailed(folderName: entry.name, error: error)
            }
            // The covers were read from files that are now locked.
            ThumbnailCache.shared.purge(.folder(relativePath: folderPath))
            noteLibraryChanged()
        }
        if ran { await refreshItems() }
    }

    /// Asks first when the item holds several books, because all of them are unlocked.
    func requestRemoveLock(of book: LockedBook) {
        // Nothing locked is on screen while the vault is locked or about to lock.
        guard vaultState == .unlocked, !lockIsDeferred else { return }
        if book.itemBookCount > 1 {
            bookAwaitingRemoveLock = book
        } else {
            Task { await removeLock(book.item) }
        }
    }

    /// Asks before removing the lock of an item that holds no book. The card is also where the
    /// reader learns why the folder does not open, and the vault locking takes it down; a notice
    /// would stay up over the locked library and say that something is locked.
    func requestRemoveLock(ofItemWithoutBooks item: VaultItemInfo) {
        guard vaultState == .unlocked, !lockIsDeferred else { return }
        itemAwaitingRemoveLock = item
    }

    /// Decrypts the whole item back into the folder it was locked from, then removes it from the
    /// vault.
    func removeLock(_ item: VaultItemInfo) async {
        guard await recordIsWritable(orElse: VaultMessages.removeLockFailed(error: VaultError.locked)), let vault else { return }
        let documents = documents
        let origin = lockedContent.state.origin(of: item.id)
        // No title: the item stays locked if this fails or the app leaves the foreground.
        let ran = await runLongOperation(
            String(localized: "Removing the lock", comment: "Progress while a locked folder is decrypted back into the library.")) { progress in
            do {
                let restored = try await perform {
                    try vault.restoreItem(
                        item.id, into: documents, progress: progress,
                        placedIn: { Self.folder(atOrigin: origin, in: documents) })
                }
                await giveBackFromVault(item: item.id, restoredAt: BookID.relativePath(of: restored, in: documents))
            } catch VaultError.vaultItemNotRemoved {
                // Still locked too, so its settings and favorites stay with the locked copy.
                notice = VaultMessages.vaultItemNotRemoved
            } catch {
                notice = VaultMessages.removeLockFailed(error: error)
            }
            ThumbnailCache.shared.purge(.lockedItem(item.id))
            noteLibraryChanged()
        }
        if ran { await refreshItems() }
    }

    /// The folder a lock's removal puts a folder back into: the one it was locked from (`origin`,
    /// `LockedContentState.origin(of:)`), so a title locked inside a shelf comes back to that shelf.
    /// `nil`, which is the top of Documents, when it was locked there, was locked before origins
    /// were kept, or its folder is no longer one that browsing the library reaches. That last
    /// check is `reachesFolder`, not mere existence: decrypted pages must not be written through a
    /// symbolic link put where the folder was, nor into a hidden folder nothing would list. The
    /// vault calls this off the main thread once the pages are decrypted, just before it moves
    /// the folder in, so the check is of the folder as it is then.
    nonisolated private static func folder(atOrigin origin: String?, in documents: URL) -> URL? {
        guard let origin, LibraryScanner().reachesFolder(atPath: origin, in: documents) else { return nil }
        return PathNames.of(origin).reduce(documents) { $0.appendingPathComponent($1, isDirectory: true) }
    }

    /// Permanently deletes every damaged item. Only called after the user confirmed.
    func deleteDamagedItems() async {
        guard let vault else { return }
        let ids = damagedItemIDs
        let ran = await runLongOperation(
            String(localized: "Deleting damaged items", comment: "Progress while locked items whose data is damaged are deleted.")) { _ in
            var allDeleted = true
            for id in ids {
                do {
                    try await perform { try vault.deleteItem(id) }
                    lockedStateMoves += 1
                    lockedContent.update { $0.removeItems([id]) }
                } catch {
                    allDeleted = false
                }
            }
            _ = await lockedContent.saveNow()
            if !allDeleted {
                notice = VaultMessages.damagedItemsNotDeleted
            }
        }
        if ran { await refreshItems() }
    }

    /// Permanently deletes locked books, and every book in or below the locked folders, from the
    /// vault, without removing a lock: each book's files go from the locked folder it is part of
    /// (`Vault.deleteFiles`), and a locked folder nothing is left of goes whole. Only called from
    /// the confirming button of the card that names them.
    ///
    /// A locked folder can hold files that are no book's: notes in a folder of their own, say.
    /// When a folder was deleted and no book is left of a locked folder it reached into, that
    /// locked folder goes whole, since the card said everything in the folder goes and nothing
    /// would show what stayed. When only books were chosen, such files stay, and the locked
    /// folder is listed with nothing to read, where it can be deleted or its lock removed (a
    /// review found the first version leaving it behind after a folder's deletion too).
    ///
    /// The vault first, then the record: what the app remembers of a book is forgotten only once
    /// the book is gone. A crash between the two leaves settings for a book that no longer
    /// exists, which nothing shows. No notice names what was or was not deleted.
    func deleteLocked(books: [LockedBookKey], folders: [String]) async {
        guard await recordIsWritable(orElse: VaultMessages.lockedItemsNotDeleted), let vault else { return }
        let arrangement = lockedArrangement
        let inFolders = Set(folders.flatMap { arrangement.books(atOrBelow: $0).map(\.key) })
        // Only what is a locked book now: a card can outlive a book it named.
        let doomed = Set(books).union(inFolders).filter { lockedBooksByKey[$0] != nil }
        let itemsOfFolders = Set(inFolders.map(\.itemID))
        let byItem = Dictionary(grouping: doomed, by: \.itemID)
        var allDeleted = true
        let ran = await runLongOperation(
            String(localized: "Deleting locked items", comment: "Progress while locked books and folders are deleted for good.")) { _ in
            for (itemID, keys) in byItem {
                let directories = Set(keys.map(\.directory))
                let takesTheRest = itemsOfFolders.contains(itemID)
                do {
                    // The books that stay, worked out off the main thread with the deletion: for
                    // a locked folder of hundreds of thousands of files it is a second's work.
                    // `nil` when the locked folder itself is gone.
                    let remaining: [String]? = try await perform {
                        guard let left = try vault.deleteFiles(directlyIn: directories, ofItem: itemID) else { return nil }
                        let books = left.books.map(\.relativeDirectory)
                        guard books.isEmpty, takesTheRest else { return books }
                        try vault.deleteItem(itemID)
                        return nil
                    }
                    lockedStateMoves += 1
                    lockedContent.update { state in
                        if let remaining {
                            state.removeBooks(Set(keys), leaving: remaining.map { LockedBookKey(itemID: itemID, directory: $0) })
                        } else {
                            state.removeItems([itemID])
                        }
                    }
                } catch {
                    allDeleted = false
                }
                ThumbnailCache.shared.purge(.lockedItem(itemID))
            }
            _ = await lockedContent.saveNow()
        }
        guard ran else {
            notice = VaultMessages.lockedItemsNotDeleted
            return
        }
        await refreshItems()
        // A favorited locked shelf open on the Favorites tab whose books are all gone has
        // nothing left to show.
        if let shelf = lockedShelfInFavorites, !lockedBooksByKey.keys.contains(where: shelf.contains) {
            lockedShelfInFavorites = nil
        }
        // The folders themselves: one the owner made stays in the record after its books are
        // gone, and would be left behind empty. One that still holds a book is left alone.
        let emptied = folders.filter { lockedArrangement.hasFolder($0) && lockedArrangement.bookCount(atOrBelow: $0) == 0 }
        if !emptied.isEmpty {
            lockedContent.update { state in
                for folder in emptied { try? lockedFolders.removeFolder(at: folder, state: &state) }
            }
            rearrangeLockedBooks()
            _ = await lockedContent.saveNow()
        }
        if !allDeleted { notice = VaultMessages.lockedItemsNotDeleted }
    }

    /// Permanently deletes a locked folder that holds no book, with everything in it. Only called
    /// from the confirming button of the card that names it.
    func deleteLockedItemWithoutBooks(_ item: VaultItemInfo) async {
        guard await recordIsWritable(orElse: VaultMessages.lockedItemsNotDeleted), let vault else { return }
        var deleted = true
        let ran = await runLongOperation(
            String(localized: "Deleting locked items", comment: "Progress while locked books and folders are deleted for good.")) { _ in
            do {
                try await perform { try vault.deleteItem(item.id) }
                lockedStateMoves += 1
                lockedContent.update { $0.removeItems([item.id]) }
                _ = await lockedContent.saveNow()
            } catch {
                deleted = false
            }
        }
        if ran { await refreshItems() }
        if !ran || !deleted { notice = VaultMessages.lockedItemsNotDeleted }
    }

    /// Runs one long operation with its progress on screen; false, running nothing, while another
    /// runs or the vault is about to lock. These run one at a time: a second request while one runs
    /// (a quick double activation, say) is dropped, because it would fail against a folder the
    /// first is consuming, and its end would clear the first one's progress.
    ///
    /// However `work` ends, its progress goes, then a lock deferred meanwhile happens (its
    /// hand-over saved, or given up on after `LockedContent.saveWaitLimit`), all in this one
    /// `defer`, so no early return can skip the lock. One background assertion covers it from the
    /// start until that lock is done, so the app is not suspended between the vault call and the
    /// lock. If iOS ends the allowance first, the assertion ends as iOS requires and the vault
    /// stays as it is, presenting as locked: locking it then would not take from memory the key
    /// the running vault call holds until it returns (a lock's copy of the master key, a removal's
    /// item key), and a lock's hand-over could no longer be saved. The lock happens when the
    /// operation ends, once iOS lets the app run again.
    private func runLongOperation(
        _ message: String, _ work: (_ progress: @escaping @Sendable (VaultProgress) -> Void) async -> Void
    ) async -> Bool {
        guard activity == nil, !lockIsDeferred else { return false }
        let assertion = BackgroundAssertion(name: "Locked folders operation")
        // The screen stays on meanwhile. The vault's files are protected, so they cannot be
        // written once the phone has locked itself, and a folder of large files takes minutes:
        // without this a long lock would fail when the phone went to sleep. An import and a
        // deletion hold it awake too, but only one long operation runs at a time, so it is
        // simply let go at the end.
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = false }
        let progress = beginActivity(message)
        defer {
            endActivity()
            finishDeferredLock()
            assertion.end()
        }
        await work(progress)
        return true
    }

    /// A lock or a lock's removal moves what is remembered about the folder into or out of the
    /// vault's record, so it starts only while the record is open and can be written. Otherwise
    /// nothing starts and the owner is told why: `lockedNotice` when the vault is not open.
    private func recordIsWritable(orElse lockedNotice: AppNotice) async -> Bool {
        if let vault, vault.state == .unlocked, !lockIsDeferred, !lockedContent.isOpen {
            // Reading it may have failed when the vault opened; it is tried once more.
            _ = await lockedContent.open(vault)
        }
        // After the read, which the vault may have locked during: the caller starts at once.
        guard let vault, vault.state == .unlocked, !lockIsDeferred else {
            notice = lockedNotice
            return false
        }
        switch lockedContent.availability {
        case .writable:
            return true
        case .unavailable:
            notice = VaultMessages.lockedRecordUnavailable
        case .newerVersion:
            notice = VaultMessages.lockedRecordFromNewerVersion
        }
        return false
    }

    /// Drops everything shown or held in memory about a folder that is now locked, before any
    /// rescan: every listing on either tab loses the folder and what is below it, the details
    /// and covers read from inside it are forgotten, a shelf whose cover was a page inside it
    /// loses that cover at once, and every shelf browsed into inside it is closed. Run after the
    /// lock, so a shelf whose folder was still being read when it began is closed too.
    private func forgetLockedFolder(atPath folderPath: String) {
        EntryDetailsCache.shared.purge(folderAt: folderPath)
        ThumbnailCache.shared.purge(.folder(relativePath: folderPath))
        LockedFolderBroadcast.shared.folderWasLocked(atPath: folderPath)
        closeShelves(atOrBelow: folderPath)
    }

    // MARK: Per-book settings and favorites

    /// Moves the settings and favorites of the folder now locked, and of everything in it, into
    /// the vault's record, saves the record, then deletes them from UserDefaults. Saved first,
    /// so a crash between the two cannot lose them; deleted whether or not the save worked,
    /// because no key may keep naming a locked folder. The favorites file in Documents, if the
    /// owner exported one, loses the folder's lines for the same reason.
    private func takeIntoVault(folderAt folderPath: String, item itemID: UUID, bookDirectories: Set<String>) async {
        lockedStateMoves += 1
        let visible = VisibleBookState(
            settings: settingsStore.settings(atOrBelow: folderPath),
            favorites: favorites.visibleEntries(atOrBelow: folderPath))
        lockedContent.update { state in
            state.takeIn(lockOfFolderAt: folderPath, intoItem: itemID, bookDirectories: bookDirectories, visible: visible)
        }
        _ = await lockedContent.saveNow()
        let isInFolder = { (bookID: String) in BookID.isFolderBook(bookID, atOrBelow: folderPath) }
        settingsStore.removeSettings(whereBookID: isInFolder)
        favorites.removeVisible(where: isInFolder)
        // No export can write the folder back meanwhile: none runs during a lock (`activity`).
        removeFromFavoritesFile(folderAt: folderPath)
    }

    /// Gives the settings and favorites of an item whose lock was removed back to the restored
    /// folder, and forgets the item in the record. Written to UserDefaults before the record is
    /// saved, so a crash between the two leaves them in both places, never in neither; the
    /// record's copy is dropped at the next listing.
    private func giveBackFromVault(item itemID: UUID, restoredAt folderPath: String) async {
        lockedStateMoves += 1
        // Its books are no longer locked; the restored folder is in the library.
        if lockedShelfInFavorites?.itemID == itemID { lockedShelfInFavorites = nil }
        guard let visible = lockedContent.update({ $0.giveBack(item: itemID, restoredAt: folderPath) }) else { return }
        settingsStore.restore(visible.settings)
        favorites.insertVisible(visible.favorites)
        _ = await lockedContent.saveNow()
    }

    /// The directories of the item's books with something to read.
    private static func bookDirectories(of item: VaultItemInfo) -> Set<String> {
        Set(item.books.filter { !$0.pages.isEmpty }.map(\.relativeDirectory))
    }
}
