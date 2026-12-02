import Foundation

/// Holds the copy of the master key that unlocks the vault with Face ID or Touch ID.
///
/// Only reading the key asks the system for the owner's face or finger; storing, deleting and
/// ``containsKey()`` never do. The production store is ``KeychainBiometricKeyStore``.
public protocol BiometricKeyStore: Sendable {
    /// Stores `key`, replacing any key already stored. Never prompts.
    func saveKey(_ key: Data) throws
    /// Asks the system for the owner's face or finger, showing `reason` where the system shows
    /// one, and returns the stored key; nil when no key is stored. Blocks until the prompt is
    /// answered.
    ///
    /// Throws ``VaultError/biometricUnlockCancelled`` when the owner or the system dismissed the
    /// prompt, and ``VaultError/biometricsUnavailable`` when biometrics cannot be used now.
    func loadKey(reason: String) throws -> Data?
    /// Removes the stored key. Removing a key that is not there is not an error. Never prompts.
    func deleteKey() throws
    /// Whether a key is stored, without prompting.
    func containsKey() throws -> Bool
}

/// A ``BiometricKeyStore`` that keeps the key in memory, for tests and previews. Loading never
/// prompts; set ``loadFailure`` to make it answer as a dismissed or failed prompt would.
public final class InMemoryBiometricKeyStore: BiometricKeyStore, @unchecked Sendable {
    // Every stored property is only touched under `lock`.
    private let lock = NSLock()
    private var key: Data?
    private var failure: VaultError?
    private var reason: String?

    /// Creates a store, optionally holding `key` already.
    public init(key: Data? = nil) {
        self.key = key
    }

    /// When set, ``loadKey(reason:)`` throws it instead of returning the key.
    public var loadFailure: VaultError? {
        get { lock.withLock { failure } }
        set { lock.withLock { failure = newValue } }
    }

    /// The reason given to the latest ``loadKey(reason:)``; nil if it was never called.
    public var lastReason: String? {
        lock.withLock { reason }
    }

    public func saveKey(_ key: Data) throws {
        lock.withLock { self.key = key }
    }

    public func loadKey(reason: String) throws -> Data? {
        try lock.withLock {
            self.reason = reason
            if let failure { throw failure }
            return key
        }
    }

    public func deleteKey() throws {
        lock.withLock { key = nil }
    }

    public func containsKey() throws -> Bool {
        lock.withLock { key != nil }
    }
}
