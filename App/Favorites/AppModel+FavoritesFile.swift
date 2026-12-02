import Foundation
import OrihonCore

/// Exporting the favorites to `Orihon Favorites.txt` in Documents and importing them from it
/// (`FavoritesFile`), from the Settings tab, and keeping that file from naming a locked folder.
///
/// Only visible favorites are ever written: a locked folder's favorites live in the vault's
/// record and nowhere else, and every message here counts and names visible folders only, so it
/// reads the same whether or not anything is locked.
extension AppModel {
    /// The visible favorites as the file lists them: the paths, in the order added, of those
    /// whose folder is in the library now. One whose folder is gone is left out: it may be a
    /// folder that a lock took whose hand-over a crash cut short, and such a favorite is dropped
    /// only when the Favorites tab next looks. One look at each folder on the way, on the main
    /// actor (see `writeFavoritesFile`).
    private var favoritePathsToExport: [String] {
        let scanner = LibraryScanner()
        return favorites.visible.compactMap { BookID.folderPath(of: $0.bookID) }
            .filter { scanner.reachesFolder(atPath: $0, in: documents) }
    }

    /// Exports the favorites, asking first when a file is already there
    /// (`showsReplaceFavoritesFile`): it may be one the owner copied in to import.
    func exportFavorites() {
        guard activity == nil else { return }
        let paths = favoritePathsToExport
        guard !paths.isEmpty else {
            notice = AppNotice(
                title: String(localized: "No Favorites to Export", comment: "Alert title."),
                message: FavoritesMessages.howToAdd)
            return
        }
        if FileManager.default.fileExists(atPath: FavoritesFile.url(in: documents).path) {
            showsReplaceFavoritesFile = true
        } else {
            write(paths)
        }
    }

    /// Writes the file now, replacing one already there.
    ///
    /// Nothing is written while a lock, a lock's removal or a deletion runs (`activity`): a lock
    /// keeps its folder's favorite in the visible list until its hand-over has saved the vault's
    /// record, across an `await`, and an export in that gap would write a folder that is already
    /// locked. That guard, held for the whole operation, is what keeps a locked folder out; the
    /// progress overlay over the tabs keeps the button from being reached at all. The favorites
    /// are also read and the file written in one turn on the main actor, with no wait between, so
    /// nothing else can change the favorites in the middle of an export.
    func writeFavoritesFile() {
        // Looked up again: this follows the card, a moment after the export was asked for.
        guard activity == nil else { return }
        write(favoritePathsToExport)
    }

    private func write(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        do {
            try FavoritesFile.write(paths, in: documents)
            notice = AppNotice(
                title: String(localized: "Exported \(paths.count) Favorites", comment: "Alert title. The placeholder is a count, 1 or more."),
                message: String(
                    localized: "“\(FavoritesFile.name)” is in Orihon’s folder. Connect this iPhone to a Mac to copy it in Finder.",
                    comment: "Alert message. The placeholder is the file's name, which stays as it is. Orihon’s folder is the app's folder that Finder shows on a Mac."))
        } catch {
            notice = AppNotice(
                title: String(localized: "Couldn’t Export Favorites", comment: "Alert title."),
                message: String(localized: "“\(FavoritesFile.name)” couldn’t be written.", comment: "Alert message. The placeholder is the file's name."))
        }
    }

    /// Adds the favorites the file lists, after the ones already here and in the file's order.
    /// A folder that is not in the library now is passed over, and one that is a favorite
    /// already keeps its place.
    func importFavorites() async {
        guard activity == nil else { return }
        let documents = documents
        let movesBefore = lockedStateMoves
        let read = await Task.detached(priority: .userInitiated) { () -> Result<[String]?, any Error> in
            Result {
                // Only folders that browsing the library reaches: one look at each folder on
                // the way, so a line cannot name a folder through a symbolic link.
                let scanner = LibraryScanner()
                return try FavoritesFile.read(in: documents).map { paths in
                    paths.map { scanner.reachesFolder(atPath: $0, in: documents) ? $0 : "" }
                }
            }
        }.value
        // A folder locked while the file was read is gone from the library; adding it now would
        // put its name back in the favorites. Nothing is added, and the owner asks again.
        guard activity == nil, lockedStateMoves == movesBefore else { return }
        switch read {
        case .failure:
            notice = AppNotice(
                title: String(localized: "Can’t Read the Favorites File", comment: "Alert title."),
                message: String(
                    localized: "“\(FavoritesFile.name)” isn’t a plain text list of folders, one on each line, or it is too large.",
                    comment: "Alert message. The placeholder is the file's name."))
        case .success(nil):
            notice = AppNotice(
                title: String(localized: "No Favorites File", comment: "Alert title."),
                message: String(
                    localized: "Copy “\(FavoritesFile.name)” into Orihon’s folder in Finder, then import.",
                    comment: "Alert message. The placeholder is the file's name. Finder is the Mac app."))
        case .success(let listed?):
            notice = addFavorites(listed)
        }
    }

    /// `listed` is the file's paths in order, with `""` for each that is not a folder in the
    /// library now.
    private func addFavorites(_ listed: [String]) -> AppNotice {
        let found = listed.filter { !$0.isEmpty }
        let new = found.map(BookID.folder(relativePath:)).filter { !favorites.contains($0) }
        // In the file's order and all before now, a millisecond apart, so they follow the
        // favorites already here and anything added later follows them.
        let start = Date().addingTimeInterval(-Double(new.count) / 1000)
        favorites.insertVisible(new.enumerated().map { index, bookID in
            FavoriteEntry(bookID: bookID, added: start.addingTimeInterval(Double(index) / 1000))
        })

        guard !listed.isEmpty else {
            return AppNotice(
                title: String(localized: "No New Favorites", comment: "Alert title after importing favorites added none."),
                message: String(localized: "“\(FavoritesFile.name)” lists no folders.", comment: "Alert message. The placeholder is the file's name."))
        }
        let already = found.count - new.count
        let missing = listed.count - found.count
        var details: [String] = []
        if already > 0 {
            details.append(String(
                localized: "\(already) were favorites already.",
                comment: "Alert message after importing favorites: how many of the listed folders were favorites before. The placeholder is a count, 1 or more."))
        }
        if missing > 0 {
            details.append(String(
                localized: "\(missing) folders aren’t in the library.",
                comment: "Alert message after importing favorites: how many listed folders weren't found. The placeholder is a count, 1 or more."))
        }
        let title = new.isEmpty
            ? String(localized: "No New Favorites", comment: "Alert title after importing favorites added none.")
            : String(localized: "Added \(new.count) Favorites", comment: "Alert title after importing favorites. The placeholder is a count, 1 or more.")
        let message = details.count == 2 ? Sentences.join(details[0], details[1]) : details.first ?? ""
        return AppNotice(title: title, message: message)
    }

    /// Takes a folder just locked, and everything in it, out of the favorites file, so the file
    /// in Documents does not go on naming it. Called as the lock hands the folder's favorites to
    /// the vault (`takeIntoVault`); the file is small and usually absent, so this is one look on
    /// the main actor. If the file can be neither rewritten nor deleted, the owner is told what to
    /// do about the file. The notice says nothing of a lock: a notice stays up when the vault
    /// locks, where words about a folder just locked would tell whoever holds the phone that
    /// something is.
    func removeFromFavoritesFile(folderAt folderPath: String) {
        do {
            try FavoritesFile.removePaths(atOrBelow: folderPath, in: documents)
        } catch {
            notice = AppNotice(
                title: String(localized: "Favorites File Is Out of Date", comment: "Alert title."),
                message: String(
                    localized: "“\(FavoritesFile.name)” in Orihon’s folder couldn’t be updated. Delete it in Finder, then export your favorites again.",
                    comment: "Alert message. The placeholder is the file's name. Finder is the Mac app."))
        }
    }
}
