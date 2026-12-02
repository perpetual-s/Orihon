import CryptoKit
import Foundation

/// The encrypted store behind Orihon's lock (docs/design.md, "Lock").
///
/// Locking a folder encrypts every file into the vault directory, verifies the copy, and only then
/// deletes the original. Every read or write needs the master key in memory, which needs the
/// passcode. On disk the vault holds a plaintext keybag (the passcode-wrapped master key), one
/// directory of sealed files per item, and the app's own sealed record (``appData()``); nothing
/// readable reveals a title, a file name or image content. The directory is excluded from backups, and on iOS its files use complete protection.
///
/// The API is synchronous and thread-safe. Call the long operations (``addFolder(at:progress:)``,
/// ``restoreItem(_:into:progress:placedIn:)``, ``unlock(passcode:)``, and ``unlockWithBiometrics(reason:)``,
/// which waits for the system's prompt) off the main thread; progress is
/// reported on the calling thread. A long operation keeps the key it started with, so ``lock()``
/// does not interrupt it. Use one `Vault` per directory at a time, and only while the device is
/// unlocked: protected files cannot be read otherwise.
public final class Vault: @unchecked Sendable {
    private let vaultDirectory: URL
    private let keybagFile: KeybagFile
    private let store: ItemStore
    private let secretStore: any DeviceSecretStore
    private let biometricKeyStore: any BiometricKeyStore
    private let biometricCheck: BiometricKeyCheckFile
    private let appDataFile: AppDataFile
    private let configuration: VaultConfiguration
    private let throttle: UnlockThrottle

    /// Guards `hasPasscode` and `masterKey`. Held only for those reads and writes, never across I/O
    /// or key derivation, so `state` and `lock()` never wait.
    private let stateLock = NSLock()
    private var hasPasscode: Bool
    private var masterKey: SymmetricKey?

    /// Serializes set, unlock and change, and the biometric unlock calls, so two of them cannot
    /// interleave keybag, check value or attempt count reads and writes. Held through key
    /// derivation, which is slow; that is why it is not `stateLock`. Never held while the system
    /// asks for a face or finger, which takes as long as the owner likes.
    private let passcodeLock = NSLock()

    /// Serializes reads and writes of the app's record, so two saves cannot share its temporary
    /// file and a read never sees one half replaced. Held only for that file's I/O.
    private let appDataLock = NSLock()
    /// Held while files are deleted from an item, and while a listing finishes a deletion that
    /// was stopped, so the two never work on one item's `sweep` marker at once.
    private let removalLock = NSLock()

    /// Opens or creates the vault at `directory`.
    ///
    /// Creates the directory if needed, excludes it from backups, and removes staging and deletion
    /// leftovers from an interrupted run. Reads only whether a keybag exists, not its contents, so
    /// it works before the device's first unlock.
    public convenience init(
        directory: URL,
        secretStore: any DeviceSecretStore,
        biometricKeyStore: any BiometricKeyStore,
        configuration: VaultConfiguration = .init()
    ) throws {
        try self.init(
            directory: directory, secretStore: secretStore, biometricKeyStore: biometricKeyStore,
            configuration: configuration, clock: SystemUptimeClock())
    }

    /// The designated initializer; tests pass their own clock to step through passcode waits.
    init(
        directory: URL,
        secretStore: any DeviceSecretStore,
        biometricKeyStore: any BiometricKeyStore,
        configuration: VaultConfiguration,
        clock: any UptimeClock
    ) throws {
        precondition((1...Int(UInt32.max)).contains(configuration.kdfIterations), "kdfIterations must be in 1...UInt32.max")
        precondition(
            (1...ChunkedFile.maximumChunkBytes).contains(configuration.chunkBytes), "chunkBytes must be in 1 byte...64 MiB")
        let keybagFile = KeybagFile(vaultDirectory: directory)
        let biometricCheck = BiometricKeyCheckFile(vaultDirectory: directory)
        let appDataFile = AppDataFile(vaultDirectory: directory)
        let store = ItemStore(directory: directory.appendingPathComponent("items", isDirectory: true))
        let throttle = UnlockThrottle(vaultDirectory: directory, clock: clock)
        hasPasscode = try withVaultErrors {
            try FileSystem.createDirectory(at: directory, protected: true)
            try FileSystem.excludeFromBackup(directory)
            try FileSystem.createDirectory(at: store.directory, protected: true)
            store.removeLeftovers()
            keybagFile.removeLeftover()
            biometricCheck.removeLeftover()
            appDataFile.removeLeftover()
            throttle.removeLeftover()
            return keybagFile.exists
        }
        self.vaultDirectory = directory
        self.keybagFile = keybagFile
        self.store = store
        self.secretStore = secretStore
        self.biometricKeyStore = biometricKeyStore
        self.biometricCheck = biometricCheck
        self.appDataFile = appDataFile
        self.configuration = configuration
        self.throttle = throttle
    }

    /// Whether a passcode is set and whether the master key is in memory.
    public var state: VaultState {
        stateLock.withLock {
            if masterKey != nil { return .unlocked }
            return hasPasscode ? .locked : .noPasscode
        }
    }

    /// Sets the first passcode and leaves the vault unlocked.
    ///
    /// Creates a random master key, and a device secret in the secret store if it holds none
    /// (an existing one is reused). Biometric unlock starts off: any key left in the biometric
    /// store is deleted. Throws ``VaultError/passcodeAlreadySet`` unless the state is
    /// ``VaultState/noPasscode``, and ``VaultError/emptyPasscode`` for `""`. Passcodes are compared
    /// after Unicode NFC normalization, so composed and decomposed spellings are the same passcode.
    public func setPasscode(_ passcode: String) throws {
        try withVaultErrors {
            try passcodeLock.withLock {
                guard !stateLock.withLock({ hasPasscode }) else { throw VaultError.passcodeAlreadySet }
                guard !passcode.isEmpty else { throw VaultError.emptyPasscode }
                // A key in the biometric store now can only be an earlier install's, since the
                // Keychain survives deleting the app. It opens nothing here: with no check value
                // it is never read, so failing to delete it must not block the first passcode.
                try? biometricKeyStore.deleteKey()
                biometricCheck.remove()
                // Likewise a record left without a keybag: the new master key could never open it.
                appDataLock.withLock { appDataFile.remove() }
                var deviceSecret = try existingOrNewDeviceSecret()
                defer { VaultCrypto.wipe(&deviceSecret) }
                let newMasterKey = SymmetricKey(size: .bits256)
                try keybagFile.save(Keybag.wrapping(
                    newMasterKey, passcode: passcode, deviceSecret: deviceSecret,
                    iterations: configuration.kdfIterations))
                throttle.reset()
                stateLock.withLock {
                    hasPasscode = true
                    masterKey = newMasterKey
                }
            }
        }
    }

    /// Unlocks with `passcode`. On failure the state is unchanged.
    ///
    /// Throws ``VaultError/wrongPasscode``, ``VaultError/deviceSecretMissing`` when the secret store
    /// has lost its secret, ``VaultError/corruptedData`` for a malformed keybag, or
    /// ``VaultError/noPasscode``.
    ///
    /// After five wrong passcodes in a row every further try has to wait: 1 minute, then 5, then
    /// 15 twice, then 60. While a wait is running this throws
    /// ``VaultError/tooManyAttempts(retryAfterSeconds:)`` without checking the passcode, right or
    /// wrong. The right passcode clears the count.
    public func unlock(passcode: String) throws {
        try withVaultErrors {
            try passcodeLock.withLock {
                guard stateLock.withLock({ hasPasscode }) else { throw VaultError.noPasscode }
                let unwrapped = try unwrapMasterKeyCountingAttempt(passcode: passcode)
                stateLock.withLock { masterKey = unwrapped }
            }
        }
    }

    /// Whole seconds until ``unlock(passcode:)`` will check a passcode again; 0 when it will now.
    public var secondsUntilUnlockAllowed: Int {
        throttle.remainingSeconds()
    }

    /// Drops the master key from memory. Operations already running finish with their own copy.
    public func lock() {
        stateLock.withLock { masterKey = nil }
    }

    /// Re-wraps the master key under `new`, with a fresh salt, after checking `old`.
    ///
    /// Checking `old` counts as a passcode try, with the same waits as ``unlock(passcode:)``.
    /// Works locked or unlocked and does not change the state. Items are untouched: the master key
    /// stays the same, and the keybag is replaced atomically, so a crash leaves either passcode
    /// working, never neither. Biometric unlock keeps working too: it holds that same master key,
    /// and its check value is made from the master key, not the passcode.
    public func changePasscode(from old: String, to new: String) throws {
        try withVaultErrors {
            try passcodeLock.withLock {
                guard stateLock.withLock({ hasPasscode }) else { throw VaultError.noPasscode }
                guard !new.isEmpty else { throw VaultError.emptyPasscode }
                let currentMasterKey = try unwrapMasterKeyCountingAttempt(passcode: old)
                let keybag = try withDeviceSecret { deviceSecret in
                    try Keybag.wrapping(
                        currentMasterKey, passcode: new, deviceSecret: deviceSecret,
                        iterations: configuration.kdfIterations)
                }
                try keybagFile.save(keybag)
            }
        }
    }

    // MARK: - Biometric unlock

    /// Turns on unlocking with Face ID or Touch ID: stores the master key in the biometric key
    /// store, with a check value beside the keybag that only this master key opens. Never
    /// prompts. Turning it on again replaces the stored key.
    ///
    /// Throws ``VaultError/locked`` or ``VaultError/noPasscode`` unless the vault is unlocked.
    public func enableBiometricUnlock() throws {
        try withVaultErrors {
            try passcodeLock.withLock {
                let currentMasterKey = try snapshotMasterKey()
                // The check value first: a stored key without one is never used, so a failure
                // between the two writes leaves biometric unlock off rather than unverifiable.
                try biometricCheck.save(for: currentMasterKey)
                var rawKey = currentMasterKey.withUnsafeBytes { Data($0) }
                defer { VaultCrypto.wipe(&rawKey) }
                try biometricKeyStore.saveKey(rawKey)
            }
        }
    }

    /// Turns biometric unlock off and deletes the stored key. Works in any state; the passcode is
    /// unaffected.
    public func disableBiometricUnlock() throws {
        try withVaultErrors {
            try passcodeLock.withLock {
                try biometricKeyStore.deleteKey()
                biometricCheck.remove()
            }
        }
    }

    /// Whether biometric unlock is on: a passcode is set, a key is stored, and this vault has the
    /// check value to verify it. Never prompts. False when the store cannot be asked.
    public var isBiometricUnlockEnabled: Bool {
        stateLock.withLock { hasPasscode }
            && biometricCheck.exists
            && ((try? biometricKeyStore.containsKey()) ?? false)
    }

    /// Unlocks with the master key kept in the biometric key store. Reading it is what makes the
    /// system ask for the owner's face or finger, showing `reason` where the system shows one, so
    /// this blocks until the prompt is answered; call it off the main thread.
    ///
    /// It is not a passcode try. It works while a passcode wait is running, and a dismissed or
    /// failed prompt changes no count. Success clears the count, as the right passcode does.
    ///
    /// Throws ``VaultError/biometricUnlockNotEnabled`` (never turned on, or the system dropped the
    /// key and it is off now), ``VaultError/biometricUnlockCancelled``,
    /// ``VaultError/biometricsUnavailable``, ``VaultError/biometricKeyMismatch`` (the stored key
    /// is not this vault's; it was removed) or ``VaultError/noPasscode``. On failure the vault
    /// stays as it was.
    public func unlockWithBiometrics(reason: String) throws {
        try withVaultErrors {
            try passcodeLock.withLock {
                guard stateLock.withLock({ hasPasscode }) else { throw VaultError.noPasscode }
                guard biometricCheck.exists else {
                    // Never turned on for this vault, so any stored key is an earlier install's.
                    // Removed without asking for a face or finger it could not use.
                    try? biometricKeyStore.deleteKey()
                    throw VaultError.biometricUnlockNotEnabled
                }
            }
            guard var rawKey = try biometricKeyStore.loadKey(reason: reason) else {
                // The check value says it was turned on, so the system dropped the key, as
                // `.biometryCurrentSet` does when a face or finger is enrolled. It is off now,
                // and the error says so rather than suggesting the finger did not match.
                passcodeLock.withLock { biometricCheck.remove() }
                throw VaultError.biometricUnlockNotEnabled
            }
            defer { VaultCrypto.wipe(&rawKey) }
            let candidate = rawKey.count == VaultCrypto.keyByteCount ? SymmetricKey(data: rawKey) : nil
            try passcodeLock.withLock {
                guard let candidate, try biometricCheck.matches(candidate) else {
                    try? biometricKeyStore.deleteKey()
                    biometricCheck.remove()
                    throw VaultError.biometricKeyMismatch
                }
                throttle.reset()
                stateLock.withLock { masterKey = candidate }
            }
        }
    }

    // MARK: - The app's record

    /// The bytes last saved with ``setAppData(_:)``, or `nil` if none were. The vault does not
    /// interpret them; they are how the app keeps what it remembers about locked content inside
    /// the vault rather than in its preferences.
    ///
    /// Throws ``VaultError/locked`` or ``VaultError/noPasscode`` unless the vault is unlocked, and
    /// ``VaultError/corruptedData`` when the record on disk fails authentication. A damaged record
    /// affects nothing else: items still list and read, and saving a new record replaces it.
    public func appData() throws -> Data? {
        try withVaultErrors {
            let currentMasterKey = try snapshotMasterKey()
            return try appDataLock.withLock { try appDataFile.load(masterKey: currentMasterKey) }
        }
    }

    /// Replaces the app's record with `data`, sealed with AES-256-GCM under a key of its own
    /// derived from the master key. The file is replaced atomically and flushed to storage, so a
    /// crash leaves the previous record or this one. Changing the passcode leaves it untouched.
    ///
    /// Throws ``VaultError/locked`` or ``VaultError/noPasscode`` unless the vault is unlocked.
    public func setAppData(_ data: Data) throws {
        try withVaultErrors {
            let currentMasterKey = try snapshotMasterKey()
            try appDataLock.withLock { try appDataFile.save(data, masterKey: currentMasterKey) }
        }
    }

    /// Every readable locked item, in natural order of title.
    ///
    /// An item whose manifest is damaged is left out rather than failing the whole list, so one bad
    /// item cannot hide all the others; ``damagedItemIDs()`` reports it.
    public func items() throws -> [VaultItemInfo] {
        try withVaultErrors { try readAllItems().readable }
    }

    /// IDs of items whose manifest is missing or fails authentication, so they cannot be listed or
    /// restored. ``deleteItem(_:)`` still removes them. Reveals nothing about their content.
    public func damagedItemIDs() throws -> [UUID] {
        try withVaultErrors { try readAllItems().damaged }
    }

    /// Locks the folder at `url`: encrypts every file into the vault, verifies the copy, then
    /// deletes the original. Returns the new item.
    ///
    /// Every regular file is kept except `.DS_Store`; empty directories are not. Before anything is
    /// written it rejects a source that is not a folder (``VaultError/sourceNotAFolder``), contains a
    /// symbolic link or other special entry (``VaultError/unsupportedEntry``), no files
    /// (``VaultError/sourceHasNoFiles``), or overlaps the vault (``VaultError/pathOverlapsVault``).
    /// A file may be any size: one larger than ``VaultConfiguration/chunkBytes`` is sealed in chunks.
    /// If a written copy does not verify, or the folder changes while it is being locked, throws
    /// ``VaultError/verificationFailed``. In all those cases the original is untouched. If the item
    /// is committed but the original cannot be deleted, throws
    /// ``VaultError/originalNotRemoved(itemID:)``.
    ///
    /// `progress` is called with zero files done, then after each file.
    public func addFolder(at url: URL, progress: (@Sendable (VaultProgress) -> Void)? = nil) throws -> VaultItemInfo {
        try withVaultErrors {
            let currentMasterKey = try snapshotMasterKey()
            // Locking the vault, or a folder containing it, would end by deleting the vault.
            if FileSystem.isSameOrInside(url, vaultDirectory) || FileSystem.isSameOrInside(vaultDirectory, url) {
                throw VaultError.pathOverlapsVault
            }
            return try FolderLocker(store: store, chunkBytes: configuration.chunkBytes)
                .lock(url, masterKey: currentMasterKey, progress: progress)
        }
    }

    /// The decrypted contents of file `index` of item `id`, whole in memory. Meant for pages; a
    /// file is got back at any size by ``restoreItem(_:into:progress:placedIn:)``, which never
    /// holds one whole.
    ///
    /// Throws ``VaultError/itemNotFound`` or ``VaultError/fileNotFound`` for IDs and indices that do
    /// not exist, and ``VaultError/corruptedData`` when the sealed file is missing, altered, or
    /// belongs to another slot.
    public func data(forFile index: Int, inItem id: UUID) throws -> Data {
        try withVaultErrors {
            let currentMasterKey = try snapshotMasterKey()
            return try store.fileData(
                index: index, of: id, key: VaultCrypto.itemKey(masterKey: currentMasterKey, itemID: id))
        }
    }

    /// Unlocks an item: decrypts it into `directory` under its title, verifies it, then removes it
    /// from the vault. Returns the created folder.
    ///
    /// If the title is taken, the folder is named "Title 2", "Title 3", and so on. A failure leaves
    /// the vault item intact and no partial folder. If the folder is restored but the item cannot
    /// be removed, throws ``VaultError/vaultItemNotRemoved(itemID:)``. `directory` must be an
    /// existing folder outside the vault.
    ///
    /// `progress` is called with zero files done, then after each file.
    ///
    /// `chooseFolder`, when given, is asked where the finished folder goes: a folder on
    /// `directory`'s volume and outside the vault, or `nil` for `directory` itself. It is asked at
    /// the last moment, when every file is decrypted and verified and only the move is left, so
    /// that what the caller checks about that folder still holds when the folder is moved in:
    /// decrypting a large item takes long enough for a folder to be renamed or replaced meanwhile.
    /// The hidden staging folder is in `directory` whichever folder is chosen, so an interrupted
    /// restore leaves its leftover in one known place, where the next restore of the item removes
    /// it.
    public func restoreItem(
        _ id: UUID, into directory: URL, progress: (@Sendable (VaultProgress) -> Void)? = nil,
        placedIn chooseFolder: (@Sendable () -> URL?)? = nil
    ) throws -> URL {
        try withVaultErrors {
            let currentMasterKey = try snapshotMasterKey()
            try checkRestoreDestination(directory)
            return try FolderRestorer(store: store).restore(
                id, stagedIn: directory,
                placedIn: {
                    guard let chosen = chooseFolder?() else { return directory }
                    try self.checkRestoreDestination(chosen)
                    return chosen
                },
                itemKey: VaultCrypto.itemKey(masterKey: currentMasterKey, itemID: id), progress: progress)
        }
    }

    /// A restored folder may only go into an existing folder outside the vault.
    private func checkRestoreDestination(_ directory: URL) throws {
        guard FileSystem.isDirectory(directory) else { throw VaultError.destinationNotAFolder }
        if FileSystem.isSameOrInside(directory, vaultDirectory) { throw VaultError.pathOverlapsVault }
    }

    /// Permanently deletes part of item `id`: every file lying directly in one of `directories`,
    /// each a path inside the item, `/`-separated, `""` for its top level. That is how a book's
    /// pages lie (``VaultBookInfo/relativeDirectory``), so this deletes those books, with
    /// whatever else lies beside their pages. Files in folders below a directory are kept. A
    /// directory with no file in it changes nothing.
    ///
    /// Returns the item as it is afterwards, or `nil` when no file of it is left and the item
    /// itself was deleted. The files that stay keep their indices. What is deleted cannot be got
    /// back: it is not restored when the lock is removed.
    ///
    /// Throws ``VaultError/itemNotFound`` for an item that does not exist, and
    /// ``VaultError/corruptedData`` for one whose manifest cannot be read; nothing is deleted
    /// then. A crash at any point leaves the item whole, with the files either all still in it or
    /// all gone from it.
    @discardableResult
    public func deleteFiles(directlyIn directories: Set<String>, ofItem id: UUID) throws -> VaultItemInfo? {
        try withVaultErrors {
            let currentMasterKey = try snapshotMasterKey()
            let itemKey = VaultCrypto.itemKey(masterKey: currentMasterKey, itemID: id)
            return try removalLock.withLock {
                try store.removeFiles(of: id, key: itemKey) { directories.contains($0.directory) }
            }.map { VaultItemInfo(id: id, manifest: $0) }
        }
    }

    /// Permanently deletes item `id` from the vault.
    public func deleteItem(_ id: UUID) throws {
        try withVaultErrors {
            _ = try snapshotMasterKey()
            try store.remove(id)
        }
    }

    /// Opens every item's manifest, sorting items into readable and damaged.
    private func readAllItems() throws -> (readable: [VaultItemInfo], damaged: [UUID]) {
        let currentMasterKey = try snapshotMasterKey()
        var readable: [VaultItemInfo] = []
        var damaged: [UUID] = []
        for id in try store.itemIDs() {
            let itemKey = VaultCrypto.itemKey(masterKey: currentMasterKey, itemID: id)
            do {
                // Contents left by a deletion that was stopped go the first time the item is
                // listed again, which is when the vault is next opened.
                removalLock.withLock { store.finishRemovals(of: id, key: itemKey) }
                readable.append(VaultItemInfo(id: id, manifest: try store.manifest(of: id, key: itemKey)))
            } catch VaultError.itemNotFound {
                // Deleted by a concurrent call between listing and reading.
            } catch VaultError.corruptedData {
                damaged.append(id)
            }
        }
        return (readable.sorted(by: VaultItemInfo.precedes), damaged.sorted { $0.uuidString < $1.uuidString })
    }

    // MARK: - Key handling

    /// The master key a vault operation runs with, or the reason there is none.
    private func snapshotMasterKey() throws -> SymmetricKey {
        try stateLock.withLock {
            if let masterKey { return masterKey }
            throw hasPasscode ? VaultError.locked : VaultError.noPasscode
        }
    }

    /// Checks `passcode` as one counted try. Caller holds `passcodeLock`, which also keeps two
    /// tries from reading the same count.
    private func unwrapMasterKeyCountingAttempt(passcode: String) throws -> SymmetricKey {
        let wait = throttle.remainingSeconds()
        guard wait == 0 else { throw VaultError.tooManyAttempts(retryAfterSeconds: wait) }
        let previous = try throttle.beginAttempt()
        do {
            let unwrapped = try unwrapMasterKey(passcode: passcode)
            throttle.reset()
            return unwrapped
        } catch VaultError.wrongPasscode {
            throw VaultError.wrongPasscode
        } catch {
            // The passcode was never tested, so this try must not count against the owner.
            throttle.restore(previous)
            throw error
        }
    }

    /// Reads the keybag and unwraps the master key with `passcode`. Caller holds `passcodeLock`.
    private func unwrapMasterKey(passcode: String) throws -> SymmetricKey {
        let keybag = try keybagFile.load()
        return try withDeviceSecret { deviceSecret in
            // An empty passcode can never have been set; skip the slow derivation.
            guard !passcode.isEmpty else { throw VaultError.wrongPasscode }
            return try keybag.unwrapMasterKey(passcode: passcode, deviceSecret: deviceSecret)
        }
    }

    /// Runs `body` with the stored device secret and wipes this copy afterwards.
    private func withDeviceSecret<T>(_ body: (Data) throws -> T) throws -> T {
        guard var deviceSecret = try secretStore.loadSecret() else { throw VaultError.deviceSecretMissing }
        defer { VaultCrypto.wipe(&deviceSecret) }
        guard deviceSecret.count == VaultCrypto.deviceSecretByteCount else { throw VaultError.corruptedData }
        return try body(deviceSecret)
    }

    private func existingOrNewDeviceSecret() throws -> Data {
        if let existing = try secretStore.loadSecret() {
            guard existing.count == VaultCrypto.deviceSecretByteCount else { throw VaultError.corruptedData }
            return existing
        }
        let created = try VaultCrypto.randomBytes(VaultCrypto.deviceSecretByteCount)
        try secretStore.saveSecret(created)
        return created
    }
}
