import CryptoKit
import Foundation

/// Carries out ``Vault/addFolder(at:progress:)``. This is the only code in Orihon that deletes a
/// user's folder, so the order of steps is the safety argument ("Point of no return and recovery"
/// in docs/design.md):
///
/// 1. Scan and validate the source without changing anything.
/// 2. Seal every file into a staging directory, read each back, open it and compare it with the
///    original's SHA-256.
/// 3. Write and verify the manifest, confirm the source has not changed since the scan, and rename
///    the staging directory into place. The rename is the commit.
/// 4. Flush the commit to storage, then delete the original.
///
/// A failure in steps 1–3 removes the staging directory and leaves the original as it was.
struct FolderLocker {
    let store: ItemStore
    /// A file larger than this is sealed in chunks of this size (``ChunkedFile``); one up to it is
    /// sealed whole.
    let chunkBytes: Int
    /// Called with each sealed file once it is written and before it is read back. For tests
    /// only: it lets one spoil the copy as failing storage would, to see that the lock then stops
    /// with the original untouched.
    var sealedFileWritten: ((URL) -> Void)?

    func lock(_ source: URL, masterKey: SymmetricKey, progress: ProgressHandler?) throws -> VaultItemInfo {
        let sourceFiles = try SourceScanner.scan(source)
        let itemID = UUID()
        let itemKey = VaultCrypto.itemKey(masterKey: masterKey, itemID: itemID)
        let staging = store.stagingDirectory(itemID)

        let manifest: ItemManifest
        do {
            manifest = try stage(
                sourceFiles, title: source.lastPathComponent, in: staging,
                itemID: itemID, itemKey: itemKey, progress: progress)
            // A file added, removed or rewritten since the scan (Finder still copying, say) would
            // be deleted without having been locked.
            guard (try? SourceScanner.scan(source)) == sourceFiles else {
                throw VaultError.verificationFailed
            }
            try FileSystem.renameExclusive(staging, to: store.itemDirectory(itemID))
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }

        // Committed. The original goes only once the commit is known to be on storage.
        do {
            try FileSystem.flushDirectory(store.directory)
            try FileManager.default.removeItem(at: source)
        } catch {
            throw VaultError.originalNotRemoved(itemID: itemID)
        }
        return VaultItemInfo(id: itemID, manifest: manifest)
    }

    /// Steps 2 and 3 up to the commit. Returns the manifest as read back from disk.
    private func stage(
        _ sourceFiles: [SourceFile], title: String, in staging: URL,
        itemID: UUID, itemKey: SymmetricKey, progress: ProgressHandler?
    ) throws -> ItemManifest {
        try FileSystem.createDirectory(at: staging, protected: true)
        try FileSystem.createDirectory(at: ItemStore.filesDirectory(in: staging), protected: true)
        progress?(VaultProgress(completedFiles: 0, totalFiles: sourceFiles.count))

        var files: [VaultFileInfo] = []
        files.reserveCapacity(sourceFiles.count)
        for (index, sourceFile) in sourceFiles.enumerated() {
            let destination = ItemStore.fileURL(in: staging, index: index)
            let sealed = try seal(sourceFile, index: index, to: destination, itemID: itemID, itemKey: itemKey)
            sealedFileWritten?(destination)
            try verify(destination, matches: sealed, index: index, itemID: itemID, itemKey: itemKey)
            files.append(VaultFileInfo(
                index: index, relativePath: sourceFile.relativePath, byteCount: sealed.byteCount,
                pixelWidth: sealed.pixelSize?.width, pixelHeight: sealed.pixelSize?.height))
            progress?(VaultProgress(completedFiles: index + 1, totalFiles: sourceFiles.count))
        }

        let manifest = ItemManifest(
            formatVersion: ItemManifest.currentFormatVersion, title: title, lockedAt: Date(), files: files)
        let manifestURL = ItemStore.manifestURL(in: staging)
        try FileSystem.write(manifest.sealed(itemID: itemID, key: itemKey), to: manifestURL, protected: true)
        guard let readBack = try? ItemManifest.open(Data(contentsOf: manifestURL), itemID: itemID, key: itemKey),
              readBack == manifest
        else { throw VaultError.verificationFailed }
        return readBack
    }

    /// What was sealed for one file, for the check that follows. Not private so that the check
    /// itself can be tested: it only ever fails when storage or the sealing went wrong.
    struct SealedFile {
        let digest: SHA256Digest
        let byteCount: Int
        let pixelSize: PixelSize?
        let isChunked: Bool
    }

    /// Seals one file: whole when it fits in a chunk, as every file was before chunks existed,
    /// and otherwise a chunk at a time, so a file of any size is locked without being held in
    /// memory. Kept separate from ``verify(_:matches:index:itemID:itemKey:)`` so the plaintext and
    /// sealed buffers are released before the read-back buffers are allocated.
    func seal(
        _ sourceFile: SourceFile, index: Int, to destination: URL, itemID: UUID, itemKey: SymmetricKey
    ) throws -> SealedFile {
        if sourceFile.byteCount > chunkBytes {
            let digest = try ChunkedFile.seal(
                sourceFile.url, byteCount: sourceFile.byteCount, to: destination, chunkBytes: chunkBytes,
                itemID: itemID, index: index, key: itemKey)
            // From the file's header on disk; the whole file is never loaded. A file rewritten
            // between this and the sealing is caught by the scan that follows.
            return SealedFile(
                digest: digest, byteCount: sourceFile.byteCount,
                pixelSize: ImageMetadata.pixelSize(ofFileAt: sourceFile.url), isChunked: true)
        }
        let plaintext = try Data(contentsOf: sourceFile.url)
        // A size different from the scan's means the file changed after it was validated.
        guard plaintext.count == sourceFile.byteCount else { throw VaultError.verificationFailed }
        let sealed = try VaultCrypto.seal(
            plaintext, using: itemKey,
            authenticating: VaultCrypto.fileAuthenticatedData(itemID: itemID, index: index))
        try FileSystem.write(sealed, to: destination, protected: true)
        return SealedFile(
            digest: SHA256.hash(data: plaintext), byteCount: plaintext.count,
            pixelSize: ImageMetadata.pixelSize(of: plaintext), isChunked: false)
    }

    /// Reads the sealed file back from disk, opens it and compares its SHA-256 with the original's.
    func verify(
        _ sealedURL: URL, matches sealed: SealedFile, index: Int, itemID: UUID, itemKey: SymmetricKey
    ) throws {
        if sealed.isChunked {
            var hasher = SHA256()
            let header = try? ChunkedFile.open(sealedURL, itemID: itemID, index: index, key: itemKey) { hasher.update(data: $0) }
            // `nil` when it did not open, and when it is not the chunked file that was written.
            guard let header, header.byteCount == sealed.byteCount, hasher.finalize() == sealed.digest else {
                throw VaultError.verificationFailed
            }
            return
        }
        guard let readBack = try? Data(contentsOf: sealedURL),
              let opened = try? VaultCrypto.open(
                  readBack, using: itemKey,
                  authenticating: VaultCrypto.fileAuthenticatedData(itemID: itemID, index: index)),
              SHA256.hash(data: opened) == sealed.digest
        else { throw VaultError.verificationFailed }
    }
}
