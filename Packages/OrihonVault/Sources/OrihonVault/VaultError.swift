import Foundation

/// Every error a ``Vault`` method throws.
///
/// The cases fall into groups the app can act on differently:
///
/// - **Caller mistakes and state:** ``noPasscode``, ``passcodeAlreadySet``, ``emptyPasscode``,
///   ``wrongPasscode``, ``tooManyAttempts(retryAfterSeconds:)``, ``locked``, ``itemNotFound``, ``fileNotFound``, ``sourceNotAFolder``,
///   ``sourceHasNoFiles``, ``unsupportedEntry``, ``pathOverlapsVault``,
///   ``destinationNotAFolder``. Nothing was changed, except that a wrong passcode is counted
///   toward the attempt limit.
/// - **Damaged data:** ``deviceSecretMissing`` and ``corruptedData``. The vault's own files or the
///   device secret are not what the vault wrote.
/// - **Aborted safely:** ``verificationFailed``. The encrypted or restored copy did not read back
///   correctly, or the source changed while it was being locked. Nothing was committed and the
///   original is untouched.
/// - **Partly done:** ``originalNotRemoved(itemID:)`` and ``vaultItemNotRemoved(itemID:)``.
///   The operation committed but its final clean-up step failed; no data was lost.
/// - **Environment:** ``storageFailure(domain:code:)``, such as a full disk or a Keychain error.
/// - **Biometric unlock:** ``biometricUnlockNotEnabled``, ``biometricUnlockCancelled``,
///   ``biometricsUnavailable`` and ``biometricKeyMismatch``. The vault stays locked, the
///   passcode still works, and nothing counts toward the attempt limit.
///
/// No case carries a passcode, key material, a path, or the title or file names of locked
/// content, so logging an error cannot leak them.
public enum VaultError: Error, Hashable, Sendable {
    /// No passcode has been set yet; call ``Vault/setPasscode(_:)`` first.
    case noPasscode
    /// ``Vault/setPasscode(_:)`` was called on a vault that already has a passcode.
    case passcodeAlreadySet
    /// A new passcode was empty.
    case emptyPasscode
    /// The passcode did not unlock the keybag. A tampered keybag looks the same.
    case wrongPasscode
    /// Too many wrong passcodes in a row. The passcode given was not checked; no passcode will be
    /// until `retryAfterSeconds` have passed.
    case tooManyAttempts(retryAfterSeconds: Int)
    /// The vault is locked; unlock it first.
    case locked
    /// No item with that ID is in the vault.
    case itemNotFound
    /// The item has no file at that index.
    case fileNotFound
    /// The folder to lock does not exist, is not a directory, or is a symbolic link.
    case sourceNotAFolder
    /// The folder to lock contains no files other than `.DS_Store`.
    case sourceHasNoFiles
    /// The folder to lock contains something other than regular files and directories,
    /// such as a symbolic link.
    case unsupportedEntry
    /// The folder to lock or restore into is the vault directory, inside it, or (for locking)
    /// contains it.
    case pathOverlapsVault
    /// The folder to restore into does not exist or is not a directory.
    case destinationNotAFolder
    /// A keybag exists but the device secret store has no secret, so the vault cannot be opened.
    case deviceSecretMissing
    /// Vault data failed authentication or is malformed.
    case corruptedData
    /// A written copy did not match its source, or the source changed during the operation.
    case verificationFailed
    /// The folder was locked into the vault as item `itemID` and verified, but deleting the original
    /// failed. What is left of the original stays visible where it was: possibly all of it,
    /// possibly some of its files, possibly only the empty folder. Locking that leftover again would
    /// create a second, partial item; tell the user the lock succeeded and the rest needs deleting.
    case originalNotRemoved(itemID: UUID)
    /// Item `itemID` was restored to its folder and verified, but removing it from the vault
    /// failed, so it is in both places. ``Vault/deleteItem(_:)`` removes the vault copy. The
    /// folder's URL is not carried because its name is the title of an item that is still locked.
    case vaultItemNotRemoved(itemID: UUID)
    /// The file system or Keychain reported an error. Only the error's domain and code are kept:
    /// file-system errors carry paths, and paths can contain locked titles and file names.
    case storageFailure(domain: String, code: Int)
    /// Biometric unlock is not turned on for this vault. A key found in the biometric store
    /// without this vault's check value, left by an earlier install, was removed unused.
    case biometricUnlockNotEnabled
    /// The owner dismissed the Face ID or Touch ID prompt, or the system ended it, for example
    /// because the app left the foreground.
    case biometricUnlockCancelled
    /// Face ID or Touch ID cannot be used now: no face or finger matched before the system gave
    /// up, biometrics are locked out or turned off, or the stored key was invalidated because a
    /// face or finger was enrolled or removed. When the key is gone, biometric unlock is now off.
    case biometricsUnavailable
    /// The key in the biometric store is not this vault's master key, for example one an earlier
    /// install left in the Keychain. It was removed and biometric unlock is now off.
    case biometricKeyMismatch
}

/// Runs `body`, passing ``VaultError``s through and turning anything else into
/// ``VaultError/storageFailure(domain:code:)`` without the original error's paths.
func withVaultErrors<T>(_ body: () throws -> T) throws -> T {
    do {
        return try body()
    } catch let error as VaultError {
        throw error
    } catch {
        let underlying = error as NSError
        throw VaultError.storageFailure(domain: underlying.domain, code: underlying.code)
    }
}
