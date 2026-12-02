import Foundation
import Observation
import OrihonCore

/// The visible books most recently opened, found on disk off the main thread, for the Recent
/// tab. Locked books are never here: the tab merges them in from the vault's record while it is
/// open, and keeps nothing of them (`RecentView`).
@MainActor
@Observable
final class RecentModel: LockedFolderListener {
    /// A visible book found on disk, with when it was last opened.
    struct Book: Sendable {
        let item: LibraryItem
        let lastOpened: Date
    }

    /// Newest first, at most `RecentBooks.limit`, each already read as the book it is.
    private(set) var books: [Book] = []
    /// False until the first scan ends, so the empty state does not flash before it.
    private(set) var hasScanned = false
    private var latestScan = 0
    /// Folders locked while a scan may have been running, with the scan that was latest then.
    /// A scan that started before the lock may still have found them; its result is filtered.
    private var lockedDuringScans: [(path: String, latestScan: Int)] = []

    init() {
        LockedFolderBroadcast.shared.add(self)
    }

    func refresh(documents: URL) async {
        latestScan += 1
        let scan = latestScan
        let found = await Task.detached(priority: .userInitiated) { Self.scan(documents) }.value
        // Refreshes can overlap; an older scan that finishes last must not replace a newer one.
        guard scan == latestScan else { return }
        let lockedMeanwhile = lockedDuringScans.filter { $0.latestScan >= scan }.map(\.path)
        lockedDuringScans = []
        books = found.filter { book in !lockedMeanwhile.contains { book.item.isAtOrBelow($0) } }
        hasScanned = true
    }

    func folderWasLocked(atPath relativePath: String) {
        lockedDuringScans.append((relativePath, latestScan))
        books.removeAll { $0.item.isAtOrBelow(relativePath) }
    }

    /// The most recently opened visible books that are on disk now, tried newest first
    /// (`RecentBooks.mostRecent`). An entry costs one look at its folder's own attributes, as in
    /// Favorites, and a folder that is there is listed once, to see that it holds a book under its
    /// ID: a book, or a shelf's own pages (`LibraryEntry.ownPagesBook`), which a reading saved
    /// under a shelf's ID was a reading of. A book whose folder is gone, hidden or no longer a
    /// book is passed over, and its settings entry is left as it is, since the folder may be
    /// copied back.
    nonisolated private static func scan(_ documents: URL) -> [Book] {
        let scanner = LibraryScanner()
        return RecentBooks.mostRecent(BookSettingsStore().lastOpenedDates()) { bookID, lastOpened in
            guard let path = BookID.folderPath(of: bookID),
                  let item = LibraryItem(folderAt: path, in: documents, scanner: scanner),
                  let book = scanner.entry(forFolder: item.url)?.ownPagesBook
            else { return nil }
            return Book(item: item.standing(for: book), lastOpened: lastOpened)
        }
    }
}
