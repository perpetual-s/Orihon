import Foundation
import OrihonVault

/// A message the model shows in an alert. Both texts are already localized.
struct AppNotice: Identifiable {
    let id = UUID()
    let title: String
    let message: String

    /// A book that could not be opened, from the library or as the next book.
    static func cannotOpen(title: String) -> AppNotice {
        AppNotice(
            title: String(localized: "Can’t Open “\(title)”", comment: "Alert title. The placeholder is a book's name."),
            message: String(localized: "The folder may have been moved or deleted.", comment: "Alert message: why a book couldn't be opened."))
    }
}

/// User-facing text for vault errors.
///
/// Only folder names that are visible in the library when the message appears are used, and no
/// message carries a path: a still-locked title must never be on screen while the vault is
/// locked, and a notice can outlive the session it was made in.
enum VaultMessages {
    static var deviceSecretMissing: String {
        String(
            localized: "These locked folders were created on another iPhone, or this iPhone’s key for them is gone. They can’t be opened here.",
            comment: "Shown when the encrypted folders cannot be opened on this device.")
    }

    /// Shown in the passcode sheet when unlocking or creating a passcode fails for a reason
    /// other than a wrong passcode, or unlocking with a face or finger fails other than by
    /// being cancelled. `biometryName` is the localized "Face ID", "Touch ID" or "Optic ID" when
    /// known; without one the sentence names biometric unlock in general, as its own sentence,
    /// so no language has to fit a product name and a generic phrase into one grammar.
    static func passcodeFailure(_ error: any Error, biometryName: String?) -> String {
        switch error as? VaultError {
        case .biometricsUnavailable:
            // Also a finger or face that did not match before the system gave up.
            if let biometryName {
                String(
                    localized: "\(biometryName) didn’t work. Enter your passcode.",
                    comment: "Passcode card. The placeholder is Face ID, Touch ID or Optic ID, as this language names it.")
            } else {
                String(localized: "Biometric unlock didn’t work. Enter your passcode.", comment: "Passcode card.")
            }
        case .biometricKeyMismatch:
            if let biometryName {
                String(
                    localized: "\(biometryName) couldn’t open these locked folders and was turned off. Enter your passcode.",
                    comment: "Passcode card. The placeholder is Face ID, Touch ID or Optic ID, as this language names it.")
            } else {
                String(
                    localized: "Biometric unlock couldn’t open these locked folders and was turned off. Enter your passcode.",
                    comment: "Passcode card.")
            }
        case .biometricUnlockNotEnabled:
            if let biometryName {
                String(
                    localized: "\(biometryName) is turned off for locked folders. Enter your passcode.",
                    comment: "Passcode card. The placeholder is Face ID, Touch ID or Optic ID, as this language names it.")
            } else {
                String(localized: "Biometric unlock is turned off for locked folders. Enter your passcode.", comment: "Passcode card.")
            }
        case .deviceSecretMissing:
            deviceSecretMissing
        case .corruptedData:
            String(
                localized: "The key that protects your locked folders is damaged, so they can’t be opened.",
                comment: "Passcode card.")
        case .storageFailure(let domain, let code) where isOutOfSpace(domain: domain, code: code):
            // Checking a passcode first saves the attempt count, which a full disk prevents.
            String(localized: "Your iPhone is out of storage. Free up some space, then try again.", comment: "Passcode card.")
        default:
            String(localized: "Orihon couldn’t open its locked storage. Try again.", comment: "Passcode card. Orihon is the app's name.")
        }
    }

    private static func isOutOfSpace(domain: String, code: Int) -> Bool {
        (domain == NSCocoaErrorDomain && code == NSFileWriteOutOfSpaceError)
            || (domain == NSPOSIXErrorDomain && code == Int(ENOSPC))
    }

    /// Locking failed and, as the vault guarantees for these cases, the original is untouched.
    static func lockFailed(folderName: String, error: any Error) -> AppNotice {
        let reason = switch error as? VaultError {
        case .sourceHasNoFiles:
            String(localized: "The folder has no files to lock.", comment: "Why a folder couldn't be locked.")
        case .unsupportedEntry:
            String(
                localized: "The folder contains a link or another item that isn’t a regular file or folder.",
                comment: "Why a folder couldn't be locked.")
        case .sourceNotAFolder:
            String(localized: "The folder is no longer there.", comment: "Why a folder couldn't be locked.")
        case .verificationFailed:
            String(
                localized: "The folder changed while it was being locked, or the locked copy didn’t check out.",
                comment: "Why a folder couldn't be locked: the encrypted copy did not match the original when compared.")
        case .deviceSecretMissing: deviceSecretMissing
        case .locked:
            String(
                localized: "Locked folders were closed before the folder could be locked.",
                comment: "Why a folder couldn't be locked: the encrypted storage was closed (locked again) first.")
        default:
            String(
                localized: "Orihon couldn’t write the locked copy. Check that there is enough free space.",
                comment: "Why a folder couldn't be locked.")
        }
        return AppNotice(
            title: String(
                localized: "Couldn’t Lock “\(folderName)”",
                comment: "Alert title. The placeholder is a folder's name."),
            message: String(
                localized: "\(reason) Nothing was changed; the folder is still where it was.",
                comment: "Alert message after a lock failed. The placeholder is one or two sentences saying why.")
        )
    }

    /// What the app remembers about locked folders could not be read when the vault opened, so
    /// nothing is locked or unlocked: a lock would lose the folder's places and favorites.
    static var lockedRecordUnavailable: AppNotice {
        AppNotice(
            title: String(localized: "Can’t Change Locked Folders Now", comment: "Alert title."),
            message: String(
                localized: "Orihon couldn’t read what it remembers about your locked folders, so it won’t lock or unlock anything until it can. Close the locked folders, open them again, then try again.",
                comment: "Alert message. What Orihon remembers is the reading places and favorites of locked books.")
        )
    }

    /// The record was written by a newer version of the app, which this version leaves alone.
    static var lockedRecordFromNewerVersion: AppNotice {
        AppNotice(
            title: String(localized: "Update Orihon to Change Locked Folders", comment: "Alert title."),
            message: String(
                localized: "Your locked folders were last opened with a newer version of Orihon. So that nothing it remembers about them is lost, this version won’t lock or unlock folders. Update Orihon, then try again.",
                comment: "Alert message.")
        )
    }

    static func originalNotRemoved(folderName: String) -> AppNotice {
        AppNotice(
            title: String(localized: "“\(folderName)” Is Locked", comment: "Alert title. The placeholder is a folder's name."),
            // Documents is reached from a Mac in Finder, not from the Files app (docs/design.md).
            message: String(
                localized: "Its original folder couldn’t be deleted, so it is still visible in the library and in Finder. The locked copy is complete. Connect this iPhone to your Mac and delete the original in Finder.",
                comment: "Alert message after a folder was locked but its unencrypted original stayed. Finder is the Mac app.")
        )
    }

    /// Restoring failed; the vault item is intact. No title, because the item is still locked.
    static func removeLockFailed(error: any Error) -> AppNotice {
        let reason = switch error as? VaultError {
        case .verificationFailed:
            String(
                localized: "The unlocked copy didn’t check out.",
                comment: "Why a lock couldn't be removed: the decrypted copy did not match when compared.")
        case .corruptedData:
            String(localized: "Part of the locked copy is damaged.", comment: "Why a lock couldn't be removed.")
        case .locked:
            String(
                localized: "Locked folders were closed before the lock could be removed.",
                comment: "Why a lock couldn't be removed: the encrypted storage was closed (locked again) first.")
        case .itemNotFound:
            String(localized: "It is no longer among your locked folders.", comment: "Why a lock couldn't be removed.")
        case .destinationNotAFolder:
            String(localized: "The folder to put it back in couldn’t be found.", comment: "Why a lock couldn't be removed.")
        default:
            String(
                localized: "Orihon couldn’t write the unlocked copy. Check that there is enough free space.",
                comment: "Why a lock couldn't be removed.")
        }
        return AppNotice(
            title: String(localized: "Couldn’t Remove the Lock", comment: "Alert title."),
            message: String(
                localized: "\(reason) The folder is still locked.",
                comment: "Alert message after removing a lock failed. The placeholder is one sentence saying why."))
    }

    /// No title: the item is still locked, and the folder may have been restored under
    /// another name ("Title 2") when the title was taken.
    static var vaultItemNotRemoved: AppNotice {
        AppNotice(
            title: String(localized: "The Folder Is Back in the Library", comment: "Alert title."),
            message: String(
                localized: "It couldn’t be removed from your locked folders, so it is also still locked. Both copies are complete.",
                comment: "Alert message after a lock was removed but the encrypted copy stayed.")
        )
    }

    /// Shown under the switch in Settings, which then shows the state the vault reports.
    /// Biometric unlock was on, but this iPhone no longer offers a face or finger to Orihon.
    static var biometricsNoLongerAvailable: String {
        String(
            localized: "Face ID or Touch ID isn’t available to Orihon, so it was turned off for locked folders. Enter your passcode.",
            comment: "Passcode card. Use this language's names for Face ID and Touch ID.")
    }

    /// `biometryName` as in `passcodeFailure`.
    static func biometricSwitchFailed(turningOn: Bool, biometryName: String?) -> String {
        switch (turningOn, biometryName) {
        case (true, let name?):
            String(
                localized: "\(name) couldn’t be turned on. Try again.",
                comment: "Under a switch in Settings. The placeholder is Face ID, Touch ID or Optic ID, as this language names it.")
        case (false, let name?):
            String(
                localized: "\(name) couldn’t be turned off. Try again.",
                comment: "Under a switch in Settings. The placeholder is Face ID, Touch ID or Optic ID, as this language names it.")
        case (true, nil):
            String(localized: "Biometric unlock couldn’t be turned on. Try again.", comment: "Under a switch in Settings.")
        case (false, nil):
            String(localized: "Biometric unlock couldn’t be turned off. Try again.", comment: "Under a switch in Settings.")
        }
    }

    static var damagedItemsNotDeleted: AppNotice {
        AppNotice(
            title: String(localized: "Couldn’t Delete Damaged Items", comment: "Alert title. Items are locked folders whose encrypted data is damaged."),
            message: String(localized: "Some damaged locked items couldn’t be deleted. Try again.", comment: "Alert message.")
        )
    }

    /// Names nothing: a notice stays up when the vault locks.
    static var lockedItemsNotDeleted: AppNotice {
        AppNotice(
            title: String(localized: "Couldn’t Delete Locked Items", comment: "Alert title after deleting locked books or folders failed."),
            message: String(
                localized: "Some locked items couldn’t be deleted. Open your locked folders and try again.",
                comment: "Alert message after deleting locked books or folders failed, or could not start because the locked folders were closed or busy.")
        )
    }

    static var vaultUnavailable: AppNotice {
        AppNotice(
            title: String(localized: "Locked Folders Unavailable", comment: "Alert title."),
            message: String(localized: "Orihon couldn’t open the storage for locked folders on this iPhone.", comment: "Alert message.")
        )
    }
}
