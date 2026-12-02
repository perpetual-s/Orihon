import Foundation

/// A subfolder as one listing of its parent sees it: enough to show, sort and search it before
/// anything inside it has been read.
public struct ListedFolder: Hashable, Sendable {
    public let url: URL
    /// The folder name, for display.
    public let name: String
    /// The folder's content modification date, which changes when something is added to,
    /// removed from or renamed in it (Finder's "Date Modified"); `nil` if it could not be read.
    public let modificationDate: Date?

    public init(url: URL, name: String, modificationDate: Date?) {
        self.url = url
        self.name = name
        self.modificationDate = modificationDate
    }
}

/// What one listing of a folder shows, without opening any subfolder: its subfolders by name and
/// date, and its own pages.
///
/// Whether a subfolder is a book or a shelf, how many pages or items it has, and its cover are
/// found by `LibraryScanner.entry(forFolder:)`, which lists that subfolder. A library with
/// thousands of folders can be shown from this alone and the rest read for what is on screen.
public struct FolderListing: Sendable {
    /// The folder that was listed.
    public let directory: URL
    /// Its visible subfolders in natural (Finder) name order. A subfolder that cannot be listed
    /// is still here; that is found out only when its entry is read.
    public let subfolders: [ListedFolder]
    /// The images lying directly in the folder, in natural order: its own pages.
    public let pageURLs: [URL]

    public init(directory: URL, subfolders: [ListedFolder], pageURLs: [URL]) {
        self.directory = directory
        self.subfolders = subfolders
        self.pageURLs = pageURLs
    }

    /// The entry for the folder's own pages, which browsing into it shows first; `nil` when it
    /// has none.
    public var ownPagesEntry: LibraryEntry? {
        guard let firstPage = pageURLs.first else { return nil }
        return LibraryEntry(
            url: directory, name: directory.lastPathComponent,
            kind: .book(pageCount: pageURLs.count), coverURL: firstPage, isOwnPages: true)
    }
}
