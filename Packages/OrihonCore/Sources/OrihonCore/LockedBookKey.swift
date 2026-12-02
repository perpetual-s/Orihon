import Foundation

/// A book, or a shelf, inside a locked folder, as the app remembers it inside the vault: the vault
/// item's random ID and the directory within the item.
///
/// Inside the vault names are allowed, so a book is named by where it is. Earlier builds, which
/// kept this state outside the vault, named it by the index of its first file instead; that
/// changes meaning if files are ever grouped into books differently, and it cannot describe a
/// shelf at all.
public struct LockedBookKey: Hashable, Codable, Sendable {
    public let itemID: UUID
    /// `/`-separated, as the vault lists it (`VaultBookInfo.relativeDirectory`); `""` for the
    /// item's top folder.
    public let directory: String

    public init(itemID: UUID, directory: String) {
        self.itemID = itemID
        self.directory = directory
    }

    /// Whether `other` is this directory or inside it, in the same item. "Vol 1" does not contain
    /// "Vol 10".
    public func contains(_ other: LockedBookKey) -> Bool {
        guard other.itemID == itemID else { return false }
        return directory.isEmpty || PathNames.path(other.directory, below: directory) != nil
    }

    /// The directory of a path below Documents, taken relative to the locked folder at
    /// `folderPath`; `nil` when the path is not at or below it.
    static func directory(ofPath path: String, inFolderAt folderPath: String) -> String? {
        PathNames.path(path, below: folderPath)
    }
}
