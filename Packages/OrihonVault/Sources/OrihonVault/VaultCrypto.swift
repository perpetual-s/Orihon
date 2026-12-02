import CommonCrypto
import CryptoKit
import Foundation
import Security

/// The vault's cryptographic primitives, exactly as specified in docs/design.md ("Lock").
///
/// Key hierarchy: passcode + device secret → key-encryption key → (unwraps) master key →
/// per-item keys → per-file AES-256-GCM seals. Labels and authenticated data are versioned so a
/// future format can change any of them without ambiguity.
enum VaultCrypto {
    static let keyByteCount = 32
    static let saltByteCount = 16
    static let deviceSecretByteCount = 32
    /// AES-GCM combined form of a 32-byte key: 12-byte nonce, ciphertext, 16-byte tag.
    static let sealedKeyByteCount = 12 + keyByteCount + 16

    private static let keyEncryptionKeyInfo = Data("orihon.vault.kek.v1".utf8)
    private static let itemKeyInfo = Data("orihon.vault.item.v1".utf8)
    private static let manifestLabel = Data("manifest".utf8)
    private static let chunkedHeaderLabel = Data("chunked".utf8)
    private static let chunkLabel = Data("chunk".utf8)
    private static let keyCheckInfo = Data("orihon.vault.keycheck.v1".utf8)
    private static let keyCheckPlaintext = Data("orihon.vault.keycheck".utf8)
    private static let appDataKeyInfo = Data("orihon.vault.appdata.v1".utf8)
    private static let appDataAuthenticatedData = Data("orihon.vault.appdata".utf8)

    /// Cryptographically secure random bytes.
    static func randomBytes(_ count: Int) throws -> Data {
        var bytes = Data(count: count)
        let status = bytes.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, count, buffer.baseAddress!)
        }
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        return bytes
    }

    /// HKDF-SHA256(ikm: PBKDF2-HMAC-SHA256(NFC(passcode) as UTF-8, salt, iterations), salt: device
    /// secret, info: "orihon.vault.kek.v1"). The device secret as HKDF salt keys the extraction step,
    /// so guessing passcodes against a copied keybag is impossible without this device's secret.
    ///
    /// The passcode is normalized to NFC first because the same visible text can arrive composed or
    /// decomposed depending on the input path (Hangul especially), and an unnormalized byte
    /// difference would lock the user out for good.
    static func keyEncryptionKey(passcode: String, salt: Data, iterations: Int, deviceSecret: Data) throws -> SymmetricKey {
        var password = passcode.precomposedStringWithCanonicalMapping.utf8.map { CChar(bitPattern: $0) }
        var derived = [UInt8](repeating: 0, count: keyByteCount)
        defer {
            wipe(&password)
            wipe(&derived)
        }
        let status = derived.withUnsafeMutableBufferPointer { output in
            salt.withUnsafeBytes { saltBytes in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    password, password.count,
                    saltBytes.baseAddress?.assumingMemoryBound(to: UInt8.self), saltBytes.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    UInt32(iterations),
                    output.baseAddress, output.count)
            }
        }
        // Only invalid parameters make PBKDF2 fail, and parameters come from a keybag.
        guard status == Int32(kCCSuccess) else { throw VaultError.corruptedData }
        return HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: derived),
            salt: deviceSecret,
            info: keyEncryptionKeyInfo,
            outputByteCount: keyByteCount)
    }

    /// HKDF-SHA256(master key, info: "orihon.vault.item.v1" ‖ item UUID bytes). No salt: the master
    /// key is already uniformly random.
    static func itemKey(masterKey: SymmetricKey, itemID: UUID) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: masterKey,
            info: itemKeyInfo + uuidBytes(itemID),
            outputByteCount: keyByteCount)
    }

    /// A constant sealed under HKDF-SHA256(master key, info: "orihon.vault.keycheck.v1"). Only the
    /// master key it was made with opens it, which is how a key from outside the keybag (the
    /// biometric store) is recognized as this vault's. The separate label keeps the check key
    /// unrelated to every item key.
    static func sealKeyCheck(masterKey: SymmetricKey) throws -> Data {
        try seal(keyCheckPlaintext, using: keyCheckKey(masterKey), authenticating: keyCheckInfo)
    }

    /// Whether `sealed`, made by ``sealKeyCheck(masterKey:)``, was made with `candidate`.
    static func keyCheckMatches(_ sealed: Data, candidate: SymmetricKey) -> Bool {
        (try? open(sealed, using: keyCheckKey(candidate), authenticating: keyCheckInfo)) == keyCheckPlaintext
    }

    private static func keyCheckKey(_ masterKey: SymmetricKey) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: masterKey, info: keyCheckInfo, outputByteCount: keyByteCount)
    }

    /// The app's record sealed under HKDF-SHA256(master key, info: "orihon.vault.appdata.v1"),
    /// authenticating "orihon.vault.appdata". Its own label keeps the key unrelated to every item
    /// key and to the key check, and its own authenticated data means no other sealed file opens
    /// in its place.
    static func sealAppData(_ plaintext: Data, masterKey: SymmetricKey) throws -> Data {
        try seal(plaintext, using: appDataKey(masterKey), authenticating: appDataAuthenticatedData)
    }

    /// Opens a record made by ``sealAppData(_:masterKey:)``; ``VaultError/corruptedData`` otherwise.
    static func openAppData(_ sealed: Data, masterKey: SymmetricKey) throws -> Data {
        try open(sealed, using: appDataKey(masterKey), authenticating: appDataAuthenticatedData)
    }

    private static func appDataKey(_ masterKey: SymmetricKey) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: masterKey, info: appDataKeyInfo, outputByteCount: keyByteCount)
    }

    /// Item UUID bytes ‖ file index as big-endian UInt64. Binds each sealed file to its slot, so
    /// swapping, reordering or moving files between items fails authentication.
    static func fileAuthenticatedData(itemID: UUID, index: Int) -> Data {
        var data = uuidBytes(itemID)
        withUnsafeBytes(of: UInt64(index).bigEndian) { data.append(contentsOf: $0) }
        return data
    }

    /// The file's slot (``fileAuthenticatedData(itemID:index:)``) ‖ ASCII "chunked": what the header
    /// of a file sealed in chunks authenticates (``ChunkedFile``). Longer than a whole file's, so
    /// neither opens in the other's place.
    static func chunkedHeaderAuthenticatedData(itemID: UUID, index: Int) -> Data {
        fileAuthenticatedData(itemID: itemID, index: index) + chunkedHeaderLabel
    }

    /// The file's slot ‖ ASCII "chunk" ‖ the chunk's position as big-endian UInt64. Binds each chunk
    /// to its file and its place in it, so chunks cannot be reordered, repeated or exchanged.
    static func chunkAuthenticatedData(itemID: UUID, index: Int, chunk: Int) -> Data {
        var data = fileAuthenticatedData(itemID: itemID, index: index) + chunkLabel
        withUnsafeBytes(of: UInt64(chunk).bigEndian) { data.append(contentsOf: $0) }
        return data
    }

    /// Item UUID bytes ‖ ASCII "manifest".
    static func manifestAuthenticatedData(itemID: UUID) -> Data {
        uuidBytes(itemID) + manifestLabel
    }

    /// AES-256-GCM with a random nonce, returned in combined form (nonce ‖ ciphertext ‖ tag).
    static func seal(_ plaintext: Data, using key: SymmetricKey, authenticating authenticatedData: Data) throws -> Data {
        let box = try AES.GCM.seal(plaintext, using: key, authenticating: authenticatedData)
        guard let combined = box.combined else {
            preconditionFailure("AES.GCM with its default 12-byte nonce always has a combined form")
        }
        return combined
    }

    /// Opens a combined-form AES-256-GCM box. Any failure, malformed or unauthentic, is ``VaultError/corruptedData``.
    static func open(_ combined: Data, using key: SymmetricKey, authenticating authenticatedData: Data) throws -> Data {
        do {
            return try AES.GCM.open(AES.GCM.SealedBox(combined: combined), using: key, authenticating: authenticatedData)
        } catch {
            throw VaultError.corruptedData
        }
    }

    /// Overwrites a buffer that held key material in a way the optimizer may not remove.
    static func wipe<Element>(_ buffer: inout [Element]) {
        buffer.withUnsafeMutableBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            _ = memset_s(base, bytes.count, 0, bytes.count)
        }
    }

    /// Overwrites a `Data` that held key material. Best effort: copies Swift made earlier are out of reach.
    static func wipe(_ data: inout Data) {
        data.resetBytes(in: 0..<data.count)
    }

    private static func uuidBytes(_ id: UUID) -> Data {
        withUnsafeBytes(of: id.uuid) { Data($0) }
    }
}
