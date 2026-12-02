import Foundation

/// A regular file found in a folder that is about to be locked.
struct SourceFile: Equatable {
    let url: URL
    let relativePath: String
    let byteCount: Int
    /// Compared again just before the commit to catch a file rewritten while it was being locked.
    let modificationDate: Date?
    /// Which file it is and when anything about it last changed, compared again like the date. A
    /// file replaced by another of the same size, or rewritten in place with its modification
    /// date put back (as a copy from Finder does), keeps its size and date; it does not keep
    /// both of these. Sealing a large file takes long enough for that to happen meanwhile.
    var identity: FileIdentity?
}

/// A file's inode and status-change time, which no tool can set back.
struct FileIdentity: Equatable {
    let inode: UInt64
    let changeSeconds: Int
    let changeNanoseconds: Int

    /// `nil` if the file cannot be examined. Never follows a link.
    init?(of url: URL) {
        var info = stat()
        guard url.withUnsafeFileSystemRepresentation({ lstat($0!, &info) }) == 0 else { return nil }
        inode = UInt64(info.st_ino)
        changeSeconds = Int(info.st_ctimespec.tv_sec)
        changeNanoseconds = Int(info.st_ctimespec.tv_nsec)
    }
}

/// Lists and validates a folder before anything is changed.
enum SourceScanner {
    private static let resourceKeys: Set<URLResourceKey> = [.fileResourceTypeKey, .fileSizeKey, .contentModificationDateKey]

    /// Every regular file under `root`, recursively, in natural path order (which assigns indices).
    ///
    /// Skips only regular files named `.DS_Store`. Throws ``VaultError/sourceNotAFolder`` when
    /// `root` is missing, not a directory, or a symbolic link (resource values do not follow a
    /// final link); ``VaultError/unsupportedEntry`` for links, sockets and other non-regular
    /// entries; and ``VaultError/sourceHasNoFiles`` when nothing is left. A file may be any size.
    static func scan(_ root: URL) throws -> [SourceFile] {
        guard (try? root.resourceValues(forKeys: [.fileResourceTypeKey]))?.fileResourceType == .directory else {
            throw VaultError.sourceNotAFolder
        }
        var files: [SourceFile] = []
        var pending: [(directory: URL, relativePath: String?)] = [(root, nil)]
        while let (directory, directoryPath) = pending.popLast() {
            for name in try FileSystem.entryNames(of: directory) {
                let child = directory.appendingPathComponent(name, isDirectory: false)
                let relativePath = directoryPath.map { "\($0)/\(name)" } ?? name
                let values = try child.resourceValues(forKeys: resourceKeys)
                switch values.fileResourceType {
                case .directory?:
                    pending.append((child, relativePath))
                case .regular?:
                    // Finder metadata is recreated by Finder and would reveal nothing useful if kept.
                    if name == ".DS_Store" { continue }
                    let byteCount = values.fileSize ?? 0
                    files.append(SourceFile(
                        url: child, relativePath: relativePath, byteCount: byteCount,
                        modificationDate: values.contentModificationDate, identity: FileIdentity(of: child)))
                default:
                    throw VaultError.unsupportedEntry
                }
            }
        }
        guard !files.isEmpty else { throw VaultError.sourceHasNoFiles }
        return files.sorted { NaturalOrder.pathPrecedes($0.relativePath, $1.relativePath) }
    }
}
