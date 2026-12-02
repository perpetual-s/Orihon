import Foundation

/// A folder shown in the library: a book to read or a shelf to browse into.
public struct LibraryEntry: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// `pageCount` (at least one) images lying directly in the folder, read as one book.
        case book(pageCount: Int)
        /// A folder to browse into: it has no images of its own, or it has images and also
        /// subfolders with something to read. `itemCount` is what browsing into it shows: its
        /// visible subfolders, plus one if it has pages of its own. It can exceed what
        /// `entries(in:)` returns if a subfolder turns out to be unreadable, which is only
        /// found out by listing it.
        case shelf(itemCount: Int)
    }

    public var id: URL { url }
    public let url: URL
    /// The folder name, for display.
    public let name: String
    public let kind: Kind
    /// For a book, its first page. For a shelf, the cover of the first entry inside (in
    /// natural order) that has one, searched to a bounded depth; `nil` if none was found.
    public let coverURL: URL?
    /// For a shelf, the covers of the books after the one `coverURL` shows: one from each of the
    /// following subfolders that has one, in natural order, at most
    /// `LibraryScanner.coversBehindLimit`. A shelf is drawn as these volumes stacked behind its
    /// cover, so a glance tells a few of the books it holds. Empty for a book.
    public let coversBehind: [URL]
    /// True for the one entry that stands for the pages lying directly in the folder being
    /// listed. Its `url` is that folder itself, so it cannot be moved or locked on its own.
    public let isOwnPages: Bool
    /// For a shelf, how many pages lie directly in its folder (0 for none); 0 for a book.
    public let shelfPageCount: Int

    public init(
        url: URL, name: String, kind: Kind, coverURL: URL?, coversBehind: [URL] = [],
        isOwnPages: Bool = false, shelfPageCount: Int = 0
    ) {
        self.url = url
        self.name = name
        self.kind = kind
        self.coverURL = coverURL
        self.coversBehind = coversBehind
        self.isOwnPages = isOwnPages
        self.shelfPageCount = shelfPageCount
    }

    /// This entry with no cover, for keeping while it is not drawn: a shelf browsed into stays
    /// on a tab's path, and the covers it was listed with can lie in a folder that is locked
    /// while it does. Nothing may go on naming a page inside a locked folder, even unseen.
    public var withoutCovers: LibraryEntry {
        LibraryEntry(url: url, name: name, kind: kind, coverURL: nil, isOwnPages: isOwnPages, shelfPageCount: shelfPageCount)
    }

    /// The book that carries this folder's own ID: the book itself, or a shelf's own pages, as
    /// browsing into the shelf shows them first (`FolderListing.ownPagesEntry`); `nil` for a
    /// shelf with no pages of its own. A reading saved under a shelf's ID was a reading of those
    /// pages, so a list of books read shows them in the shelf's place. A shelf's cover is its
    /// first entry's, so with pages of its own it is their first page; the covers stacked behind
    /// it are other books' and are not this book's.
    public var ownPagesBook: LibraryEntry? {
        switch kind {
        case .book:
            return self
        case .shelf:
            guard shelfPageCount > 0 else { return nil }
            return LibraryEntry(url: url, name: name, kind: .book(pageCount: shelfPageCount), coverURL: coverURL, isOwnPages: true)
        }
    }
}

/// Reads folders as a library, following the reading model in `docs/design.md`.
///
/// A folder whose images are all it has to read is a book. Any other folder is a shelf,
/// including one that has pages of its own and subfolders with something to read (a volume
/// with a `_컬러` folder of colour pages inside, say): browsing into it shows its own pages
/// as the first book, then the subfolders, so nothing inside is unreachable.
/// Names starting with "." (including macOS `._` resource forks) and the name `__MACOSX`
/// are ignored, and symbolic links are never followed, so a link cannot pull outside files
/// into the library or form a loop.
/// Everything is listed in natural (Finder) order. All methods do file I/O; call them off
/// the main thread.
public struct LibraryScanner: Sendable {
    /// The file extensions read as pages, lowercased. Matching is case-insensitive.
    public static let imageExtensions: Set<String> = ["webp", "png", "jpg", "jpeg", "avif", "heic", "heif", "gif"]

    /// How many folder levels below a shelf the cover search looks into.
    static let coverSearchDepth = 3

    /// How many folders one shelf's cover search may list, so a shelf full of empty
    /// folders cannot make a library listing slow.
    static let coverSearchListingLimit = 24

    /// How many covers a shelf shows behind its first. A few stand for everything it holds: each
    /// one costs a listing when the shelf is read and a decoded image when it is drawn, so a
    /// shelf never shows a cover for every book in it.
    public static let coversBehindLimit = 2

    public init() {}

    /// What browsing into `directory` shows: its own pages as one book, if it has any, then
    /// its subfolders in natural order.
    ///
    /// This lists every subfolder; for a large folder, show `folderListing(of:)` first and
    /// read entries for what is on screen. Throws only when `directory` cannot be listed; a
    /// subfolder that cannot be listed is left out.
    public func entries(in directory: URL) throws -> [LibraryEntry] {
        let listing = try folderListing(of: directory)
        let subfolderEntries = listing.subfolders.compactMap { entry(for: $0.url) }
        return (listing.ownPagesEntry.map { [$0] } ?? []) + subfolderEntries
    }

    /// One listing of `directory` and nothing more: its subfolders with their names and dates,
    /// and its own pages. No subfolder is opened, so this costs the same however much the
    /// subfolders hold. Throws when `directory` cannot be listed.
    public func folderListing(of directory: URL) throws -> FolderListing {
        let contents = try listing(of: directory, includingDates: true)
        let subfolders = contents.folders.map {
            ListedFolder(url: $0.url, name: $0.url.lastPathComponent, modificationDate: $0.modificationDate)
        }
        return FolderListing(directory: directory, subfolders: subfolders, pageURLs: contents.images)
    }

    /// `folder` as its parent's listing would show it, read from the folder's own attributes
    /// without listing anything. `nil` when that listing would leave it out (a hidden name,
    /// `__MACOSX`, a symbolic link, not a folder) or it does not exist.
    public func listedFolder(at folder: URL) -> ListedFolder? {
        listedFolder(at: folder, named: nil)
    }

    /// As `listedFolder(at:)`, and with `nameOnDisk`, only if the folder is called that on disk.
    /// A disk that ignores letter case, as the Mac's does, finds "Series" when asked for
    /// "series"; a path trusted in that spelling would name a folder that a lock, which compares
    /// names with their case, would not find. The two spellings of a composed and a decomposed
    /// name are the same name here, as everywhere.
    private func listedFolder(at folder: URL, named nameOnDisk: String?) -> ListedFolder? {
        let name = folder.lastPathComponent
        guard Self.isListed(name: name),
              let values = try? folder.resourceValues(
                forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey, .nameKey]),
              values.isSymbolicLink != true, values.isDirectory == true,
              nameOnDisk == nil || values.name == nameOnDisk else { return nil }
        return ListedFolder(url: folder, name: name, modificationDate: values.contentModificationDate)
    }

    /// Whether browsing the library from `documents` reaches the folder at `relativePath`: the
    /// folder and every folder on the way to it is one its parent's listing shows
    /// (`listedFolder(at:)`) under exactly that name, so none is hidden, none is a symbolic link
    /// and none is spelled in another letter case. A path taken from outside the app, such as a
    /// line of a favorites file, is checked with this before it is trusted: looking at the last
    /// folder alone would accept one reached through a link, which a listing never follows and
    /// which could lie anywhere. Touches the disk once a level.
    public func reachesFolder(atPath relativePath: String, in documents: URL) -> Bool {
        var folder = documents
        for name in PathNames.of(relativePath) {
            guard !name.isEmpty, name != ".", name != ".." else { return false }
            folder.appendPathComponent(name, isDirectory: true)
            guard listedFolder(at: folder, named: name) != nil else { return false }
        }
        return true
    }

    /// The entry `folder` has in its parent's listing, as a book or a shelf, for showing it
    /// outside that listing (a favorite, say) or once it is on screen. `nil` when its parent's
    /// listing would leave it out (a hidden name, `__MACOSX`, a symbolic link) or it cannot be
    /// listed, for example because it no longer exists.
    public func entry(forFolder folder: URL) -> LibraryEntry? {
        guard listedFolder(at: folder) != nil else { return nil }
        return entry(for: folder)
    }

    /// The image files directly inside `directory`, in natural order: a book's pages.
    /// Empty when the folder has none. Throws when `directory` cannot be listed.
    public func pageURLs(inBook directory: URL) throws -> [URL] {
        try listing(of: directory).images
    }

    private func entry(for folder: URL) -> LibraryEntry? {
        guard let contents = try? listing(of: folder) else { return nil }
        let name = folder.lastPathComponent
        let subfolders = contents.folders.map(\.url)
        var listingsLeft = Self.coverSearchListingLimit
        // The same bounded search that finds a shelf's covers also answers whether any subfolder
        // has something to read. With pages of its own the shelf's cover is theirs, so every
        // cover found in a subfolder goes behind it.
        let coversInSubfolders = covers(
            among: subfolders,
            upTo: Self.coversBehindLimit + (contents.images.isEmpty ? 1 : 0),
            listingsLeft: &listingsLeft)
        guard let firstPage = contents.images.first else {
            return LibraryEntry(
                url: folder, name: name, kind: .shelf(itemCount: subfolders.count),
                coverURL: coversInSubfolders.first, coversBehind: Array(coversInSubfolders.dropFirst()))
        }
        if !coversInSubfolders.isEmpty {
            // Opening this as a plain book would leave its subfolders unreachable.
            return LibraryEntry(
                url: folder, name: name, kind: .shelf(itemCount: subfolders.count + 1), coverURL: firstPage,
                coversBehind: coversInSubfolders, shelfPageCount: contents.images.count)
        }
        return LibraryEntry(url: folder, name: name, kind: .book(pageCount: contents.images.count), coverURL: firstPage)
    }

    /// One cover from each of `folders`, a shelf's subfolders in natural order, until `count`
    /// are found or the search may list no more: the first page of the first book in each, so
    /// the covers are of different books.
    private func covers(among folders: [URL], upTo count: Int, listingsLeft: inout Int) -> [URL] {
        var found: [URL] = []
        for folder in folders {
            guard found.count < count, listingsLeft > 0 else { break }
            if let cover = firstCover(among: [folder], depth: 1, listingsLeft: &listingsLeft) {
                found.append(cover)
            }
        }
        return found
    }

    /// Depth-first in natural order: the first page of the first book found among
    /// `folders` (which are `depth` levels below the shelf) or inside them.
    private func firstCover(among folders: [URL], depth: Int, listingsLeft: inout Int) -> URL? {
        for folder in folders {
            guard listingsLeft > 0 else { return nil }
            listingsLeft -= 1
            guard let contents = try? listing(of: folder) else { continue }
            if let firstPage = contents.images.first { return firstPage }
            if depth < Self.coverSearchDepth,
               let cover = firstCover(among: contents.folders.map(\.url), depth: depth + 1, listingsLeft: &listingsLeft) {
                return cover
            }
        }
        return nil
    }

    /// Whether a listing shows an entry of this name: hidden names, macOS `._` resource forks
    /// among them, and `__MACOSX` are left out.
    static func isListed(name: String) -> Bool {
        !name.hasPrefix(".") && name != "__MACOSX"
    }

    /// The visible image files and subfolders directly inside a folder, each in natural order.
    private struct Listing {
        var images: [URL] = []
        var folders: [(url: URL, modificationDate: Date?)] = []
    }

    /// `includingDates` also fetches each subfolder's modification date with the listing; only
    /// the listing a screen shows needs it.
    private func listing(of directory: URL, includingDates: Bool = false) throws -> Listing {
        var keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        if includingDates { keys.insert(.contentModificationDateKey) }
        let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))

        var images: [(name: String, url: URL)] = []
        var folders: [(name: String, url: URL, modificationDate: Date?)] = []
        for url in urls {
            let name = url.lastPathComponent
            // The values were prefetched by the listing; a link reports itself, not its target.
            guard Self.isListed(name: name),
                  let values = try? url.resourceValues(forKeys: keys),
                  values.isSymbolicLink != true else { continue }
            if values.isDirectory == true {
                folders.append((name, url, values.contentModificationDate))
            } else if values.isRegularFile == true, Self.imageExtensions.contains(url.pathExtension.lowercased()) {
                images.append((name, url))
            }
        }

        return Listing(
            images: images.sorted { naturallyPrecedes($0.name, $1.name) }.map(\.url),
            folders: folders.sorted { naturallyPrecedes($0.name, $1.name) }.map { ($0.url, $0.modificationDate) })
    }
}

/// Finder's name order, where `2.webp` comes before `10.webp`. Names Finder considers equal
/// fall back to byte order, so a listing sorts the same way every time.
func naturallyPrecedes(_ lhs: String, _ rhs: String) -> Bool {
    switch lhs.localizedStandardCompare(rhs) {
    case .orderedAscending: true
    case .orderedDescending: false
    case .orderedSame: lhs.utf8.lexicographicallyPrecedes(rhs.utf8)
    }
}
