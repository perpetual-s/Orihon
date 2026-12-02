import Foundation

/// The keys cover thumbnails are kept under in memory, and which of them a lock must drop.
///
/// A visible page's key is its path below Documents, worked out from spelling alone against every
/// spelling of Documents (`BookID.spellings(of:)`). Documents is reached as `/var/...` on a device
/// but listed as `/private/var/...`, and Foundation strips `/private` from a standardized path only
/// while that path exists; a key built from an absolute path while a folder exists and a prefix
/// built after a lock has deleted it would then not meet. A path below Documents is the same
/// whichever spelling built the URL, before the lock or after it.
///
/// A locked page's key is its vault item's random ID and the file's index, never a name.
public enum CoverKey {
    private static let filePrefix = "file:"
    private static let lockedPrefix = "vault:"

    /// The key of a visible page file. A file outside Documents keeps its whole path, which no
    /// folder below Documents contains.
    public static func file(at url: URL, documentsSpelled spellings: [String]) -> String {
        let path = BookID.relativePath(ofPath: url.path, inDocumentsSpelled: spellings) ?? url.standardizedFileURL.path
        return filePrefix + path
    }

    /// The key of file `fileIndex` of vault item `itemID`.
    public static func lockedFile(itemID: UUID, fileIndex: Int) -> String {
        "\(lockedPrefix)\(itemID.uuidString):\(fileIndex)"
    }

    /// The covers a lock makes unreadable.
    public enum Scope: Hashable, Sendable {
        /// Every visible page at or below this folder (a path below Documents), just locked.
        case folder(relativePath: String)
        /// Every page of one vault item, whose lock was removed.
        case lockedItem(UUID)
        /// Every page of every vault item, when the vault locks.
        case allLocked
    }

    /// Whether the cover kept under `key` falls in `scope`.
    public static func isKey(_ key: String, in scope: Scope) -> Bool {
        switch scope {
        case .folder(let folderPath):
            guard let path = key.removingPrefix(filePrefix) else { return false }
            return BookID.isPath(path, atOrBelow: folderPath)
        case .lockedItem(let itemID):
            return key.removingPrefix("\(lockedPrefix)\(itemID.uuidString):") != nil
        case .allLocked:
            return key.removingPrefix(lockedPrefix) != nil
        }
    }
}
