import Foundation
import Observation
import OrihonCore

/// A listing's search through the folders below its own subfolders: every folder further down
/// whose own name matches, from one walk of the tree (`FolderIndex`) kept in memory while the
/// listing lives.
///
/// The walk starts when the listing's search opens, never when the listing merely appears. When
/// the library may have changed it is done again at once if results are on screen, and otherwise
/// when the search is next used. A query matching nothing reads every name in the index, which
/// over about 20,000 folders took 8 ms in a debug build on a Mac, so matching runs off the main
/// thread and a result for a query no longer typed is dropped.
///
/// The index names folders, so it is memory only, and a folder locked while it is held leaves the
/// index and the results at once, before any rescan; a walk or match that began before the lock
/// cannot bring it back. Which walk and match are current, and what a lock takes away, is decided
/// by `FolderSearchSession` in OrihonCore, where each order of events has a test; this class only
/// runs the work it asks for and hands the results back.
@MainActor
@Observable
final class FoldersBelowSearch: LockedFolderListener {
    /// What the listing shows under its own matches.
    struct Shown {
        /// In natural order of their paths, at most `resultLimit`.
        let items: [LibraryItem]
        /// More folders matched than are shown.
        let isCapped: Bool
        /// The folders below are still being read, or the results are not yet the current query's.
        let isReading: Bool
        /// A bound of the walk left folders out (`FolderIndex.isCut`).
        let isCut: Bool

        /// Whether there is anything to show under a heading: results, or a search still running.
        var hasResults: Bool { isReading || !items.isEmpty }
    }

    /// The most results shown. A one-letter query over a large library matches thousands, and a
    /// longer query finds what is past these.
    static let resultLimit = 200

    let folder: URL
    let documents: URL

    /// `nil` until the search is first used: working out the folder's path below Documents
    /// touches the disk, and a listing is made far more often than it is searched.
    private var session: FolderSearchSession?
    /// The work that is running. A handle is let go as soon as its work is stopped or ends, so no
    /// finished task keeps an index or results that a later lock would not reach.
    @ObservationIgnored private var walkTask: Task<FolderIndex, any Error>?
    @ObservationIgnored private var matchTask: Task<FolderIndex.Matches, any Error>?
    /// The cells of the results last shown, by the paths they were made from, so a redraw that
    /// shows the same results does not make them again: making 200 took over a millisecond, and a
    /// keystroke redraws the listing about three times. Dropped when a folder is locked or the
    /// query is cleared, so it never names a folder that has left the results.
    @ObservationIgnored private var cells: (paths: [String], items: [LibraryItem])?

    init(folder: URL, documents: URL) {
        self.folder = folder
        self.documents = documents
        LockedFolderBroadcast.shared.add(self)
    }

    isolated deinit {
        walkTask?.cancel()
        matchTask?.cancel()
    }

    /// What to show for `query`; `nil` for a blank query, which searches nothing below.
    func shown(for query: String) -> Shown? {
        guard !LibrarySearch(query).isEmpty else { return nil }
        // Asked before the query's change has reached `queryChanged`: about to be read.
        guard let session, let shown = session.shown(for: query) else {
            return Shown(items: [], isCapped: false, isReading: true, isCut: false)
        }
        let paths = shown.folders.map(\.path)
        if cells?.paths != paths {
            cells = (paths, shown.folders.map { item(for: $0, in: session) })
        }
        return Shown(items: cells?.items ?? [], isCapped: shown.isCapped, isReading: shown.isReading, isCut: shown.isCut)
    }

    /// The listing's search field opened: the folders below are read now unless they are already.
    func searchOpened() {
        update { $0.searchOpened() }
    }

    func queryChanged(to query: String) {
        if LibrarySearch(query).isEmpty { cells = nil }
        // A blank query before the search was ever used has nothing to clear.
        guard session != nil || !LibrarySearch(query).isEmpty else { return }
        update { $0.queryChanged(to: query) }
    }

    /// The listing's own refresh triggers fired: folders may have been added, moved or removed.
    func libraryMayHaveChanged() {
        guard session != nil else { return }
        update { $0.libraryMayHaveChanged() }
    }

    func folderWasLocked(atPath relativePath: String) {
        cells = nil
        // Never searched: nothing is held, and a walk that starts later cannot find the folder.
        guard session != nil else { return }
        update { $0.folderWasLocked(atPath: relativePath) }
    }

    /// Tells the session of an event and carries out the work it asks for.
    private func update(_ event: (inout FolderSearchSession) -> FolderSearchSession.Work) {
        var current = session ?? FolderSearchSession(rootPath: BookID.relativePath(of: folder, in: documents))
        let work = event(&current)
        session = current
        perform(work, rootPath: current.rootPath)
    }

    private func perform(_ work: FolderSearchSession.Work, rootPath: String) {
        if work.cancelsWalk {
            walkTask?.cancel()
            walkTask = nil
        }
        if work.cancelsMatch {
            matchTask?.cancel()
            matchTask = nil
        }
        if let generation = work.walk { walk(generation: generation, rootPath: rootPath) }
        if let match = work.match { run(match) }
    }

    private func walk(generation: Int, rootPath: String) {
        let folder = folder
        let task = Task.detached(priority: .userInitiated) {
            do {
                return try FolderIndex.walk(folder, rootPath: rootPath)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // The listing says the folder cannot be read; there is nothing below to find.
                return FolderIndex(rootPath: rootPath)
            }
        }
        walkTask = task
        Task { [weak self] in
            let walked = try? await task.value
            guard let self else { return }
            if self.walkTask == task { self.walkTask = nil }
            // `nil` when a newer walk, or a change that made this one stale, has replaced it.
            guard let work = self.session?.walkFinished(walked, generation: generation) else { return }
            // What the cells below showed stays until they have read their folders again.
            EntryDetailsCache.shared.markForReading(atOrBelow: rootPath)
            self.perform(work, rootPath: rootPath)
        }
    }

    /// Matches off the main thread; the session keeps only the latest match's results.
    private func run(_ match: FolderSearchSession.Match) {
        let limit = Self.resultLimit
        let task = Task.detached(priority: .userInitiated) {
            try match.index.matches(LibrarySearch(match.query), limit: limit)
        }
        matchTask = task
        Task { [weak self] in
            let found = try? await task.value
            guard let self else { return }
            if self.matchTask == task { self.matchTask = nil }
            if let found { self.session?.matchFinished(found, of: match) }
        }
    }

    /// A folder as the cell of its own listing would have it: its URL below the listed folder,
    /// its ID from the listed folder's path and the names as read from disk, so favorites, saved
    /// places and the lock's purge all know it, and titled with its path below the listed folder,
    /// as Recent and Favorites title a folder shown away from its parent.
    private func item(for found: FolderIndex.Folder, in session: FolderSearchSession) -> LibraryItem {
        LibraryItem(
            url: folder.appendingPathComponent(found.path, isDirectory: true),
            title: LibraryItem.title(ofFolderAt: found.path),
            bookID: BookID.folder(relativePath: session.relativePath(of: found)),
            modificationDate: nil,
            knownEntry: nil)
    }
}
