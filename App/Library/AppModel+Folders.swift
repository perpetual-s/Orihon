import Foundation
import OrihonCore
import UIKit

/// What the owner does to the library's folders from inside the app: a new folder, folders moved
/// into another, folders deleted (`LibraryFolders` in OrihonCore does the file work and holds the
/// rules). This file keeps what the app remembers by path in line: places, favorites, the covers
/// and details in memory, and the shelves that are open.
///
/// All of it is about visible folders. A locked folder is not moved or deleted from here: its
/// lock is removed first. Each runs as the one long operation, so none runs beside a lock, a
/// lock's removal or an import, and like an import none holds the vault open.
extension AppModel {
    /// Makes an empty folder called `name` in `parent`, a folder of the library. Returns `nil`
    /// when it was made, or what to tell the owner about the name so it can be typed again.
    func createFolder(named name: String, in parent: URL) -> String? {
        guard activity == nil else {
            return String(
                localized: "Wait until Orihon has finished what it is doing.",
                comment: "Shown under the name field of a new folder while a long operation runs.")
        }
        do {
            _ = try LibraryFolders(library: documents).createFolder(named: name, in: parent)
            noteLibraryChanged()
            return nil
        } catch {
            return FolderMessages.reason(error)
        }
    }

    /// Moves each folder into `destination`, a folder of the library, with what is remembered
    /// about it, then says what did not go as asked: a folder that could not be moved, or one
    /// that took another name because its own was taken there.
    func moveFolders(_ folders: [URL], into destination: URL) async {
        let folders = outermost(folders)
        guard activity == nil, !folders.isEmpty else { return }
        let documents = documents
        _ = beginActivity(FolderMessages.moving(folders.map(\.lastPathComponent)), usesVault: false)
        var renamed: [(from: String, to: String)] = []
        var failures: [FolderMessages.Failure] = []
        for folder in folders {
            let name = folder.lastPathComponent
            // While the folder is still there to be resolved.
            let oldPath = BookID.relativePath(of: folder, in: documents)
            do {
                let moved = try await Task.detached(priority: .userInitiated) {
                    try LibraryFolders(library: documents).move(folder, into: destination)
                }.value
                forget(folderAt: oldPath, movedTo: BookID.relativePath(of: moved, in: documents))
                if moved.lastPathComponent != name { renamed.append((name, moved.lastPathComponent)) }
            } catch {
                failures.append(FolderMessages.Failure(name: name, error: error))
            }
        }
        endActivity()
        noteLibraryChanged()
        notice = FolderMessages.moved(renamed: renamed, failures: failures)
    }

    /// Deletes each folder with everything in it. Only called after the owner confirmed on a
    /// card that named what goes: this cannot be undone.
    func deleteFolders(_ folders: [URL]) async {
        let folders = outermost(folders)
        guard activity == nil, !folders.isEmpty else { return }
        let documents = documents
        let assertion = BackgroundAssertion(name: "Deleting folders")
        defer { assertion.end() }
        // A large folder takes a while to remove; see `importPicked`.
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = false }
        _ = beginActivity(
            folders.count == 1
                ? String(localized: "Deleting “\(folders[0].lastPathComponent)”", comment: "Progress. The placeholder is a folder's name.")
                : String(localized: "Deleting \(folders.count) Folders", comment: "Progress. The placeholder is a count, 2 or more."),
            usesVault: false)
        var failures: [FolderMessages.Failure] = []
        var unfinished = 0
        for folder in folders {
            let path = BookID.relativePath(of: folder, in: documents)
            do {
                try await Task.detached(priority: .userInitiated) {
                    try LibraryFolders(library: documents).delete(folder)
                }.value
                forget(folderAt: path, movedTo: nil)
            } catch LibraryFolders.Failure.deletionUnfinished {
                // Out of the library all the same; what is left is hidden and goes at the next start.
                forget(folderAt: path, movedTo: nil)
                unfinished += 1
            } catch {
                failures.append(FolderMessages.Failure(name: folder.lastPathComponent, error: error))
            }
        }
        endActivity()
        noteLibraryChanged()
        notice = FolderMessages.deleted(unfinished: unfinished, failures: failures)
    }

    /// Removes what an import or a deletion left behind when the app was stopped in the middle
    /// of one. Called as the app's window appears; skipped while anything runs, since a window
    /// can appear again during an operation, whose staging folder this would take from under it.
    func removeLeftovers() async {
        guard activity == nil else { return }
        let documents = documents
        await Task.detached(priority: .utility) {
            FolderImporter.removeStaleStaging(in: documents)
            LibraryFolders.removeStaleStaging(in: documents)
        }.value
    }

    /// Each folder once, and none that lies inside another of them: that one goes with its
    /// parent, and acting on it afterwards would only report that it is gone.
    private func outermost(_ folders: [URL]) -> [URL] {
        let paths = folders.map { BookID.relativePath(of: $0, in: documents) }
        return LibraryFolders.outermost(of: paths).map { folders[$0] }
    }

    /// The folder that was at `oldPath` below Documents is there no longer. What is remembered
    /// about it and everything below it by path goes with it to `newPath`, or is dropped when it
    /// was deleted (`nil`); covers and details read from it are forgotten, and shelves browsed
    /// into inside it, on either tab, are closed, since their folders are not where they were.
    private func forget(folderAt oldPath: String, movedTo newPath: String?) {
        if let newPath {
            settingsStore.moveSettings(fromFolderAt: oldPath, to: newPath)
            favorites.moveVisible(fromFolderAt: oldPath, to: newPath)
        } else {
            let isInFolder = { (bookID: String) in BookID.isFolderBook(bookID, atOrBelow: oldPath) }
            settingsStore.removeSettings(whereBookID: isInFolder)
            favorites.removeVisible(where: isInFolder)
        }
        EntryDetailsCache.shared.purge(folderAt: oldPath)
        ThumbnailCache.shared.purge(.folder(relativePath: oldPath))
        closeShelves(atOrBelow: oldPath)
    }
}

/// What the owner is told about a new folder, a move or a deletion. Only names of visible
/// folders are used, never anything of a locked one.
enum FolderMessages {
    struct Failure {
        let name: String
        let error: any Error
    }

    /// What a move's progress and its picker say: the folder's name, or how many.
    static func moving(_ names: [String]) -> String {
        names.count == 1
            ? String(
                localized: "Moving “\(names[0])”",
                comment: "Progress, and the subtitle of the sheet that picks where to move. The placeholder is a folder's name.")
            : String(
                localized: "Moving \(names.count) Folders",
                comment: "Progress, and the subtitle of the sheet that picks where to move. The placeholder is a count, 2 or more.")
    }

    /// `nil` when every folder moved under its own name: the library shows that.
    static func moved(renamed: [(from: String, to: String)], failures: [Failure]) -> AppNotice? {
        if let first = failures.first {
            let others = failures.count - 1
            let firstFailure = String(
                localized: "“\(first.name)”: \(reason(first.error))",
                comment: "Alert message. The first placeholder is a folder's name, the second one sentence saying what went wrong with it.")
            return AppNotice(
                title: failures.count == 1
                    ? String(localized: "Couldn’t Move the Folder", comment: "Alert title.")
                    : String(localized: "Couldn’t Move \(failures.count) Folders", comment: "Alert title. The placeholder is a count, 2 or more."),
                message: others == 0
                    ? firstFailure
                    : Sentences.join(
                        firstFailure,
                        String(
                            localized: "\(others) other folders couldn’t be moved either.",
                            comment: "Second sentence of an alert about folders that couldn't be moved. The placeholder is a count, 1 or more.")))
        }
        guard let first = renamed.first else { return nil }
        let others = renamed.count - 1
        let firstRename = String(
            localized: "A folder called “\(first.from)” was already there, so the one you moved is now “\(first.to)”.",
            comment: "Alert message after a move. The first placeholder is the folder's name, the second the name it got instead (the same name with a number after it).")
        return AppNotice(
            title: renamed.count == 1
                ? String(localized: "Moved Under Another Name", comment: "Alert title after one folder was moved and renamed.")
                : String(localized: "Moved Under Other Names", comment: "Alert title after several folders were moved and renamed."),
            message: others == 0
                ? firstRename
                : Sentences.join(
                    firstRename,
                    String(
                        localized: "\(others) other folders were renamed the same way.",
                        comment: "Second sentence of an alert about folders renamed by a move. The placeholder is a count, 1 or more.")))
    }

    /// `nil` when everything asked for is gone.
    static func deleted(unfinished: Int, failures: [Failure]) -> AppNotice? {
        if let first = failures.first {
            let others = failures.count - 1
            let firstFailure = String(
                localized: "“\(first.name)”: \(reason(first.error))",
                comment: "Alert message. The first placeholder is a folder's name, the second one sentence saying what went wrong with it.")
            return AppNotice(
                title: failures.count == 1
                    ? String(localized: "Couldn’t Delete the Folder", comment: "Alert title.")
                    : String(localized: "Couldn’t Delete \(failures.count) Folders", comment: "Alert title. The placeholder is a count, 2 or more."),
                message: others == 0
                    ? firstFailure
                    : Sentences.join(
                        firstFailure,
                        String(
                            localized: "\(others) other folders couldn’t be deleted either.",
                            comment: "Second sentence of an alert about folders that couldn't be deleted. The placeholder is a count, 1 or more.")))
        }
        guard unfinished > 0 else { return nil }
        return AppNotice(
            title: String(localized: "Deletion Not Finished", comment: "Alert title."),
            message: String(
                localized: "It is out of your library, but part of it couldn’t be removed yet. Orihon tries again the next time it opens.",
                comment: "Alert message after a deletion: the folder is gone from the library, but some of its files stay hidden until the app next opens."))
    }

    static func reason(_ error: any Error) -> String {
        switch error as? LibraryFolders.Failure {
        case .notAFolderOfTheLibrary:
            String(localized: "It is no longer a folder in your library.", comment: "Why a folder couldn't be moved or deleted.")
        case .destinationNotAFolder:
            String(localized: "The folder to put it in is no longer in your library.", comment: "Why a folder couldn't be moved or made.")
        case .intoItself:
            String(localized: "A folder can’t be moved into itself.", comment: "Why a folder couldn't be moved.")
        case .alreadyThere:
            String(localized: "It is already in that folder.", comment: "Why a folder couldn't be moved.")
        case .invalidName:
            String(
                localized: "A name can’t be empty, start with a period, or contain “/” or “:”.",
                comment: "Shown under the name field of a new folder. Keep the characters / and : as they are.")
        case .nameTaken:
            String(
                localized: "Something with that name is already there.",
                comment: "Shown under the name field of a new folder, and why a folder couldn't be moved.")
        case .deletionUnfinished, nil:
            String(localized: "Orihon couldn’t change it.", comment: "Why a folder couldn't be moved or deleted, when nothing more is known.")
        }
    }
}
