import Foundation
import OrihonCore

extension ReaderBook {
    /// A book folder in Documents, for the reader. Lists the folder, so call it off the
    /// main thread. Throws when the folder cannot be listed.
    static func folder(at url: URL, title: String, documents: URL) throws -> ReaderBook {
        ReaderBook(
            id: BookID.folder(relativePath: BookID.relativePath(of: url, in: documents)),
            title: title,
            source: try FolderPageSource(directory: url),
            isLocked: false
        )
    }
}
