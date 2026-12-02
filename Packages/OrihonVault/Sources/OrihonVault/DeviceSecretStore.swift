import Foundation

/// Holds the 32-byte device secret that is mixed into the passcode-derived key.
///
/// The secret makes a copied vault useless without the device it came from, so the production
/// store keeps it where backups and other devices cannot reach it (``KeychainDeviceSecretStore``).
public protocol DeviceSecretStore: Sendable {
    /// Returns the stored secret, or nil when none is stored.
    func loadSecret() throws -> Data?
    /// Stores `secret`, replacing any existing one.
    func saveSecret(_ secret: Data) throws
    /// Removes the stored secret. Removing a secret that is not there is not an error.
    func deleteSecret() throws
}

/// A ``DeviceSecretStore`` that keeps the secret in memory, for tests and previews.
public final class InMemoryDeviceSecretStore: DeviceSecretStore, @unchecked Sendable {
    // `secret` is only touched under `lock`.
    private let lock = NSLock()
    private var secret: Data?

    /// Creates a store, optionally holding `secret` already.
    public init(secret: Data? = nil) {
        self.secret = secret
    }

    /// Returns the stored secret, or nil when none is stored.
    public func loadSecret() throws -> Data? {
        lock.withLock { secret }
    }

    /// Stores `secret`, replacing any existing one.
    public func saveSecret(_ secret: Data) throws {
        lock.withLock { self.secret = secret }
    }

    /// Removes the stored secret.
    public func deleteSecret() throws {
        lock.withLock { secret = nil }
    }
}
