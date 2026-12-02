import CryptoKit
import Foundation

/// Carries out ``Vault/restoreItem(_:into:progress:placedIn:)``, the mirror image of ``FolderLocker``:
///
/// 1. Open and validate the manifest (no absolute paths, no `..`).
/// 2. Decrypt every file into a hidden staging directory, reading each back to verify it.
/// 3. Ask where the folder goes, then rename the finished tree into that folder under the title,
///    or "Title 2", "Title 3", …. The folder appears complete or not at all.
/// 4. Flush, then remove the vault item.
///
/// A failure in steps 1–3 removes the staging directory and leaves the vault item intact.
struct FolderRestorer {
    let store: ItemStore
    /// Called with each restored file once it is written and before it is read back. For tests
    /// only, as ``FolderLocker/sealedFileWritten``.
    var restoredFileWritten: ((URL) -> Void)?

    /// Hidden so the Files app and the library scan skip it; named by item so a retry of an
    /// interrupted restore replaces its own leftover without touching another restore in flight.
    private static let stagingPrefix = ".orihon-restore-"

    /// `stagingParent` holds the staging directory whatever folder the tree ends up in, so a
    /// leftover is always where the next restore of the item looks for it; `destination` is asked
    /// only once the tree is complete, and must give a folder on the same volume, since the final
    /// move is a rename.
    func restore(
        _ itemID: UUID, stagedIn stagingParent: URL, placedIn destination: () throws -> URL, itemKey: SymmetricKey,
        progress: ProgressHandler?
    ) throws -> URL {
        let manifest = try store.manifest(of: itemID, key: itemKey)
        // What is still in the item: a file deleted from it does not come back.
        let files = manifest.liveFiles
        let staging = stagingParent.appendingPathComponent(Self.stagingPrefix + itemID.uuidString, isDirectory: true)
        try? FileManager.default.removeItem(at: staging)

        let restored: URL
        let folder: URL
        do {
            let content = try makeStaging(staging)
            progress?(VaultProgress(completedFiles: 0, totalFiles: files.count))
            for (position, file) in files.enumerated() {
                try restoreFile(file, of: itemID, itemKey: itemKey, into: content)
                progress?(VaultProgress(completedFiles: position + 1, totalFiles: files.count))
            }
            folder = try destination()
            restored = try moveIntoPlace(content, named: manifest.title, in: folder)
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
        try? FileManager.default.removeItem(at: staging)

        // The restored folder must be on storage before the only other copy goes.
        do {
            try FileSystem.flushDirectory(folder)
            try store.remove(itemID)
        } catch {
            throw VaultError.vaultItemNotRemoved(itemID: itemID)
        }
        return restored
    }

    /// Creates the staging directory, excluded from backups so a crash leftover holding decrypted
    /// pages never reaches one, and returns the directory the tree is built in.
    private func makeStaging(_ staging: URL) throws -> URL {
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
        try FileSystem.excludeFromBackup(staging)
        let content = staging.appendingPathComponent("content", isDirectory: true)
        try FileManager.default.createDirectory(at: content, withIntermediateDirectories: false)
        return content
    }

    private func restoreFile(_ file: VaultFileInfo, of itemID: UUID, itemKey: SymmetricKey, into content: URL) throws {
        // Safe because ItemManifest.validate() ruled out absolute paths and `..`.
        let destination = content.appendingPathComponent(file.relativePath, isDirectory: false)
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        let digest = try store.writeFile(
            index: file.index, of: itemID, key: itemKey, byteCount: file.byteCount, to: destination)
        restoredFileWritten?(destination)
        try check(destination, holds: digest)
    }

    /// Reads the restored file back from disk and compares it with what was decrypted, a piece
    /// at a time since it may be larger than memory. Not private so that it can be tested on its
    /// own: it only ever fails when storage went wrong.
    func check(_ restored: URL, holds digest: SHA256Digest) throws {
        guard (try? FileSystem.sha256(ofFileAt: restored)) == digest else {
            throw VaultError.verificationFailed
        }
    }

    /// Renames `content` to the first free name among "Title", "Title 2", "Title 3", …. Exclusive
    /// renames make the check and the move one step, so an existing folder is never replaced.
    private func moveIntoPlace(_ content: URL, named title: String, in destination: URL) throws -> URL {
        var attempt = 1
        while true {
            let name = attempt == 1 ? title : "\(title) \(attempt)"
            let target = destination.appendingPathComponent(name, isDirectory: true)
            do {
                try FileSystem.renameExclusive(content, to: target)
                return target
            } catch let error as POSIXError where error.code == .EEXIST {
                attempt += 1
            }
        }
    }
}
