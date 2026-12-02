import Foundation

/// Which books the Recent tab lists, and in what order: the most recently opened, newest first,
/// wherever they are in the library.
///
/// Visible books' dates come from their settings entries (`BookSettingsStore.lastOpenedDates()`);
/// locked books' come from the vault's record (`LockedContentState.lastRead`), and only while it
/// is open. A book marked unread has a date in neither, so it is never listed. One order finds the
/// visible books on disk and then merges them with the locked ones, so the list reads the same
/// whichever way it was put together.
public enum RecentBooks {
    /// The most books the tab lists. Past that the list only grows longer to scroll; the
    /// library's "Recently Read" order still reaches every book.
    public static let limit = 100

    /// The most entries a search for the recent books tries. A book whose folder is gone keeps
    /// its entry, so entries can outnumber books without end; this bounds what one refresh costs.
    public static let triesLimit = 10 * limit

    /// The book IDs of `lastOpened` with the `limit` most recent dates, newest first. An entry
    /// from before openings were dated (`Date.distantPast`) comes after every dated one. Equal
    /// dates fall in order of ID, so the list is the same every time.
    public static func mostRecent(_ lastOpened: [String: Date], limit: Int = limit) -> [String] {
        newestFirst(lastOpened).prefix(max(limit, 0)).map(\.key)
    }

    /// The first `limit` books `find` gives, asking it entry by entry from the newest and giving
    /// up after `tries` entries. `find` says what is there now (it may look on disk) and gives
    /// `nil` for an entry with no book to show, so entries of books that are gone do not use up
    /// the limit: chosen before they were looked up, a hundred deleted books emptied the list
    /// while older ones were still there to read.
    public static func mostRecent<Book>(
        _ lastOpened: [String: Date], limit: Int = limit, tries: Int = triesLimit,
        find: (_ bookID: String, _ lastOpened: Date) -> Book?
    ) -> [Book] {
        var found: [Book] = []
        for (bookID, date) in newestFirst(lastOpened).prefix(max(tries, 0)) {
            guard found.count < limit else { break }
            if let book = find(bookID, date) { found.append(book) }
        }
        return found
    }

    private static func newestFirst(_ lastOpened: [String: Date]) -> [(key: String, value: Date)] {
        lastOpened.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
    }

    /// When each of `books` was last opened, by its locked ID, for the ones that were. Only books
    /// the vault lists now are included: the record can still remember a directory that is no
    /// longer a book. The IDs exist in memory only, as every locked ID does.
    public static func lockedDates(of books: some Sequence<LockedBookKey>, in state: LockedContentState) -> [String: Date] {
        var dates: [String: Date] = [:]
        for key in books {
            if let date = state.lastRead(key) { dates[BookID.locked(key)] = date }
        }
        return dates
    }
}
