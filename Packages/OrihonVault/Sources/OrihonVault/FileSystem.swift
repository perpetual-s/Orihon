import CryptoKit
import Foundation

/// File operations with the guarantees the vault's commit points depend on: exclusive creation,
/// atomic renames, data flushed to storage, and iOS file protection.
enum FileSystem {
    /// Creates `url` and any missing parents. With `protected`, `url` itself gets complete file
    /// protection on iOS (new files inside inherit it); missing parents are created without it, so
    /// the vault never changes the protection of directories it does not own.
    static func createDirectory(at url: URL, protected: Bool) throws {
        let parent = url.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: parent.path) {
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        }
        try FileManager.default.createDirectory(
            at: url, withIntermediateDirectories: true, attributes: directoryAttributes(protected: protected))
    }

    /// Creates a new file holding `data` (failing if it exists) and flushes it to storage before
    /// returning. With `protected`, the file gets complete file protection on iOS.
    static func write(_ data: Data, to url: URL, protected: Bool) throws {
        try data.write(to: url, options: writingOptions(protected: protected))
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.synchronize()
    }

    /// Creates a new file (failing if it exists), lets `body` write it a piece at a time, and
    /// flushes it to storage before returning: for a file too large to hold in memory. With
    /// `protected`, the file gets complete file protection on iOS from the moment it is created.
    /// If `body` throws, what was written so far is left for the caller to remove.
    static func write(to url: URL, protected: Bool, _ body: (FileHandle) throws -> Void) throws {
        try Data().write(to: url, options: writingOptions(protected: protected))
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try body(handle)
        try handle.synchronize()
    }

    /// The SHA-256 of the file at `url`, read a piece at a time.
    static func sha256(ofFileAt url: URL) throws -> SHA256Digest {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let finished = try autoreleasepool {
                guard let piece = try handle.read(upToCount: 1 << 20), !piece.isEmpty else { return true }
                hasher.update(data: piece)
                return false
            }
            if finished { return hasher.finalize() }
        }
    }

    /// Renames `source` to `destination`, failing with `POSIXError(.EEXIST)` if `destination`
    /// exists. Atomic: `destination` appears complete or not at all.
    static func renameExclusive(_ source: URL, to destination: URL) throws {
        try rename(source, to: destination, flags: UInt32(RENAME_EXCL))
    }

    /// Renames `source` over `destination`, atomically replacing it.
    static func renameReplacing(_ source: URL, to destination: URL) throws {
        try rename(source, to: destination, flags: 0)
    }

    /// Makes earlier writes and renames in `directory` durable: `F_FULLFSYNC` also flushes the
    /// drive's cache, which plain `fsync` does not on Apple platforms. Falls back to `fsync` where
    /// the file system does not support it.
    static func flushDirectory(_ directory: URL) throws {
        let descriptor = directory.withUnsafeFileSystemRepresentation { open($0!, O_RDONLY) }
        guard descriptor >= 0 else { throw currentPOSIXError() }
        defer { close(descriptor) }
        if fcntl(descriptor, F_FULLFSYNC) == 0 { return }
        guard fsync(descriptor) == 0 else { throw currentPOSIXError() }
    }

    static func excludeFromBackup(_ url: URL) throws {
        var url = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }

    /// The names of every entry in `directory`, unfiltered.
    ///
    /// Uses `readdir` because Foundation's listings (`contentsOfDirectory`, `enumerator`) silently
    /// omit AppleDouble names such as `._001.png`. A scan that missed them would let the folder's
    /// deletion destroy files that were never locked. Throws ``VaultError/unsupportedEntry`` for a
    /// name that is not valid UTF-8, since a manifest cannot record it.
    static func entryNames(of directory: URL) throws -> [String] {
        guard let stream = directory.withUnsafeFileSystemRepresentation({ opendir($0!) }) else {
            throw currentPOSIXError()
        }
        defer { closedir(stream) }
        var names: [String] = []
        while true {
            errno = 0
            guard let entry = readdir(stream) else {
                if errno != 0 { throw currentPOSIXError() }
                return names
            }
            let name = try withUnsafeBytes(of: entry.pointee.d_name) { bytes in
                let nameBytes = bytes.prefix(Int(entry.pointee.d_namlen))
                let name = String(decoding: nameBytes, as: UTF8.self)
                // Decoding replaces invalid sequences, so a lossless round trip means valid UTF-8.
                guard name.utf8.elementsEqual(nameBytes) else { throw VaultError.unsupportedEntry }
                return name
            }
            if name != "." && name != ".." {
                names.append(name)
            }
        }
    }

    /// Whether `url` is an existing directory, following symbolic links.
    static func isDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// Whether `url` is `ancestor` or inside it. Compares real paths (`realpath`), so symbolic links
    /// such as `/var` → `/private/var` and letter case on case-insensitive volumes cannot hide the
    /// relation. False when either path does not exist.
    static func isSameOrInside(_ url: URL, _ ancestor: URL) -> Bool {
        guard let path = realComponents(url), let ancestorPath = realComponents(ancestor) else { return false }
        return path.starts(with: ancestorPath)
    }

    private static func realComponents(_ url: URL) -> [String]? {
        guard let resolved = url.withUnsafeFileSystemRepresentation({ realpath($0!, nil) }) else { return nil }
        defer { free(resolved) }
        return URL(fileURLWithFileSystemRepresentation: resolved, isDirectory: true, relativeTo: nil).pathComponents
    }

    private static func rename(_ source: URL, to destination: URL, flags: UInt32) throws {
        let failure: Int32? = source.withUnsafeFileSystemRepresentation { sourcePath in
            destination.withUnsafeFileSystemRepresentation { destinationPath in
                renamex_np(sourcePath!, destinationPath!, flags) == 0 ? nil : errno
            }
        }
        if let failure {
            throw POSIXError(POSIXErrorCode(rawValue: failure) ?? .EIO)
        }
    }

    private static func currentPOSIXError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }

    private static func writingOptions(protected: Bool) -> Data.WritingOptions {
        #if os(iOS)
        protected ? [.withoutOverwriting, .completeFileProtection] : [.withoutOverwriting]
        #else
        [.withoutOverwriting]
        #endif
    }

    private static func directoryAttributes(protected: Bool) -> [FileAttributeKey: Any]? {
        #if os(iOS)
        protected ? [.protectionKey: FileProtectionType.complete] : nil
        #else
        nil
        #endif
    }
}
