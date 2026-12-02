import CryptoKit
import Foundation

/// The on-disk layout of items under `<vault>/items`, and reading and removing them.
///
/// ```
/// items/<UUID>/manifest        sealed ItemManifest
/// items/<UUID>/manifest.new    a manifest about to replace it (removeFiles), left only by a crash
/// items/<UUID>/sweep           empty: contents of deleted files may still be in f (removeFiles)
/// items/<UUID>/f/<index>       sealed file contents, whole or in chunks (``ChunkedFile``)
/// items/.incoming-<UUID>/      an item being written (addFolder staging)
/// items/.deleting-<UUID>/      an item being removed
/// ```
/// Names reveal only random IDs and indices; file sizes and counts are visible, as allowed.
struct ItemStore {
    let directory: URL

    private static let stagingPrefix = ".incoming-"
    private static let deletingPrefix = ".deleting-"

    func itemDirectory(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    func stagingDirectory(_ id: UUID) -> URL {
        directory.appendingPathComponent(Self.stagingPrefix + id.uuidString, isDirectory: true)
    }

    static func filesDirectory(in itemDirectory: URL) -> URL {
        itemDirectory.appendingPathComponent("f", isDirectory: true)
    }

    static func fileURL(in itemDirectory: URL, index: Int) -> URL {
        filesDirectory(in: itemDirectory).appendingPathComponent(String(index), isDirectory: false)
    }

    static func manifestURL(in itemDirectory: URL) -> URL {
        itemDirectory.appendingPathComponent("manifest", isDirectory: false)
    }

    static func sweepMarkerURL(in itemDirectory: URL) -> URL {
        itemDirectory.appendingPathComponent("sweep", isDirectory: false)
    }

    /// IDs of committed items. Staging and deleting directories are not items.
    func itemIDs() throws -> [UUID] {
        try FileSystem.entryNames(of: directory).compactMap { name in
            guard let id = UUID(uuidString: name), id.uuidString == name else { return nil }
            return id
        }
    }

    /// The item's opened manifest. ``VaultError/itemNotFound`` if there is no such item,
    /// ``VaultError/corruptedData`` if its manifest is missing or fails authentication.
    func manifest(of id: UUID, key: SymmetricKey) throws -> ItemManifest {
        let item = itemDirectory(id)
        guard FileManager.default.fileExists(atPath: item.path) else { throw VaultError.itemNotFound }
        let url = Self.manifestURL(in: item)
        guard FileManager.default.fileExists(atPath: url.path) else { throw VaultError.corruptedData }
        return try ItemManifest.open(Data(contentsOf: url), itemID: id, key: key)
    }

    /// The decrypted contents of file `index`, whole in memory: for a page. There is no largest
    /// size; what the phone's memory can hold is not this package's to guess. A missing sealed file
    /// is ``VaultError/fileNotFound`` when the manifest has no such index (a caller mistake) and
    /// ``VaultError/corruptedData`` when it does (damage); the manifest is only read on that miss.
    func fileData(index: Int, of id: UUID, key: SymmetricKey) throws -> Data {
        let url = try sealedFileURL(index: index, of: id, key: key)
        var assembled = Data()
        let header = try ChunkedFile.open(
            url, itemID: id, index: index, key: key,
            accept: { assembled.reserveCapacity($0.byteCount) }
        ) { assembled.append($0) }
        if header != nil { return assembled }
        return try wholeFileData(at: url, index: index, of: id, key: key)
    }

    /// Opens a file sealed whole. One larger than any file ever sealed whole is refused unread
    /// (``ChunkedFile/maximumWholeSealedBytes``): it is a chunked file whose marker or header is
    /// damaged, and reading it whole to find that out could take more memory than there is.
    private func wholeFileData(at url: URL, index: Int, of id: UUID, key: SymmetricKey) throws -> Data {
        let size = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int
        guard let size, size <= ChunkedFile.maximumWholeSealedBytes else { throw VaultError.corruptedData }
        return try VaultCrypto.open(
            Data(contentsOf: url), using: key,
            authenticating: VaultCrypto.fileAuthenticatedData(itemID: id, index: index))
    }

    /// Writes the decrypted contents of file `index`, which the manifest says holds `byteCount`
    /// bytes, to a new file at `destination`, and returns the SHA-256 of what was written. A file
    /// sealed in chunks is written a chunk at a time, so one of any size is restored without
    /// being held in memory. ``VaultError/corruptedData`` if its size is not the manifest's;
    /// nothing of such a file is written. Errors for a missing file as for ``fileData(index:of:key:)``.
    func writeFile(index: Int, of id: UUID, key: SymmetricKey, byteCount: Int, to destination: URL) throws -> SHA256Digest {
        let url = try sealedFileURL(index: index, of: id, key: key)
        var hasher = SHA256()
        // Restored files are the user's again: they take the destination's default protection.
        try FileSystem.write(to: destination, protected: false) { output in
            let header = try ChunkedFile.open(
                url, itemID: id, index: index, key: key,
                accept: { guard $0.byteCount == byteCount else { throw VaultError.corruptedData } }
            ) { chunk in
                hasher.update(data: chunk)
                try output.write(contentsOf: chunk)
            }
            guard header == nil else { return }
            let plaintext = try wholeFileData(at: url, index: index, of: id, key: key)
            guard plaintext.count == byteCount else { throw VaultError.corruptedData }
            hasher.update(data: plaintext)
            try output.write(contentsOf: plaintext)
        }
        return hasher.finalize()
    }

    /// Where file `index` of item `id` is sealed, once it is known to be there.
    private func sealedFileURL(index: Int, of id: UUID, key: SymmetricKey) throws -> URL {
        let item = itemDirectory(id)
        guard FileManager.default.fileExists(atPath: item.path) else { throw VaultError.itemNotFound }
        guard index >= 0 else { throw VaultError.fileNotFound }
        let url = Self.fileURL(in: item, index: index)
        guard FileManager.default.fileExists(atPath: url.path) else {
            // A file the item never had, or one deleted from it, is the caller's mistake; one the
            // manifest still lists is damage.
            let files = try manifest(of: id, key: key).files
            throw index < files.count && !files[index].isDeleted ? VaultError.corruptedData : VaultError.fileNotFound
        }
        return url
    }

    /// Deletes from item `id` every file `isDoomed` picks, and returns the item's manifest as it
    /// is afterwards: `nil` when no file of the item is left, in which case the item itself was
    /// removed (``remove(_:)``).
    ///
    /// The order is what keeps a crash from damaging the item. First the manifest is replaced,
    /// atomically and durably, by one in which each such file's entry is a stand-in
    /// (``ItemManifest/removing(_:)``): from that rename on the files are no longer part of the
    /// item, whatever happens next. Only then are their sealed contents removed. The other order
    /// would leave a manifest listing contents that are gone, and an item that can no longer be
    /// restored. If the manifest cannot be made durable, this throws before any contents go; the
    /// files are then already out of the item, and their contents are removed later.
    ///
    /// Stopped between the two steps, the item is whole and still holds sealed contents nothing
    /// refers to. The `sweep` marker says so: it is put in the item before the manifest is
    /// replaced and taken out once the contents are gone, and ``finishRemovals(of:manifest:)``
    /// removes them wherever it finds the marker. Not to be run for one item from two threads at
    /// once, nor beside `finishRemovals` (``Vault`` holds a lock for both).
    func removeFiles(of id: UUID, key: SymmetricKey, where isDoomed: (VaultFileInfo) -> Bool) throws -> ItemManifest? {
        finishRemovals(of: id, key: key)
        let old = try manifest(of: id, key: key)
        let new = old.removing(isDoomed)
        if new.liveFiles.isEmpty {
            try remove(id)
            return nil
        }
        guard new != old else { return old }
        let item = itemDirectory(id)
        let marker = Self.sweepMarkerURL(in: item)
        try? FileManager.default.removeItem(at: marker)
        try FileSystem.write(Data(), to: marker, protected: true)
        do {
            try replaceManifest(in: item, of: id, with: new, key: key)
        } catch {
            // The manifest is as it was, so nothing is left to remove.
            try? FileManager.default.removeItem(at: marker)
            throw error
        }
        // The new manifest is in place, and from here the marker stays until the contents are
        // gone. They go only once the rename is on storage: removed before that, a power loss
        // could bring back the old manifest, listing contents that no longer exist. If the
        // flush fails this throws with the marker still there, and the contents go at a later
        // listing, after a flush that worked (an automated review caught the first version
        // removing the marker here, which left the contents with nothing to say so).
        try FileSystem.flushDirectory(item)
        removeContents(of: new.files.filter { $0.isDeleted && !old.files[$0.index].isDeleted }, in: item)
        return new
    }

    /// Finishes a deletion that was stopped after its manifest was in place: where the item
    /// carries the `sweep` marker, removes the sealed contents of every file its manifest has a
    /// stand-in for. Costs one look for the marker otherwise.
    ///
    /// The manifest is read here, by the caller that holds the lock, and not handed in: one read
    /// earlier could be from before a deletion that ran meanwhile, and would list none of that
    /// deletion's stand-ins, so the marker would go with the contents still there (found in
    /// review, 2026-11-28). Before anything goes, the item's directory is flushed, so the
    /// manifest read is the one a power loss would leave too. If the manifest cannot be read or
    /// the flush fails, nothing is removed and the marker stays.
    func finishRemovals(of id: UUID, key: SymmetricKey) {
        let item = itemDirectory(id)
        guard FileManager.default.fileExists(atPath: Self.sweepMarkerURL(in: item).path),
              let manifest = try? manifest(of: id, key: key),
              (try? FileSystem.flushDirectory(item)) != nil else { return }
        removeContents(of: manifest.files.filter(\.isDeleted), in: item)
    }

    /// Removes the sealed contents of `files`, and then the marker, unless some could not be
    /// removed: the marker stays for those, and the next `finishRemovals` tries again.
    private func removeContents(of files: [VaultFileInfo], in item: URL) {
        var allGone = true
        for file in files {
            let url = Self.fileURL(in: item, index: file.index)
            do {
                try FileManager.default.removeItem(at: url)
            } catch {
                if FileManager.default.fileExists(atPath: url.path) { allGone = false }
            }
        }
        if allGone { try? FileManager.default.removeItem(at: Self.sweepMarkerURL(in: item)) }
    }

    /// Puts `manifest` in place of the item's, in one rename. The new manifest is read back
    /// before it replaces the only description of what the item holds. Throws only when the
    /// rename did not happen: the caller makes it durable.
    private func replaceManifest(in item: URL, of id: UUID, with manifest: ItemManifest, key: SymmetricKey) throws {
        let pending = item.appendingPathComponent("manifest.new", isDirectory: false)
        try? FileManager.default.removeItem(at: pending)
        do {
            try FileSystem.write(manifest.sealed(itemID: id, key: key), to: pending, protected: true)
            guard let readBack = try? ItemManifest.open(Data(contentsOf: pending), itemID: id, key: key), readBack == manifest else {
                throw VaultError.verificationFailed
            }
            try FileSystem.renameReplacing(pending, to: Self.manifestURL(in: item))
        } catch {
            try? FileManager.default.removeItem(at: pending)
            throw error
        }
    }

    /// Removes an item. The rename out of the `<UUID>` name is the atomic, logical delete, so a
    /// crash never leaves a half-removed item that would read as corrupted; whatever the recursive
    /// removal leaves behind is swept by ``removeLeftovers()``.
    func remove(_ id: UUID) throws {
        let item = itemDirectory(id)
        guard FileManager.default.fileExists(atPath: item.path) else { throw VaultError.itemNotFound }
        let doomed = directory.appendingPathComponent(Self.deletingPrefix + UUID().uuidString, isDirectory: true)
        try FileSystem.renameExclusive(item, to: doomed)
        try? FileManager.default.removeItem(at: doomed)
    }

    /// Removes staging and deleting directories left by a crash. They hold only sealed data, and
    /// an uncommitted item's original folder was never deleted.
    func removeLeftovers() {
        guard let names = try? FileSystem.entryNames(of: directory) else { return }
        for name in names where name.hasPrefix(Self.stagingPrefix) || name.hasPrefix(Self.deletingPrefix) {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }
}
