import Foundation
import LocalAuthentication
import Security

/// A ``BiometricKeyStore`` backed by a Keychain generic password that only the enrolled face or
/// finger can read.
///
/// The item's access control is `.biometryCurrentSet` with
/// `kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly`, and it is not synchronizable. So it never
/// leaves this device or comes back from a backup, it is gone if the device passcode is removed,
/// and enrolling or removing a face or finger invalidates it; the owner then uses the vault
/// passcode. The device passcode is deliberately not accepted in place of a face or finger: it
/// must not open the vault.
///
/// Errors other than the ones ``BiometricKeyStore`` names are `NSError`s in
/// `NSOSStatusErrorDomain` carrying the `OSStatus`.
public struct KeychainBiometricKeyStore: BiometricKeyStore {
    /// The `kSecAttrService` of the Keychain item.
    public let service: String
    /// The `kSecAttrAccount` of the Keychain item.
    public let account: String

    /// Creates a store for the Keychain item identified by `service` and `account`.
    public init(service: String, account: String) {
        self.service = service
        self.account = account
    }

    public func saveKey(_ key: Data) throws {
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .biometryCurrentSet, &error)
        else {
            if let error = error?.takeRetainedValue() { throw error }
            throw keychainError(errSecParam)
        }
        // Replacing the data of a protected item would itself ask for a face or finger, so the
        // old item is deleted and a new one added instead.
        try deleteKey()
        var attributes = itemQuery
        attributes[kSecValueData as String] = key
        attributes[kSecAttrAccessControl as String] = access
        // Remembered so `containsKey` can tell, without a prompt, that the enrolled faces or
        // fingers have changed since and the system will no longer release this key.
        attributes[kSecAttrGeneric as String] = Self.enrollmentState()
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else { throw keychainError(status) }
    }

    public func loadKey(reason: String) throws -> Data? {
        let context = LAContext()
        context.localizedReason = reason
        // The passcode field on Orihon's own card is the fallback. The system's fallback button
        // would only end the prompt with an error that is hard to tell from a failure.
        context.localizedFallbackTitle = ""
        var query = itemQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecUseAuthenticationContext as String] = context
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let key = result as? Data else { throw keychainError(errSecInternalError) }
            return key
        case errSecItemNotFound:
            return nil
        case errSecUserCanceled:
            throw VaultError.biometricUnlockCancelled
        case errSecAuthFailed, errSecInteractionNotAllowed, errSecNotAvailable:
            // No face or finger matched before the system gave up, biometrics are locked out or
            // were turned off, or the app is not in front.
            throw VaultError.biometricsUnavailable
        default:
            throw keychainError(status)
        }
    }

    public func deleteKey() throws {
        let status = SecItemDelete(itemQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw keychainError(status) }
    }

    public func containsKey() throws -> Bool {
        let context = LAContext()
        // Fail instead of prompting, should the system want a face or finger for this query.
        context.interactionNotAllowed = true
        var query = itemQuery
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecUseAuthenticationContext as String] = context
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            let saved = (result as? [String: Any])?[kSecAttrGeneric as String] as? Data
            if let saved, let current = Self.enrollmentState(), saved != current {
                // A face or finger was enrolled or removed after the key was saved. Which error
                // reading such a key gives is not documented, so it is not left to that read:
                // the key is useless now and is reported, and made, absent.
                try? deleteKey()
                return false
            }
            return true
        case errSecInteractionNotAllowed:
            return true
        case errSecItemNotFound:
            return false
        default:
            throw keychainError(status)
        }
    }

    /// A value the system changes whenever a face or finger is enrolled or removed; nil when the
    /// device has no biometrics or the state cannot be read.
    private static func enrollmentState() -> Data? {
        LAContext().domainState.biometry.stateHash
    }

    private var itemQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
            // On macOS this selects the iOS-style keychain, which honours access control;
            // on iOS it is already the only keychain.
            kSecUseDataProtectionKeychain as String: true,
        ]
    }

    private func keychainError(_ status: OSStatus) -> NSError {
        NSError(domain: NSOSStatusErrorDomain, code: Int(status))
    }
}
