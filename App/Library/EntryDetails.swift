import Foundation
import Observation
import OrihonCore

/// What one listed folder holds, read once it is on screen: whether it is a book or a shelf, its
/// count and its cover. Each item has its own object, so a read updates only that item's cell.
@MainActor
@Observable
final class EntryDetails {
    /// `nil` until first read, and when the folder could not be read.
    fileprivate(set) var entry: LibraryEntry?
    /// True until read, and again once the item's listing is refreshed. A cell on screen reads
    /// it then, and keeps showing what it had meanwhile.
    fileprivate(set) var needsReading = true
    /// The folder was read and could not be listed, or no longer qualifies.
    var isUnavailable: Bool { !needsReading && entry == nil }
}

/// The details of listed folders, read off the main thread and kept in memory only, by book ID.
///
/// A library with thousands of folders is shown from one listing (`LibraryScanner.folderListing`);
/// only the folders a screen shows are read. Nothing here reaches the disk. When a folder is
/// locked, everything at or below it, and every cover taken from inside it, is dropped at once
/// (`purge(folderAt:)`), by the same rule as the thumbnail cache (`CoverKey`).
@MainActor
final class EntryDetailsCache {
    static let shared = EntryDetailsCache()

    private var details: [String: EntryDetails] = [:]
    /// Bumped by every purge, so a read that started before it is not stored after it.
    private var purgeGeneration = 0

    /// How long an item must stay on screen before it is read. Rows that a fast scroll carries
    /// past go by in less, and reading them would only queue work ahead of the rows that stop.
    private static let settleDelay = Duration.milliseconds(40)

    private init() {}

    /// The item's details, created empty the first time; for a cell to observe.
    func details(for item: LibraryItem) -> EntryDetails {
        if let existing = details[item.bookID] { return existing }
        let created = EntryDetails()
        details[item.bookID] = created
        return created
    }

    /// Reads the item's details if they need reading, after it has stayed on screen a moment.
    /// Returns early if the calling task is cancelled (the cell left the screen).
    func readWhenSettled(_ item: LibraryItem) async {
        guard item.knownEntry == nil, details[item.bookID]?.needsReading == true else { return }
        if details[item.bookID]?.entry == nil {
            do { try await Task.sleep(for: Self.settleDelay) } catch { return }
        }
        await read(item)
    }

    /// Reads the item's details now, if they need reading; for an action that needs them.
    func entry(for item: LibraryItem) async -> LibraryEntry? {
        if let known = item.knownEntry { return known }
        _ = details(for: item)
        await read(item)
        return details[item.bookID]?.entry
    }

    private func read(_ item: LibraryItem) async {
        let url = item.url
        // A purge during the read discards it; whatever is still wanted is read again.
        while let box = details[item.bookID], box.needsReading, !Task.isCancelled {
            let generation = purgeGeneration
            let entry = await Task.detached(priority: .userInitiated) {
                LibraryScanner().entry(forFolder: url)
            }.value
            guard generation == purgeGeneration else { continue }
            // Only into the object the cells observe; one dropped meanwhile stays dropped.
            guard details[item.bookID] === box else { return }
            box.entry = entry
            box.needsReading = false
        }
    }

    /// The items of a refreshed listing are read again when on screen. What they showed stays
    /// until then, so nothing flickers.
    func markForReading(_ items: [LibraryItem]) {
        for item in items {
            if let box = details[item.bookID], !box.needsReading {
                box.needsReading = true
            }
        }
    }

    /// Everything read at or below the folder at `relativePath` (`""` for all of Documents) is read
    /// again when on screen, for a search that has just walked the folders there again. What it
    /// showed stays until then.
    func markForReading(atOrBelow relativePath: String) {
        for (bookID, box) in details where !box.needsReading {
            let isBelow = relativePath.isEmpty
                ? BookID.folderPath(of: bookID) != nil
                : BookID.isFolderBook(bookID, atOrBelow: relativePath)
            if isBelow { box.needsReading = true }
        }
    }

    /// Forgets a folder that is now locked: the details of it and of everything below it, and
    /// any shelf's covers, the ones stacked behind its first included, taken from a page inside
    /// it. Cells showing such a cover lose it at once.
    /// Covers are matched as the thumbnail cache matches them, below Documents in any spelling,
    /// since the folder is gone and its own URL can no longer be resolved.
    func purge(folderAt relativePath: String) {
        purgeGeneration += 1
        let locked = CoverKey.Scope.folder(relativePath: relativePath)
        for (bookID, box) in details {
            if BookID.isFolderBook(bookID, atOrBelow: relativePath) {
                box.entry = nil
                box.needsReading = true
                details[bookID] = nil
            } else if let entry = box.entry, ([entry.coverURL].compactMap { $0 } + entry.coversBehind).contains(where: { cover in
                CoverKey.isKey(CoverKey.file(at: cover, documentsSpelled: DocumentsFolder.spellings), in: locked)
            }) {
                // Its cover, or one of those stacked behind it.
                box.entry = nil
                box.needsReading = true
            }
        }
    }
}
