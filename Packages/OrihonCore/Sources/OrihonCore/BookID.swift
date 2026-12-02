import Foundation

/// The stable IDs books and shelves are known by.
///
/// A visible folder is `folder:` and its path below Documents, so the ID survives the app
/// container moving on reinstall; per-book settings and favorites of visible folders are stored
/// in UserDefaults under it. A locked book or shelf is `vault:`, the item's random UUID, `/` and
/// its directory inside the item. That form lives only in memory while the vault is open: what
/// is remembered about it is kept in the vault's own record (`LockedContentState`), and every
/// store refuses to write any `vault:` ID to UserDefaults.
///
/// The lock's leak checklist depends on these rules: when a folder is locked, every `folder:` ID
/// at or below it must be found and removed, and nothing belonging to a sibling may be touched.
public enum BookID {
    private static let folderPrefix = "folder:"
    private static let lockedScheme = "vault:"
    private static let uuidLength = 36

    public static func folder(relativePath: String) -> String {
        folderPrefix + relativePath
    }

    /// A locked book's or shelf's ID, for memory only; see the type's description.
    public static func locked(_ key: LockedBookKey) -> String {
        "\(lockedScheme)\(key.itemID.uuidString)/\(key.directory)"
    }

    /// Whether `id` names locked content, in this form or the form earlier builds used. Such an
    /// ID is never written outside the vault.
    public static func isLocked(_ id: String) -> Bool {
        id.removingPrefix(lockedScheme) != nil
    }

    /// The locked book or shelf of a `vault:` ID; `nil` for any other ID, an earlier build's
    /// included.
    public static func lockedKey(of id: String) -> LockedBookKey? {
        guard let (itemID, separator, rest) = lockedParts(of: id), separator == "/" else { return nil }
        return LockedBookKey(itemID: itemID, directory: rest)
    }

    /// The parts of the ID earlier builds gave a locked book, `vault:<item>:<index of its first
    /// file>`, for importing what they left in UserDefaults; `nil` for any other ID.
    public static func legacyLockedBook(of id: String) -> (itemID: UUID, firstFileIndex: Int)? {
        guard let (itemID, separator, rest) = lockedParts(of: id), separator == ":",
              let index = Int(rest), index >= 0, String(index) == rest
        else { return nil }
        return (itemID, index)
    }

    /// The item, the separator after it and what follows. Read by Unicode scalar: a directory
    /// that begins with a combining mark joins the separator before it into one Character.
    private static func lockedParts(of id: String) -> (UUID, Unicode.Scalar, String)? {
        guard let rest = id.removingPrefix(lockedScheme)?.unicodeScalars, rest.count > uuidLength,
              let itemID = UUID(uuidString: String(rest.prefix(uuidLength))) else { return nil }
        let separatorIndex = rest.index(rest.startIndex, offsetBy: uuidLength)
        return (itemID, rest[separatorIndex], String(rest[rest.index(after: separatorIndex)...]))
    }

    /// The path below Documents of a `folder:` ID; `nil` for any other ID.
    public static func folderPath(of id: String) -> String? {
        id.removingPrefix(folderPrefix)
    }

    /// Whether `id` is the folder book at `relativePath` or any book below it.
    ///
    /// A sibling whose name merely starts the same way ("Vol 1" and "Vol 10") does not match.
    public static func isFolderBook(_ id: String, atOrBelow relativePath: String) -> Bool {
        folderPath(of: id).map { isPath($0, atOrBelow: relativePath) } ?? false
    }

    /// Whether `path` is the folder at `folderPath` or anything inside it, both below Documents.
    /// Matched name by name (`PathNames`), so "Vol 1" does not contain "Vol 10" and a folder
    /// whose name begins with a combining mark is still inside its parent, and with Swift string
    /// comparison, so a composed and a decomposed spelling of a name are the same name.
    public static func isPath(_ path: String, atOrBelow folderPath: String) -> Bool {
        PathNames.path(path, below: folderPath) != nil
    }

    /// `url`'s path below `documents`, `/`-separated. Symbolic links are resolved on both sides
    /// because the container is reached through `/var` on a device but listed as `/private/var`.
    public static func relativePath(of url: URL, in documents: URL) -> String {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        let root = documents.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        let relative = path.starts(with: root) ? Array(path.dropFirst(root.count)) : path
        return relative.joined(separator: "/")
    }

    /// Every spelling of `documents`' path, for `relativePath(ofPath:inDocumentsSpelled:)`: as
    /// given, with symbolic links resolved, and with and without `/private`. Touches the disk.
    public static func spellings(of documents: URL) -> [String] {
        let given = documents.standardizedFileURL.path
        let resolved = documents.standardizedFileURL.resolvingSymlinksInPath().path
        var spellings = [given, resolved]
        for path in [given, resolved] {
            spellings.append(path.removingPrefix("/private/").map { "/" + $0 } ?? "/private" + path)
        }
        var seen = Set<String>()
        return spellings.filter { seen.insert($0).inserted }
    }

    /// `path`'s path below Documents, worked out from its spelling alone, so it also works for a
    /// folder that no longer exists, such as one just locked. `spellings` are Documents' own
    /// (`spellings(of:)`). `nil` when `path` is not Documents or inside it.
    public static func relativePath(ofPath path: String, inDocumentsSpelled spellings: [String]) -> String? {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        for documents in spellings {
            if let below = PathNames.path(standardized, below: documents) { return below }
        }
        return nil
    }

    /// A folder path joined with a sub-folder inside it; `""` is the folder itself.
    public static func joined(_ folder: String, _ subfolder: String) -> String {
        subfolder.isEmpty ? folder : folder + "/" + subfolder
    }

    /// The path below Documents of the subfolder `name` listed in the folder at `folderPath`
    /// (`""` for Documents itself). The same as `relativePath(of:in:)` for a subfolder a listing
    /// returns, since a listing never returns a symbolic link, but without touching the disk,
    /// which matters when a folder holds thousands.
    public static func childPath(of folderPath: String, named name: String) -> String {
        folderPath.isEmpty ? name : folderPath + "/" + name
    }
}
