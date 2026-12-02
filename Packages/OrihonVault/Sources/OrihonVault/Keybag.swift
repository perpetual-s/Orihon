import CryptoKit
import Foundation

/// The passcode-wrapped master key, stored as plaintext JSON in `keybag.json`.
///
/// Nothing in it is secret in the clear: the salt and iteration count are public KDF parameters,
/// and the master key is sealed under the key-encryption key. Unwrapping is the passcode check.
struct Keybag: Codable, Equatable {
    static let currentFormatVersion = 1
    private static let authenticatedData = Data("orihon.vault.keybag.v1".utf8)

    let formatVersion: Int
    let salt: Data
    let iterations: Int
    let sealedMasterKey: Data

    /// Wraps `masterKey` under a key derived from `passcode` and `deviceSecret`, with a fresh salt.
    static func wrapping(_ masterKey: SymmetricKey, passcode: String, deviceSecret: Data, iterations: Int) throws -> Keybag {
        let salt = try VaultCrypto.randomBytes(VaultCrypto.saltByteCount)
        let keyEncryptionKey = try VaultCrypto.keyEncryptionKey(
            passcode: passcode, salt: salt, iterations: iterations, deviceSecret: deviceSecret)
        var rawKey = masterKey.withUnsafeBytes { Data($0) }
        defer { VaultCrypto.wipe(&rawKey) }
        return Keybag(
            formatVersion: currentFormatVersion,
            salt: salt,
            iterations: iterations,
            sealedMasterKey: try VaultCrypto.seal(rawKey, using: keyEncryptionKey, authenticating: authenticatedData))
    }

    /// Unwraps the master key. An authentication failure is ``VaultError/wrongPasscode``: a wrong
    /// passcode, a different device secret and a tampered box are indistinguishable by design.
    func unwrapMasterKey(passcode: String, deviceSecret: Data) throws -> SymmetricKey {
        let keyEncryptionKey = try VaultCrypto.keyEncryptionKey(
            passcode: passcode, salt: salt, iterations: iterations, deviceSecret: deviceSecret)
        var rawKey: Data
        do {
            rawKey = try VaultCrypto.open(sealedMasterKey, using: keyEncryptionKey, authenticating: Self.authenticatedData)
        } catch {
            throw VaultError.wrongPasscode
        }
        defer { VaultCrypto.wipe(&rawKey) }
        guard rawKey.count == VaultCrypto.keyByteCount else { throw VaultError.corruptedData }
        return SymmetricKey(data: rawKey)
    }

    /// Checks the shape a keybag written by this package always has, so a malformed box is
    /// reported as damage rather than as a wrong passcode.
    func validate() throws {
        guard formatVersion == Self.currentFormatVersion,
              salt.count == VaultCrypto.saltByteCount,
              (1...Int(UInt32.max)).contains(iterations),
              sealedMasterKey.count == VaultCrypto.sealedKeyByteCount
        else { throw VaultError.corruptedData }
    }
}

/// Reads and atomically replaces `keybag.json`.
struct KeybagFile {
    let url: URL

    init(vaultDirectory: URL) {
        url = vaultDirectory.appendingPathComponent("keybag.json", isDirectory: false)
    }

    /// Where a new keybag is written before it is renamed over the old one.
    private var pendingURL: URL {
        url.deletingLastPathComponent().appendingPathComponent("keybag.json.new", isDirectory: false)
    }

    /// Whether a passcode has been set. Checks existence only: reading the contents needs the
    /// device unlocked (complete file protection), and existence does not.
    var exists: Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    func load() throws -> Keybag {
        guard exists else { throw VaultError.corruptedData }
        let data = try Data(contentsOf: url)
        guard let keybag = try? JSONDecoder().decode(Keybag.self, from: data) else { throw VaultError.corruptedData }
        try keybag.validate()
        return keybag
    }

    /// Writes `keybag` to a temporary file, flushes it, and renames it over `keybag.json`, so a
    /// crash leaves either the old or the new keybag, never a partial one. Losing the keybag would
    /// lose every item.
    func save(_ keybag: Keybag) throws {
        let data = try JSONEncoder().encode(keybag)
        removeLeftover()
        do {
            try FileSystem.write(data, to: pendingURL, protected: true)
            try FileSystem.renameReplacing(pendingURL, to: url)
        } catch {
            removeLeftover()
            throw error
        }
        // The rename is the commit and is already visible. A failed flush must not be reported as a
        // failed save, or the caller would believe the old passcode still works.
        try? FileSystem.flushDirectory(url.deletingLastPathComponent())
    }

    /// Removes a temporary keybag left by a crash during ``save(_:)``. It holds a second wrapped
    /// copy of the master key and is removed so it is not a second target for guessing.
    func removeLeftover() {
        try? FileManager.default.removeItem(at: pendingURL)
    }
}
