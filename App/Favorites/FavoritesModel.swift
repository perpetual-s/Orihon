import Foundation
import Observation
import OrihonCore

/// The folder favorites as they are on disk, looked up off the main thread, and the quiet
/// removal of those whose folder is gone. Locked favorites are not looked up: they come from the
/// vault's listing and record, and only while it is open (see `AppModel.lockedBookListing`).
@MainActor
@Observable
final class FavoritesModel: LockedFolderListener {
    /// Each folder favorite found on disk, by its path below Documents. What it holds is read
    /// by its cell, as in the library.
    private(set) var folders: [String: LibraryItem] = [:]
    /// False until the first scan ends, so the empty state does not flash before it.
    private(set) var hasScanned = false
    /// When books were last opened, for "Recently read".
    private(set) var history = ReadingHistory()
    private var latestScan = 0
    /// Bumped by every lock, so reading dates read before it are not kept after it.
    private var lockCount = 0

    init() {
        LockedFolderBroadcast.shared.add(self)
    }

    func refresh(_ appModel: AppModel) async {
        latestScan += 1
        let scan = latestScan
        let locks = lockCount
        let documents = appModel.documents
        // Only folder favorites, so the scan is the same whether or not anything is locked.
        let paths = appModel.favorites.visible.compactMap { BookID.folderPath(of: $0.bookID) }
        let (found, history) = await Task.detached(priority: .userInitiated) {
            (Self.scan(paths, in: documents), ReadingHistory.fromSettings())
        }.value
        guard scan == latestScan else { return }
        // A favorite moved or dropped by a lock since the scan began is not brought back.
        let current = Set(appModel.favorites.visible.compactMap { BookID.folderPath(of: $0.bookID) })
        folders = found.items.filter { current.contains($0.key) }
        hasScanned = true
        EntryDetailsCache.shared.markForReading(Array(folders.values))
        if locks == lockCount { self.history = history }
        // A lock or a lock's removal in progress moves IDs itself once its folder is gone or
        // back; dropping one meanwhile would lose it.
        guard appModel.activity == nil, !found.gone.isEmpty else { return }
        let gone = Set(found.gone.map(BookID.folder(relativePath:)))
        appModel.favorites.removeVisible(where: gone.contains)
    }

    /// Re-reads when books were last opened, off the main thread: after the reader closes, say.
    func reloadHistory() async {
        let locks = lockCount
        let history = await Task.detached(priority: .userInitiated) { ReadingHistory.fromSettings() }.value
        if locks == lockCount { self.history = history }
    }

    func folderWasLocked(atPath relativePath: String) {
        lockCount += 1
        folders = folders.filter { !BookID.isFolderBook(BookID.folder(relativePath: $0.key), atOrBelow: relativePath) }
        // Read at once, without the locked folder's dates, so no path of it stays in memory.
        history = ReadingHistory.fromSettings(withoutFolderAt: relativePath)
    }

    private struct Scan: Sendable {
        var items: [String: LibraryItem] = [:]
        /// Paths with no folder at all. A folder that exists but cannot be read is not gone.
        var gone: [String] = []
    }

    /// One look at each favorite's own attributes; nothing is listed.
    nonisolated private static func scan(_ paths: [String], in documents: URL) -> Scan {
        let scanner = LibraryScanner()
        var result = Scan()
        for path in paths {
            let url = documents.appendingPathComponent(path, isDirectory: true)
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                result.gone.append(path)
                continue
            }
            if let item = LibraryItem(folderAt: path, in: documents, scanner: scanner) {
                result.items[path] = item
            }
        }
        return result
    }
}
