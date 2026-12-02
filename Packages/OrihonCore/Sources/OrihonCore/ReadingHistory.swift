import Foundation

/// When visible books were last opened, for sorting by "Recently read".
///
/// A book counts its own last opening. A folder counts the most recent opening of any book at or
/// below it, so a series being read sorts to the top of the shelf that holds it. Built from the
/// per-book settings (`BookSettingsStore.lastOpenedDates()`), in memory only. Locked books' dates
/// are in the vault's record (`LockedContentState.lastRead`), never here.
public struct ReadingHistory: Sendable {
    /// Each `folder:` path, and every folder above it, with the most recent opening at or below.
    private var latestByFolderPath: [String: Date] = [:]

    public init() {}

    public init(lastOpened: [String: Date]) {
        for (bookID, date) in lastOpened {
            guard var path = BookID.folderPath(of: bookID) else { continue }
            // Up through the parent folders. A folder already as recent as this has parents that
            // are too, so the walk stops there.
            while true {
                if let known = latestByFolderPath[path], known >= date { break }
                latestByFolderPath[path] = date
                guard let parent = PathNames.parent(of: path) else { break }
                path = parent
            }
        }
    }

    /// The most recent opening of the book at `relativePath` below Documents or of any book
    /// below it; `nil` when none was ever opened.
    public func lastRead(atOrBelow relativePath: String) -> Date? {
        latestByFolderPath[relativePath]
    }
}
