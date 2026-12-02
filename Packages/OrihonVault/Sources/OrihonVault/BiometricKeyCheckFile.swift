import CryptoKit
import Foundation

/// `biometric-check`: tells whether a key from the biometric store is this vault's master key.
///
/// The Keychain outlives the app. After delete and reinstall it still holds the old install's
/// key, while the vault directory is new. Taking that key would "unlock" the new vault with the
/// wrong master key, every item would read as damaged, and the app offers to delete damaged
/// items. So turning biometric unlock on also writes a value only this vault's master key opens
/// (``VaultCrypto/sealKeyCheck(masterKey:)``), and a key from the store is used only if it opens
/// it. The file also records that biometric unlock was turned on for this vault, since the vault
/// directory, unlike the Keychain, is new after a reinstall.
struct BiometricKeyCheckFile {
    let url: URL

    init(vaultDirectory: URL) {
        url = vaultDirectory.appendingPathComponent("biometric-check", isDirectory: false)
    }

    private var pendingURL: URL {
        url.appendingPathExtension("new")
    }

    /// Checks existence only, which works while the device is locked; reading does not.
    var exists: Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    /// Replaces the file atomically with a check value for `masterKey`.
    func save(for masterKey: SymmetricKey) throws {
        let sealed = try VaultCrypto.sealKeyCheck(masterKey: masterKey)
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

    /// Whether `candidate` is the master key the check value was made with. False when the file
    /// is missing or damaged as well: a key that cannot be verified is not used. Throws only when
    /// the file exists but cannot be read.
    func matches(_ candidate: SymmetricKey) throws -> Bool {
        guard exists else { return false }
        return VaultCrypto.keyCheckMatches(try Data(contentsOf: url), candidate: candidate)
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
        removeLeftover()
    }

    /// Removes a temporary file left by a crash during ``save(for:)``.
    func removeLeftover() {
        try? FileManager.default.removeItem(at: pendingURL)
    }
}
