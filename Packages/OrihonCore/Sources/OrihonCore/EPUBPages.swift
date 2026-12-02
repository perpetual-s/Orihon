import Foundation

/// An EPUB's page images in reading order, for importing a comic kept as an EPUB as a folder of
/// pages (see the design, "Importing comic files").
///
/// `META-INF/container.xml` names the package document; its manifest lists the book's files and
/// its spine the order of the documents read. Each spine document, in order, is searched for the
/// images it shows (`<img src>`, and SVG's `<image href>` or `xlink:href`, which fixed-layout
/// comics wrap each page in), each resolved against that document's own folder and
/// percent-decoded; a spine item that is itself an image counts as showing itself. Each image is
/// a page once, at its first appearance. When the spine shows no image, the manifest's images are
/// the pages, in natural order of their paths, with the designated cover (EPUB 3's
/// `cover-image`, or EPUB 2's `<meta name="cover">`) first. A designated cover the spine does
/// not show is otherwise left out: it is not part of what the book shows when read.
///
/// Only images the library shows are pages (JPEG, PNG, WebP, AVIF, HEIC, GIF, by their
/// extension or their manifest media type); SVG files and text are not. Nothing looks for DRM
/// (the owner's decision): a protected book's images are copied as they are stored and simply
/// do not open.
///
/// Every document is read with `MarkupTags`, which takes well-formed XML and tag soup alike, in
/// time linear in the document and with cancellation looked for as it goes. The system's
/// `XMLParser` read the container and package document at first, and an independent review
/// (2026-11-28) found the libxml2 under it taking time that grows with the square of one tag's
/// attribute count, and memory of 32 to 39 times the document: a 4 MB package of one tag took
/// 126 s, and no cancellation is seen inside a tag.
enum EPUBPages {
    /// A page: the archive entry it comes from, and the extension its file is given.
    struct Page: Equatable {
        let entry: Int
        let fileExtension: String
    }

    /// The most an EPUB's document (its container, package document, or one spine document) may
    /// be, in bytes: a thirty-second of the memory the app can still use. A document is held in
    /// memory while it is read, with what is read out of it. Of documents built to hold the most
    /// (measured on a Mac, 2026-11-28, here and by an independent review), a spine of millions
    /// of distinct ids took the most, up to 7.8 times its size when their count just passed a
    /// point where the set holding them doubles; a manifest of millions of items 1.1 to 1.4
    /// times; page markup about once. So a document at this size takes at most about a quarter
    /// of what is left, and one larger is refused as damaged rather than ending the app. Real
    /// documents are kilobytes, a large package document a few megabytes; only a crafted archive
    /// whose few kilobytes inflate to tens of megabytes comes near. Pages are never held whole and
    /// have no such bound.
    static var documentSizeLimit: Int { Int(clamping: PDFPages.availableMemory() / 32) }

    static let containerPath = "META-INF/container.xml"

    /// Media types of the images the library shows, and the extension each is given.
    static let pageExtensions: [String: String] = [
        "image/jpeg": "jpg", "image/jpg": "jpg", "image/png": "png", "image/gif": "gif", "image/webp": "webp",
        "image/avif": "avif", "image/heic": "heic", "image/heif": "heif",
    ]

    /// Whether `archive` is an EPUB: its `mimetype` says so, or it has the container an EPUB
    /// reader starts from.
    static func isEPUB(_ archive: ZipArchive) throws -> Bool {
        let index = try EntryIndex(archive)
        if index.find(containerPath) != nil { return true }
        guard let mimetype = index.find("mimetype"), archive.entries[mimetype].uncompressedSize <= 256,
              let data = try? archive.contents(of: archive.entries[mimetype], upTo: 256) else { return false }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == "application/epub+zip"
    }

    /// The pages of the EPUB `archive` holds, in reading order. Throws
    /// `ComicFileImporter.Failure.damaged` when it has no package document to read, what
    /// reading an entry throws, and `CancellationError`.
    static func pages(in archive: ZipArchive) throws -> [Page] {
        let documentSizeLimit = documentSizeLimit
        let index = try EntryIndex(archive)
        guard let containerEntry = index.find(containerPath) else { throw ComicFileImporter.Failure.damaged }
        let container = try archive.contents(of: archive.entries[containerEntry], upTo: documentSizeLimit)
        let packagePaths = try packageDocuments(in: container)
        guard let packageEntry = packagePaths.lazy.compactMap({ resolve($0, from: []).flatMap(index.find) ?? index.find($0) }).first
        else { throw ComicFileImporter.Failure.damaged }
        let packageFolder = folder(of: archive.entries[packageEntry].path)
        let package = try Package(try archive.contents(of: archive.entries[packageEntry], upTo: documentSizeLimit)) { href in
            resolve(href, from: packageFolder).flatMap(index.find).map { ($0, archive.entries[$0].path) }
        }

        var pages: [Page] = []
        var seen: Set<Int> = []
        func add(_ entry: Int, mediaTypeExtension: String?) {
            guard !seen.contains(entry), let page = page(entry, in: archive, mediaTypeExtension: mediaTypeExtension) else { return }
            seen.insert(entry)
            pages.append(page)
        }
        // Each document is read once, however often the spine lists it: a second reading could
        // add no page, since each image is a page once.
        var documentsRead: Set<Int> = []
        for idref in package.spine {
            try Task.checkCancellation()
            guard let item = package.items[idref] else { continue }
            if item.pageExtension != nil || PageFileNames.isPage(archive.entries[item.entry].path) {
                add(item.entry, mediaTypeExtension: item.pageExtension)
                continue
            }
            guard documentsRead.insert(item.entry).inserted else { continue }
            let document = archive.entries[item.entry]
            guard !document.isDirectory, !document.isSymbolicLink, !document.isEncrypted else { continue }
            let documentFolder = folder(of: document.path)
            let contents = try archive.contents(of: document, upTo: documentSizeLimit)
            let isInBook = { (reference: String) in resolve(reference, from: documentFolder).flatMap(index.find) != nil }
            try forEachImageReference(in: contents, isInBook: isInBook) { reference in
                if let image = resolve(reference, from: documentFolder).flatMap(index.find) {
                    add(image, mediaTypeExtension: package.images[image] ?? nil)
                }
            }
        }
        let cover = package.cover
        if pages.isEmpty {
            let images = package.images.keys.sorted { naturallyPrecedes(archive.entries[$0].path, archive.entries[$1].path) }
            for (count, image) in images.enumerated() {
                if count % 4096 == 0 { try Task.checkCancellation() }
                add(image, mediaTypeExtension: package.images[image] ?? nil)
            }
            if let cover, let position = pages.firstIndex(where: { $0.entry == cover }) {
                pages.insert(pages.remove(at: position), at: 0)
            }
        }
        // A cover the package names and the spine does not show is not made a page. The pages are
        // what the book shows when it is read, which is the spine; the named cover is the picture
        // for a shelf, and where the spine leaves it out it is usually a second copy of the first
        // page (comic converters write one), so putting it first showed that page twice and moved
        // every spread by one. The first version did put it first (changed 2026-11-28).
        return pages
    }

    /// The names of the folder that holds `path`, a path in the archive, without the empty and
    /// "." names an entry's path may carry ("./OEBPS/…"), as `EntryIndex` keys them.
    private static func folder(of path: String) -> [String] {
        Array(PathNames.of(path).filter { !$0.isEmpty && $0 != "." }.dropLast())
    }

    /// The page an entry makes, with the extension of its own name, or the one of its media type
    /// when its name has none the library shows; `nil` when it is not an image the library shows.
    private static func page(_ entry: Int, in archive: ZipArchive, mediaTypeExtension: String?) -> Page? {
        let file = archive.entries[entry]
        guard !file.isDirectory, !file.isSymbolicLink else { return nil }
        let name = PathNames.of(file.path).last ?? ""
        if PageFileNames.isPage(name), let fileExtension = PageFileNames.fileExtension(of: name) {
            return Page(entry: entry, fileExtension: fileExtension)
        }
        return mediaTypeExtension.map { Page(entry: entry, fileExtension: $0) }
    }

    // MARK: Documents

    /// The package documents `container.xml` names, in order, the first being the book's.
    /// Where the container may be read two ways (`MarkupTags.readings`), the paths of both are
    /// given, the likelier reading's first: the caller takes the first that is in the archive.
    static func packageDocuments(in container: Data) throws -> [String] {
        var paths: [String] = []
        for reading in MarkupTags.readings(of: container) {
            try MarkupTags.scan(reading: reading, names: ["rootfile"], attributes: ["media-type", "full-path"]) { tag in
                guard (tag.attributes["media-type"] ?? "application/oebps-package+xml") == "application/oebps-package+xml",
                      let path = tag.attributes["full-path"], !paths.contains(path) else { return }
                paths.append(path)
            }
        }
        return paths
    }

    /// What the package document says, as far as pages go: the spine, the manifest items it and
    /// the cover name, every manifest image once, and the cover.
    ///
    /// Read in two passes, the spine and EPUB 2's cover first, then the manifest, so that what is
    /// kept is what the pages need and not the whole manifest: a crafted manifest of millions of
    /// items, every one an image naming the same file, held ten times its size in memory when it
    /// was kept whole (an independent review, 2026-11-28). Now memory follows the spine, the
    /// archive's own entries and the ids they share.
    struct Package {
        /// The spine's ids in reading order, each once: listing one again can add no page.
        var spine: [String] = []
        /// The manifest items the spine or EPUB 2's cover names, by id, with the entry each names
        /// and the extension its media type gives a page, if it is one.
        var items: [String: (entry: Int, pageExtension: String?)] = [:]
        /// Every manifest item that is an image, by the entry it names, each once, with its media
        /// type's extension.
        var images: [Int: String?] = [:]
        /// The designated cover image: EPUB 3's `cover-image`, or else EPUB 2's
        /// `<meta name="cover" content="…">`.
        var cover: Int?

        /// Reads `document`, finding each manifest item's file with `entry`, which resolves its
        /// `href` to the entry and the entry's path. Throws only `CancellationError`.
        ///
        /// A document that may be read two ways (`MarkupTags.readings`: a legacy encoding
        /// declared on bytes that are also valid UTF-8) is read both ways, and the reading that
        /// finds more of the book's files is the one kept: the first, the declared one, when they
        /// find as many.
        init(_ document: Data, entry: (String) -> (index: Int, path: String)?) throws {
            let readings = MarkupTags.readings(of: document)
            var best = try Package(reading: readings[0], entry: entry)
            for reading in readings.dropFirst() {
                let other = try Package(reading: reading, entry: entry)
                if other.items.count + other.images.count > best.items.count + best.images.count { best = other }
            }
            self = best
        }

        private init(reading document: Data, entry: (String) -> (index: Int, path: String)?) throws {
            var spineIDs: Set<String> = []
            var coverID: String?
            try MarkupTags.scan(reading: document, names: ["itemref", "meta"], attributes: ["idref", "name", "content"]) { tag in
                if tag.name == "itemref", let idref = tag.attributes["idref"] {
                    if spineIDs.insert(idref).inserted { spine.append(idref) }
                } else if tag.name == "meta", coverID == nil, tag.attributes["name"] == "cover" {
                    coverID = tag.attributes["content"]
                }
            }
            var coverImage: Int?
            try MarkupTags.scan(reading: document, names: ["item"], attributes: ["id", "href", "media-type", "properties"]) { tag in
                guard let id = tag.attributes["id"], let href = tag.attributes["href"], let file = entry(href) else { return }
                let pageExtension = tag.attributes["media-type"].flatMap { pageExtensions[$0.lowercased()] }
                if spineIDs.contains(id) || id == coverID, items[id] == nil { items[id] = (file.index, pageExtension) }
                if pageExtension != nil || PageFileNames.isPage(file.path), images[file.index] == nil {
                    images[file.index] = .some(pageExtension)
                }
                if coverImage == nil, tag.attributes["properties"]?.split(whereSeparator: \.isWhitespace).contains("cover-image") == true {
                    coverImage = file.index
                }
            }
            cover = coverImage ?? coverID.flatMap { items[$0]?.entry }
        }
    }

    /// Calls `found` with each image a spine document shows, as it references it, in document
    /// order.
    ///
    /// A document that may be read two ways (`MarkupTags.readings`) is first read each way only
    /// to count the references `isInBook` knows, and the reading with more of them is the one
    /// `found` is called for: the first, the declared one, when they have as many. Nothing is
    /// kept of a reading but that count.
    static func forEachImageReference(
        in document: Data, isInBook: (String) -> Bool = { _ in true }, _ found: (String) throws -> Void
    ) throws {
        let readings = MarkupTags.readings(of: document)
        var chosen = readings[0]
        if readings.count > 1 {
            var most = -1
            for reading in readings {
                var count = 0
                try forEachImageReference(inReading: reading) { if isInBook($0) { count += 1 } }
                if count > most { (most, chosen) = (count, reading) }
            }
        }
        try forEachImageReference(inReading: chosen, found)
    }

    private static func forEachImageReference(inReading reading: Data, _ found: (String) throws -> Void) throws {
        try MarkupTags.scan(reading: reading, names: ["img", "image"], attributes: ["src", "href", "xlink:href"]) { tag in
            let reference = tag.name == "img" ? tag.attributes["src"] : tag.attributes["xlink:href"] ?? tag.attributes["href"]
            if let reference { try found(reference) }
        }
    }

    /// The path inside the archive that `reference`, a relative URL in a document in the folder
    /// `folder` (its names), points to: without its fragment or query, each name percent-decoded,
    /// "." and ".." resolved. `nil` for a URL with a scheme (`http:`, `data:`), or one that climbs
    /// out of the archive.
    static func resolve(_ reference: String, from folder: [String]) -> String? {
        var scalars = Substring(reference.trimmingCharacters(in: .whitespacesAndNewlines)).unicodeScalars
        if let cut = scalars.firstIndex(where: { $0 == "#" || $0 == "?" }) { scalars = scalars[..<cut] }
        let path = String(String.UnicodeScalarView(scalars))
        guard !path.isEmpty else { return nil }
        // A scheme: letters, digits, "+", "-" or "." before a ":" that comes before any "/".
        if let colon = path.unicodeScalars.firstIndex(of: ":"),
           !path.unicodeScalars[..<colon].contains("/"),
           path.unicodeScalars[..<colon].allSatisfy({ $0.properties.isAlphabetic || ("0"..."9").contains($0) || "+-.".unicodeScalars.contains($0) }) {
            return nil
        }
        var names = path.unicodeScalars.first == "/" ? [] : folder
        for segment in PathNames.of(path) {
            let name = segment.removingPercentEncoding ?? segment
            switch name {
            case "", ".":
                continue
            case "..":
                guard !names.isEmpty else { return nil }
                names.removeLast()
            default:
                names.append(name)
            }
        }
        return names.isEmpty ? nil : names.joined(separator: "/")
    }

    /// The archive's files by path, found exactly, or else in another letter case or Unicode
    /// spelling when only one file matches that way (EPUBs made on Windows get case wrong).
    struct EntryIndex {
        private var exact: [String: Int] = [:]
        private var folded: [String: Int?] = [:]

        init(_ archive: ZipArchive) throws {
            for (position, entry) in archive.entries.enumerated() where !entry.isDirectory {
                if position % 4096 == 0 { try Task.checkCancellation() }
                let path = PathNames.of(entry.path).filter { !$0.isEmpty && $0 != "." }.joined(separator: "/")
                if exact[path] == nil { exact[path] = position }
                let key = Self.fold(path)
                folded[key] = folded[key] == nil ? position : .some(nil)
            }
        }

        func find(_ path: String) -> Int? {
            if let position = exact[path] { return position }
            if let match = folded[Self.fold(path)], let position = match { return position }
            return nil
        }

        private static func fold(_ path: String) -> String {
            path.precomposedStringWithCanonicalMapping.lowercased()
        }
    }
}
