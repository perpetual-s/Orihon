import Foundation
import OrihonCore

/// Arranging locked books into folders without removing a lock: a new folder, books and folders
/// moved into another, an empty folder removed (`LockedFolders` in OrihonCore holds the rules).
///
/// Only the vault's record changes, where the arrangement is kept with everything else the app
/// remembers about locked books; nothing sealed is touched, so each of these is instant and
/// none can lose a book. They work only while the vault is open and its record can be written,
/// and not while a lock or a lock's removal runs, whose listing is about to change.
extension AppModel {
    /// What the listing of the locked folder at `folder` (`""` for the top) shows, in `order` and
    /// filtered by `query` (`LockedArrangement.listing`): nothing while the vault is locked or
    /// presents as locked. A book is dated by when it was locked, as in the flat list before.
    func lockedListing(of folder: String, matching query: String, order: LibraryOrder) -> [LockedListingEntry] {
        guard vaultState == .unlocked else { return [] }
        let state = lockedContent.state
        let books = lockedBooksByKey
        return lockedArrangement.listing(
            of: folder, matching: query, order: order, date: { books[$0]?.item.lockedAt }, lastRead: state.lastRead)
    }

    /// Makes an empty locked folder called `name` in `folder` (`""` for the top). Returns `nil`
    /// when it was made, or what to tell the owner about the name so it can be typed again.
    func createLockedFolder(named name: String, in folder: String) -> String? {
        guard let refusal = arrange({ state in try self.lockedFolders.createFolder(named: name, in: folder, state: &state) }) else {
            return nil
        }
        return LockedFolderMessages.reason(refusal)
    }

    /// Moves the locked books and folders into `destination` (`""` for the top), then says which
    /// folders could not go.
    func moveLocked(books: [LockedBookKey], folders: [String], into destination: String) {
        var refusals: [LockedFolders.Refusal] = []
        if let refusal = arrange({ state in
            refusals = try self.lockedFolders.move(books: books, folders: folders, into: destination, state: &state)
        }) {
            notice = AppNotice(
                title: String(localized: "Couldn’t Move", comment: "Alert title after moving locked books or folders failed."),
                message: LockedFolderMessages.reason(refusal))
        } else if let refused = LockedFolderMessages.moved(refusals: refusals) {
            notice = refused
        }
    }

    /// Removes a locked folder that holds no book. No book is ever removed this way.
    func removeLockedFolder(at folder: String) {
        if let refusal = arrange({ state in try self.lockedFolders.removeFolder(at: folder, state: &state) }) {
            notice = AppNotice(
                title: String(localized: "Couldn’t Remove the Folder", comment: "Alert title after removing an empty locked folder failed."),
                message: LockedFolderMessages.reason(refusal))
        }
    }

    /// Changes the arrangement in the record and shows the books where they now are. Returns
    /// why nothing was changed, or `nil` when it was.
    private func arrange(_ change: (inout LockedContentState) throws -> Void) -> (any Error)? {
        guard activity == nil, !lockIsDeferred, lockedContent.availability == .writable else {
            return LockedFolderMessages.Unavailable()
        }
        let result = lockedContent.update { state in Result { try change(&state) } }
        guard case .success? = result else {
            if case .failure(let error)? = result { return error }
            return LockedFolderMessages.Unavailable()
        }
        rearrangeLockedBooks()
        return nil
    }
}

/// What the owner is told about arranging locked folders. No message names a locked folder or
/// book: a notice stays on screen until it is dismissed, and the vault can lock under it (the
/// rule `VaultMessages` goes by; a first version named the folder that could not be moved, which
/// an automated review caught on 2026-11-27). The folder that did not move is still where it was.
enum LockedFolderMessages {
    /// The vault is locked or busy, or its record is from a newer version of the app.
    struct Unavailable: Error {}

    /// `nil` when everything moved.
    static func moved(refusals: [LockedFolders.Refusal]) -> AppNotice? {
        guard let first = refusals.first else { return nil }
        let reasons = Set(refusals.map(\.failure))
        return AppNotice(
            title: refusals.count == 1
                ? String(localized: "Couldn’t Move the Folder", comment: "Alert title.")
                : String(localized: "Couldn’t Move \(refusals.count) Folders", comment: "Alert title. The placeholder is a count, 2 or more."),
            // One sentence when every folder was refused for the same reason.
            message: reasons.count == 1
                ? reason(first.failure)
                : String(
                    localized: "They are still where they were. \(reason(first.failure))",
                    comment: "Alert message about folders that couldn't be moved. The placeholder is one sentence saying why the first one couldn't."))
    }

    static func reason(_ error: any Error) -> String {
        switch error as? LockedFolders.Failure {
        case .invalidName: FolderMessages.reason(LibraryFolders.Failure.invalidName)
        case .nameTaken:
            String(localized: "A folder with that name is already there.", comment: "Why a locked folder couldn't be made or moved.")
        case .destinationNotAFolder:
            String(localized: "The folder to put it in is no longer there.", comment: "Why a locked book or folder couldn't be moved.")
        case .notAFolder:
            String(localized: "It is no longer there.", comment: "Why a locked folder couldn't be moved or removed.")
        case .intoItself:
            FolderMessages.reason(LibraryFolders.Failure.intoItself)
        case .notEmpty:
            String(localized: "Only a folder with no books in it can be removed.", comment: "Why a locked folder couldn't be removed.")
        case nil:
            String(
                localized: "Locked folders can’t be changed right now. Wait until Orihon has finished what it is doing.",
                comment: "Why locked folders couldn't be arranged: the encrypted storage is closed or busy.")
        }
    }
}
