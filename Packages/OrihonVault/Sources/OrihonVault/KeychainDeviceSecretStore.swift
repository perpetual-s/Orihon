import Foundation
import Security

/// A ``DeviceSecretStore`` backed by a Keychain generic password.
///
/// The item is `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` and not synchronizable: it never
/// leaves this device, is not restored from a backup onto another one, and cannot be read while the
/// device is locked. Errors are `NSError`s in `NSOSStatusErrorDomain` carrying the `OSStatus`.
public struct KeychainDeviceSecretStore: DeviceSecretStore {
    /// The `kSecAttrService` of the Keychain item.
    public let service: String
    /// The `kSecAttrAccount` of the Keychain item.
    public let account: String

    /// Creates a store for the Keychain item identified by `service` and `account`.
    public init(service: String, account: String) {
        self.service = service
        self.account = account
    }

    /// Returns the stored secret, or nil when the Keychain has no such item.
    public func loadSecret() throws -> Data? {
        var query = itemQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let secret = result as? Data else { throw keychainError(errSecInternalError) }
            return secret
        case errSecItemNotFound:
            return nil
        default:
            throw keychainError(status)
        }
    }

    /// Stores `secret`, replacing any existing value and re-asserting the accessibility class.
    public func saveSecret(_ secret: Data) throws {
        let attributes: [String: Any] = [
            kSecValueData as String: secret,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let addStatus = SecItemAdd(itemQuery.merging(attributes) { $1 } as CFDictionary, nil)
        switch addStatus {
        case errSecSuccess:
            return
        case errSecDuplicateItem:
            let updateStatus = SecItemUpdate(itemQuery as CFDictionary, attributes as CFDictionary)
            guard updateStatus == errSecSuccess else { throw keychainError(updateStatus) }
        default:
            throw keychainError(addStatus)
        }
    }

    /// Removes the Keychain item if it exists.
    public func deleteSecret() throws {
        let status = SecItemDelete(itemQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw keychainError(status) }
    }

    private var itemQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
            // On macOS this selects the iOS-style keychain, which honours kSecAttrAccessible;
            // on iOS it is already the only keychain.
            kSecUseDataProtectionKeychain as String: true,
        ]
    }

    private func keychainError(_ status: OSStatus) -> NSError {
        NSError(domain: NSOSStatusErrorDomain, code: Int(status))
    }
}
