import Foundation
import Observation
import OrihonCore

/// One folder's books and shelves, listed off the main thread from a single directory listing.
///
/// What each subfolder holds is not read here; cells read it once on screen (`EntryDetails`).
/// That keeps a folder of thousands as quick to show, refresh, sort and search as a small one.
@MainActor
@Observable
final class LibraryModel: LockedFolderListener {
    enum Phase {
        case loading
        case listed
        /// The folder could not be listed, for example because it was deleted or renamed.
        case unavailable
    }

    let folder: URL
    let documents: URL
    let isTopLevel: Bool
    private(set) var phase = Phase.loading
    /// In natural name order, the folder's own pages first.
    private(set) var items: [LibraryItem] = [] {
        didSet {
            itemsRevision += 1
            revision += 1
        }
    }
    /// When books were last opened, for "Recently read". Read from the settings store, never
    /// kept anywhere else.
    private(set) var history = ReadingHistory() {
        didSet {
            historyRevision += 1
            revision += 1
        }
    }
    /// Bumped whenever `items` or `history` change; reading it makes a view redraw then.
    private(set) var revision = 0
    /// What a sorted list depends on, counted apart so that a new reading history re-sorts
    /// only by "Recently read".
    @ObservationIgnored private var itemsRevision = 0
    @ObservationIgnored private var historyRevision = 0

    /// `items`' search keys, in the same order.
    @ObservationIgnored private var searchKeys: [LibrarySearch.Key] = []
    @ObservationIgnored private var shownCache: (key: ShownKey, items: [LibraryItem])?
    @ObservationIgnored private var sortedCache: (key: SortedKey, indices: [Int])?
    @ObservationIgnored private var latestScan = 0
    /// Folders locked while a scan may have been running, with the scan that was latest then.
    /// A scan that started before the lock may still list them; its result is filtered.
    @ObservationIgnored private var lockedDuringScans: [(path: String, latestScan: Int)] = []
    /// Bumped by every lock, so reading dates read before it, which can still name the locked
    /// folder, are not kept after it.
    @ObservationIgnored private var lockCount = 0

    init(folder: URL, documents: URL, isTopLevel: Bool) {
        self.folder = folder
        self.documents = documents
        self.isTopLevel = isTopLevel
        LockedFolderBroadcast.shared.add(self)
    }

    func refresh() async {
        latestScan += 1
        let scan = latestScan
        let locks = lockCount
        let folder = folder
        let documents = documents
        let isTopLevel = isTopLevel
        let (result, history) = await Task.detached(priority: .userInitiated) {
            (Result { try Self.list(folder, documents: documents, isTopLevel: isTopLevel) }, ReadingHistory.fromSettings())
        }.value
        // Refreshes can overlap (appearing and returning to the foreground at once); an
        // older scan that finishes last must not replace a newer one.
        guard scan == latestScan else { return }
        let lockedMeanwhile = lockedDuringScans.filter { $0.latestScan >= scan }.map(\.path)
        lockedDuringScans = []
        switch result {
        case .success(let listed):
            let kept = listed.items.indices.filter { index in
                !lockedMeanwhile.contains { listed.items[index].isAtOrBelow($0) }
            }
            items = kept.map { listed.items[$0] }
            searchKeys = kept.map { listed.searchKeys[$0] }
            phase = .listed
            // What the cells show stays until they have read their folders again.
            EntryDetailsCache.shared.markForReading(items)
        case .failure:
            items = []
            searchKeys = []
            phase = .unavailable
        }
        if locks == lockCount { self.history = history }
    }

    /// Re-reads when books were last opened, off the main thread: after the reader closes, say.
    func reloadHistory() async {
        let locks = lockCount
        let history = await Task.detached(priority: .userInitiated) { ReadingHistory.fromSettings() }.value
        if locks == lockCount { self.history = history }
    }

    /// The items to show, in `order`, filtered by `query`. The folder's own pages stay first,
    /// as the reading model shows them. Worked out once per change, not on every redraw, and
    /// typing only filters the sorted list, so a keystroke never sorts thousands of items.
    func shownItems(order: LibraryOrder, query: String) -> [LibraryItem] {
        // Read for its side effect: the calling view redraws when the items or dates change.
        _ = revision
        let key = ShownKey(sorted: sortedKey(for: order), query: query)
        if let shownCache, shownCache.key == key { return shownCache.items }
        let sorted = sortedIndices(order: order)
        let search = LibrarySearch(query)
        let shown = search.isEmpty
            ? sorted.map { items[$0] }
            : sorted.filter { search.matches(key: searchKeys[$0]) }.map { items[$0] }
        shownCache = (key, shown)
        return shown
    }

    /// Every item's index in `order`, the folder's own pages first.
    private func sortedIndices(order: LibraryOrder) -> [Int] {
        let key = sortedKey(for: order)
        if let sortedCache, sortedCache.key == key { return sortedCache.indices }
        let ownPages = items.indices.filter { items[$0].isOwnPages }
        let others = items.indices.filter { !items[$0].isOwnPages }
        let rest: [Int]
        if order.key == .name {
            // `items` is already in natural name order: nothing to sort.
            rest = order.ascending ? others : others.reversed()
        } else {
            let readingDates = order.key == .lastRead
            // An item's index is its name rank, for ties.
            rest = order.sorted(others) { index in
                LibrarySortKeys(
                    nameRank: index, addedRank: index,
                    date: items[index].modificationDate,
                    lastRead: readingDates ? history.lastRead(atOrBelow: items[index].relativePath) : nil)
            }
        }
        let indices = ownPages + rest
        sortedCache = (key, indices)
        return indices
    }

    func folderWasLocked(atPath relativePath: String) {
        lockCount += 1
        lockedDuringScans.append((relativePath, latestScan))
        let kept = items.indices.filter { !items[$0].isAtOrBelow(relativePath) }
        if kept.count != items.count {
            items = kept.map { items[$0] }
            searchKeys = kept.map { searchKeys[$0] }
        }
        // The dates are keyed by path; read here and now, without the locked folder's, so no path
        // of it stays in memory.
        history = ReadingHistory.fromSettings(withoutFolderAt: relativePath)
    }

    private func sortedKey(for order: LibraryOrder) -> SortedKey {
        SortedKey(order: order, itemsRevision: itemsRevision, historyRevision: order.key == .lastRead ? historyRevision : 0)
    }

    private struct SortedKey: Equatable {
        let order: LibraryOrder
        let itemsRevision: Int
        let historyRevision: Int
    }

    private struct ShownKey: Equatable {
        let sorted: SortedKey
        let query: String
    }

    private struct Listed: Sendable {
        var items: [LibraryItem] = []
        var searchKeys: [LibrarySearch.Key] = []
    }

    /// One listing of `folder`. IDs are worked out from the folder's path and each name, so
    /// thousands of subfolders cost no more disk access than the listing itself.
    nonisolated private static func list(_ folder: URL, documents: URL, isTopLevel: Bool) throws -> Listed {
        let listing = try LibraryScanner().folderListing(of: folder)
        let folderPath = BookID.relativePath(of: folder, in: documents)
        var listed = Listed()
        listed.items.reserveCapacity(listing.subfolders.count + 1)
        if let ownPages = listing.ownPagesEntry {
            listed.items.append(LibraryItem(
                url: folder,
                title: isTopLevel ? LibraryItem.loosePagesTitle : ownPages.name,
                bookID: BookID.folder(relativePath: folderPath),
                modificationDate: nil,
                knownEntry: ownPages))
        }
        for subfolder in listing.subfolders {
            listed.items.append(LibraryItem(
                url: subfolder.url,
                title: subfolder.name,
                bookID: BookID.folder(relativePath: BookID.childPath(of: folderPath, named: subfolder.name)),
                modificationDate: subfolder.modificationDate,
                knownEntry: nil))
        }
        listed.searchKeys = listed.items.map { LibrarySearch.key(for: $0.title) }
        return listed
    }
}

extension ReadingHistory {
    /// When each book was last opened, from the per-book settings. Decodes every entry, so call
    /// it off the main thread unless it must be at once.
    static func fromSettings() -> ReadingHistory {
        ReadingHistory(lastOpened: BookSettingsStore().lastOpenedDates())
    }

    /// The same, without the folder just locked at `relativePath` or anything below it. Its
    /// settings are deleted from UserDefaults only after the hand-over to the vault is saved, so
    /// they may still be there when a listing is told of the lock; leaving them out here means no
    /// path of the locked folder stays in memory, whichever happens first.
    static func fromSettings(withoutFolderAt relativePath: String) -> ReadingHistory {
        ReadingHistory(lastOpened: BookSettingsStore().lastOpenedDates().filter { bookID, _ in
            !BookID.isFolderBook(bookID, atOrBelow: relativePath)
        })
    }
}
