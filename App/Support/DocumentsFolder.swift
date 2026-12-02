import Foundation
import OrihonCore

/// The app's Documents folder, and every spelling its path can take.
///
/// On a device it is reached as `/var/...` but listings return `/private/var/...`, and Foundation
/// strips `/private` from a standardized path only while that path exists. Anything compared by
/// path, a folder's that may already be locked and gone included, is compared below Documents
/// against all of these (`BookID.relativePath(ofPath:inDocumentsSpelled:)`, `CoverKey`).
enum DocumentsFolder {
    static let url = URL.documentsDirectory
    /// Worked out once; the one read of the disk it needs is Documents itself, which always exists.
    static let spellings = BookID.spellings(of: url)
}
