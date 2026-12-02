import Foundation

/// Which of an archive's entries are unpacked, and where each goes inside the folder an import
/// makes: the rules of the design's "What is unpacked from an archive", apart from any one
/// archive format.
///
/// What is unpacked is what the library would list, as an imported folder holds it: files and
/// folders whose every name is visible (no leading period, no `__MACOSX`), with their structure,
/// so chapters in folders become a shelf of books. Links, devices and pipes are left out. Where
/// everything lies inside one top folder, that wrapper is dropped, so "Title.cbz" holding
/// "Title/001.jpg" becomes the book "Title" and not a shelf of one.
///
/// An entry's place is built from its own names and nothing else, each checked: a path is cut at
/// every "/" and "\" (old Windows tools wrote the second), "." and empty names are passed over,
/// and an entry that is absolute, starts with a drive letter, climbs with "..", or holds a NUL is
/// not unpacked at all. A name longer than a file name may be is shortened, keeping its
/// extension, since a wrong guess at an old archive's encoding can lengthen names, and checked
/// again: one that shortening would leave empty or hidden is not unpacked. What the file system
/// refuses in a name is made something it takes (`storable`), since a wrong guess can produce
/// it too. Nothing here fails an import.
///
/// Two entries for one place (an archive written twice over, or one name spelled composed and
/// decomposed) unpack the first; a file standing where a folder is needed, or the other way
/// round, keeps whichever came first.
///
/// Worked out in time and memory in proportion to the names' length, however deep the folders:
/// places are kept as a tree of names, and a folder's path is put together only when it is made.
struct ArchiveLayout {
    /// One entry as the archive lists it.
    struct Item {
        /// Its path, with "/" (or "\") between names.
        let path: String
        let isFolder: Bool
        /// A link, device or pipe: never unpacked.
        let isNotAFileOrFolder: Bool

        init(path: String, isFolder: Bool, isNotAFileOrFolder: Bool = false) {
            self.path = path
            self.isFolder = isFolder
            self.isNotAFileOrFolder = isNotAFileOrFolder
        }
    }

    /// A file to unpack: the item's position in the list given, and its place below the import's
    /// folder, checked names joined by "/".
    struct File: Equatable {
        let item: Int
        let path: String
    }

    /// The files to unpack, in the order listed.
    let files: [File]

    /// The folders to make, each before what it holds, empty ones included, as paths of checked
    /// names joined by "/". Each path is put together as it is asked for.
    var folders: LazyMapSequence<[Int], String> {
        folderNodes.lazy.map { [places] node in
            var names: [String] = []
            var current = node
            while current != 0 {
                names.append(places[current].name)
                current = places[current].parent
            }
            return names.reversed().joined(separator: "/")
        }
    }

    /// The longest name the file system takes, in UTF-16 code units: on APFS (macOS 27.2,
    /// 2026-11-28) a name of 255 Hangul syllables, 765 bytes of UTF-8, is stored, and one of 256
    /// is refused, as is one of 128 emoji, 512 bytes, against 127.
    static let nameLengthLimit = 255

    /// A folder or a file of the import, below its parent (0 is the import's own folder),
    /// with the places below a folder by their composed names: a file system that ignores the
    /// difference between a composed and a decomposed spelling (APFS does) sees them as one.
    private struct Place {
        let name: String
        let parent: Int
        let isFolder: Bool
        var children: [String: Int] = [:]
    }

    private let places: [Place]
    private let folderNodes: [Int]

    /// Lays out `items`. Throws only `CancellationError`, looked for every few thousand items.
    init(_ items: [Item]) throws {
        var kept: [(item: Int, names: [String], isFolder: Bool)] = []
        for (index, item) in items.enumerated() where !item.isNotAFileOrFolder {
            if index % 4096 == 0 { try Task.checkCancellation() }
            guard let names = Self.checkedNames(of: item.path) else { continue }
            kept.append((index, names, item.isFolder))
        }
        // One top folder holding everything, files only below it, is a wrapper.
        if let top = kept.first?.names.first,
           kept.allSatisfy({ $0.names.first == top && ($0.names.count > 1 || $0.isFolder) }),
           kept.contains(where: { $0.names.count > 1 }) {
            kept = kept.compactMap { $0.names.count > 1 ? ($0.item, Array($0.names.dropFirst()), $0.isFolder) : nil }
        }

        var places = [Place(name: "", parent: 0, isFolder: true)]
        var folderNodes: [Int] = [], files: [File] = []
        /// The folder at `names`, made where missing; `nil` when a file stands on the way.
        func folder(at names: ArraySlice<String>) -> Int? {
            var current = 0
            for name in names {
                let key = name.precomposedStringWithCanonicalMapping
                if let child = places[current].children[key] {
                    guard places[child].isFolder else { return nil }
                    current = child
                } else {
                    places.append(Place(name: name, parent: current, isFolder: true))
                    places[current].children[key] = places.count - 1
                    current = places.count - 1
                    folderNodes.append(current)
                }
            }
            return current
        }
        for (count, entry) in kept.enumerated() {
            if count % 4096 == 0 { try Task.checkCancellation() }
            if entry.isFolder {
                _ = folder(at: entry.names[...])
                continue
            }
            guard let parent = folder(at: entry.names.dropLast()), let name = entry.names.last else { continue }
            let key = name.precomposedStringWithCanonicalMapping
            guard places[parent].children[key] == nil else { continue }
            places.append(Place(name: name, parent: parent, isFolder: false))
            places[parent].children[key] = places.count - 1
            files.append(File(item: entry.item, path: entry.names.joined(separator: "/")))
        }
        self.places = places
        self.folderNodes = folderNodes
        self.files = files
    }

    /// The names of `path` to place it by, or `nil` when it is not unpacked.
    static func checkedNames(of path: String) -> [String]? {
        let parts = path.unicodeScalars.split(omittingEmptySubsequences: false) { $0 == "/" || $0 == "\\" }
            .map { String(String.UnicodeScalarView($0)) }
        // Absolute: from the root, or from a drive ("C:").
        guard let first = parts.first, !first.isEmpty, !isDriveLetter(first) else { return nil }
        var names: [String] = []
        for part in parts where !part.isEmpty && part != "." {
            let part = storable(part)
            guard isPlaceable(part), let name = shortened(part), isPlaceable(name) else { return nil }
            names.append(name)
        }
        return names.isEmpty ? nil : names
    }

    /// The most combining marks in a row a name may hold: APFS refuses a name with more than 31
    /// (measured on macOS 27.2, 2026-11-28, with U+0301).
    static let combiningRunLimit = 31

    /// `name` as the file system will store it: a code point not yet assigned, or one that is no
    /// character at all (U+FFFE, U+FFFF and their kin), which APFS refuses (an independent
    /// review measured U+0378, U+E0000, U+FFFE, U+FFFF and U+10FFFF), becomes U+FFFD; and a
    /// character carrying more than `combiningRunLimit` combining marks once decomposed, as the
    /// file system counts them, is written decomposed with the rest of them left out, the other
    /// characters as they were. A name the file system takes already comes back exactly as it was.
    static func storable(_ name: String) -> String {
        func isRefused(_ scalar: Unicode.Scalar) -> Bool {
            scalar.properties.isNoncharacterCodePoint || scalar.properties.generalCategory == .unassigned
        }
        var result = name
        if result.unicodeScalars.contains(where: isRefused) {
            result = String(String.UnicodeScalarView(result.unicodeScalars.map { isRefused($0) ? "\u{FFFD}" : $0 }))
        }
        // A run of marks belongs to the character they follow, so each character is looked at
        // on its own, decomposed; a run that starts a name is a character of its own too.
        func longestRun(_ scalars: String.UnicodeScalarView) -> Int {
            var run = 0, longest = 0
            for scalar in scalars {
                run = scalar.properties.canonicalCombiningClass == .notReordered ? 0 : run + 1
                longest = max(longest, run)
            }
            return longest
        }
        guard longestRun(result.decomposedStringWithCanonicalMapping.unicodeScalars) > combiningRunLimit else { return result }
        var kept = String.UnicodeScalarView()
        for character in result {
            let decomposed = String(character).decomposedStringWithCanonicalMapping.unicodeScalars
            guard longestRun(decomposed) > combiningRunLimit else {
                kept.append(contentsOf: String(character).unicodeScalars)
                continue
            }
            var run = 0
            for scalar in decomposed {
                run = scalar.properties.canonicalCombiningClass == .notReordered ? 0 : run + 1
                if run <= combiningRunLimit { kept.append(scalar) }
            }
        }
        return String(kept)
    }

    /// Whether `name` can be one name of a place: not empty, not "." or "..", no NUL, and one
    /// the library would list.
    private static func isPlaceable(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.unicodeScalars.contains("\0") && LibraryScanner.isListed(name: name)
    }

    private static func isDriveLetter(_ name: String) -> Bool {
        let scalars = Array(name.unicodeScalars)
        return scalars.count == 2 && scalars[1] == ":" && (("a"..."z").contains(scalars[0]) || ("A"..."Z").contains(scalars[0]))
    }

    /// `name`, or as much of its start as fits in `nameLengthLimit` with its extension kept, cut
    /// between characters; between scalars when the first character alone is too long (a letter
    /// carrying hundreds of combining marks). `nil` when nothing of it fits.
    static func shortened(_ name: String) -> String? {
        guard name.utf16.count > nameLengthLimit else { return name }
        let fileExtension = PageFileNames.fileExtension(of: name).map { "." + $0 } ?? ""
        let keptExtension = fileExtension.utf16.count <= 32 ? fileExtension : ""
        let stem = String(String.UnicodeScalarView(name.unicodeScalars.dropLast(keptExtension.unicodeScalars.count)))
        let room = nameLengthLimit - keptExtension.utf16.count
        var kept = "", used = 0
        for character in stem {
            guard used + character.utf16.count <= room else { break }
            kept.append(character)
            used += character.utf16.count
        }
        if kept.isEmpty {
            var scalars = String.UnicodeScalarView()
            for scalar in stem.unicodeScalars {
                guard used + scalar.utf16.count <= room else { break }
                scalars.append(scalar)
                used += scalar.utf16.count
            }
            kept = String(scalars)
        }
        return kept.isEmpty ? nil : kept + keptExtension
    }
}

/// The names given to pages taken out of an EPUB or a PDF, and the parts of a file name the
/// importers look at.
enum PageFileNames {
    /// The name of page `number`, counted from 1, of `count`: the number zero-padded to at least
    /// three digits and to as many as `count` has, so names sort in page order, then `.` and
    /// `fileExtension`. "001.jpg", "002.png", …; "0001.jpg" in a book of 1,000 pages or more.
    static func name(ofPage number: Int, of count: Int, fileExtension: String) -> String {
        let width = max(3, String(max(count, number)).count)
        let digits = String(number)
        return String(repeating: "0", count: max(0, width - digits.count)) + digits + "." + fileExtension
    }

    /// What follows the last period of `name`, cut by scalar; `nil` when nothing does, or the
    /// period starts the name.
    static func fileExtension(of name: String) -> String? {
        let scalars = name.unicodeScalars
        guard let dot = scalars.lastIndex(of: "."), dot != scalars.startIndex else { return nil }
        let after = scalars[scalars.index(after: dot)...]
        return after.isEmpty ? nil : String(String.UnicodeScalarView(after))
    }

    /// Whether the library shows a file of this name as a page.
    static func isPage(_ name: String) -> Bool {
        fileExtension(of: name).map { LibraryScanner.imageExtensions.contains($0.lowercased()) } ?? false
    }
}
