import Foundation

/// Runs `body` with a new, empty directory and removes it afterwards, whatever happens.
@discardableResult
func withTemporaryDirectory<T>(_ body: (URL) throws -> T) throws -> T {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("OrihonCoreTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    return try body(directory)
}

/// The same, for a test that awaits inside it.
@discardableResult
func withTemporaryDirectory<T>(_ body: (URL) async throws -> T) async throws -> T {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("OrihonCoreTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    return try await body(directory)
}

/// Creates each path under `root`: a path ending in "/" is a folder, anything else a file
/// holding `contents`. Intermediate folders are created as needed.
func makeTree(_ paths: [String], in root: URL, contents: Data = Data()) throws {
    for path in paths {
        let url = root.appendingPathComponent(path)
        if path.hasSuffix("/") {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        } else {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try contents.write(to: url)
        }
    }
}

/// The path of `url` below `root`, such as "Shelf/B/1.png". Compares by path components so
/// tests do not depend on how the temporary directory is spelled (`/var` or `/private/var`).
func relativePath(_ url: URL?, in root: URL) -> String? {
    guard let url else { return nil }
    let components = url.pathComponents
    guard let rootIndex = components.lastIndex(of: root.lastPathComponent) else { return url.path }
    return components[(rootIndex + 1)...].joined(separator: "/")
}

/// Sets or clears the mark a Mac sets with "Locked" in a file's Info window (the user-immutable
/// flag) on what is at `url`. A test that leaves one set must clear it, or the temporary
/// directory cannot be removed.
func setLockedMark(_ isLocked: Bool, at url: URL) throws {
    guard chflags(url.path, isLocked ? UInt32(UF_IMMUTABLE) : 0) == 0 else {
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}

/// Whether what is at `url` carries the "locked" mark.
func hasLockedMark(at url: URL) throws -> Bool {
    var status = stat()
    guard lstat(url.path, &status) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    return status.st_flags & UInt32(UF_IMMUTABLE | UF_APPEND) != 0
}
