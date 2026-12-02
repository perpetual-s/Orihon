import CryptoKit
import Foundation

/// `app-data`: one small record the app keeps inside the vault, sealed under the master key.
///
/// The app remembers things about locked content (where each book was left, which are
/// favorites, when each was last read). Anywhere outside the vault that would show that locked
/// books exist and how they are used, so it lives here, readable only with the passcode. The
/// vault does not interpret the bytes. The master key survives a passcode change, so the record
/// does too.
struct AppDataFile {
    let url: URL

    init(vaultDirectory: URL) {
        url = vaultDirectory.appendingPathComponent("app-data", isDirectory: false)
    }

    private var pendingURL: URL {
        url.appendingPathExtension("new")
    }

    /// The record, or `nil` when none was ever saved. ``VaultError/corruptedData`` when the file
    /// is not one this vault's master key sealed as the app's record.
    func load(masterKey: SymmetricKey) throws -> Data? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try VaultCrypto.openAppData(Data(contentsOf: url), masterKey: masterKey)
    }

    /// Replaces the record atomically: a crash leaves the old one or the new one, never part of
    /// either.
    func save(_ data: Data, masterKey: SymmetricKey) throws {
        let sealed = try VaultCrypto.sealAppData(data, masterKey: masterKey)
        removeLeftover()
        do {
            try FileSystem.write(sealed, to: pendingURL, protected: true)
            try FileSystem.renameReplacing(pendingURL, to: url)
        } catch {
            removeLeftover()
            throw error
        }
        // The rename already happened; a failed flush is not a failed save.
        try? FileSystem.flushDirectory(url.deletingLastPathComponent())
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
        removeLeftover()
    }

    /// Removes a temporary file left by a crash during ``save(_:masterKey:)``.
    func removeLeftover() {
        try? FileManager.default.removeItem(at: pendingURL)
    }
}
