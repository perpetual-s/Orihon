import Foundation
import OrihonCore

/// A visible book or shelf as a list shows it before anything inside it has been read: its
/// folder, title, ID and date come from one listing of its parent. Whether it is a book or a
/// shelf, its count and its cover are read once it is on screen (see `EntryDetails`), unless the
/// item already carries them (`knownEntry`).
struct LibraryItem: Identifiable, Hashable, Sendable {
    let url: URL
    /// What the list calls it: the folder name, "Loose Pages", or its path in Favorites and Recent.
    let title: String
    /// `folder:` and the path below Documents; it identifies the item in lists, settings,
    /// favorites and the details cache.
    let bookID: String
    let modificationDate: Date?
    /// The entry when the item comes with it and its cell need not read the folder: the listed
    /// folder's own pages, and every book in Recent, which reads each folder as it finds it.
    let knownEntry: LibraryEntry?

    var id: String { bookID }

    var relativePath: String { BookID.folderPath(of: bookID) ?? "" }

    /// The pages lying directly in the folder being listed, shown first as one book.
    var isOwnPages: Bool { knownEntry?.isOwnPages == true }

    /// Whether the item's folder is the library itself: its loose pages, as Recent and Favorites
    /// show them. They are read like any book, but never locked, moved or deleted from there:
    /// each would act on Documents with everything in it.
    var isLibraryItself: Bool { relativePath.isEmpty }

    /// Whether this item is the folder at `path` or inside it.
    func isAtOrBelow(_ path: String) -> Bool {
        BookID.isFolderBook(bookID, atOrBelow: path)
    }

    /// What pages lying loose at the top of Documents are called: "Documents" means nothing to
    /// the reader. Only shown; nothing is kept or sorted by it apart from the listing on screen.
    static var loosePagesTitle: String {
        String(
            localized: "Loose Pages",
            comment: "Title of the book made of page images lying at the top of the library, outside any folder.")
    }
}

extension LibraryItem {
    /// The folder at `path` below Documents, for a list that shows it away from its parent's
    /// listing (Favorites, Recent): titled with its path, and read from the folder's own
    /// attributes with nothing listed. `nil` when nothing is there that its parent's listing
    /// would show. Touches the disk.
    init?(folderAt path: String, in documents: URL, scanner: LibraryScanner) {
        guard let folder = scanner.listedFolder(at: documents.appendingPathComponent(path, isDirectory: true)) else { return nil }
        self.init(
            url: folder.url,
            title: Self.title(ofFolderAt: path),
            bookID: BookID.folder(relativePath: path),
            modificationDate: folder.modificationDate,
            knownEntry: nil)
    }

    /// The folder's path below Documents, so a chapter shown away from its shelf still says
    /// which series it belongs to, as a locked book's title does.
    static func title(ofFolderAt path: String) -> String {
        path.isEmpty ? loosePagesTitle : PathNames.of(path).joined(separator: " › ")
    }

    /// This item carrying `entry`, read already, so its cell shows it at once: in Recent, the
    /// book the folder is or, for a shelf, its own pages.
    func standing(for entry: LibraryEntry) -> LibraryItem {
        LibraryItem(url: url, title: title, bookID: bookID, modificationDate: modificationDate, knownEntry: entry)
    }
}
