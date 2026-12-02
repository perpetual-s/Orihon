import CryptoKit
import Foundation

/// The encrypted description of one item: everything that would reveal what was locked.
struct ItemManifest: Codable, Equatable {
    static let currentFormatVersion = 1

    let formatVersion: Int
    let title: String
    let lockedAt: Date
    let files: [VaultFileInfo]

    /// The files still in the item: every entry but those standing in for a deleted one.
    var liveFiles: [VaultFileInfo] {
        files.filter { !$0.isDeleted }
    }

    /// The directory of the stand-in entries. Hidden, so that a build from before deletion
    /// existed, which reads a stand-in as a file, does not take it for a page.
    static let deletedDirectory = ".orihon-deleted"

    /// This manifest with every file `isDoomed` picks deleted.
    ///
    /// A deleted file's entry is not taken out, because a sealed file is bound to its index and
    /// an entry's index is its position: taking one out would move every later file to an index
    /// its contents do not open under. It is replaced by a stand-in at the same index that keeps
    /// nothing of the file, not its name, size or pixel size, and is marked `deleted`. A manifest
    /// with stand-ins is still one of this format, so an older build lists the item and reads
    /// what is left of it; it cannot restore the item, and fails without losing anything.
    func removing(_ isDoomed: (VaultFileInfo) -> Bool) -> ItemManifest {
        var taken = Set(files.lazy.filter { !$0.isDeleted }.map { Array($0.relativePath.utf8) })
        let remaining = files.map { file -> VaultFileInfo in
            guard !file.isDeleted, isDoomed(file) else { return file }
            // A name nothing in the item has: its own index, with a mark added for as long as a
            // file that really lies in a folder of this name has that one.
            var path = "\(Self.deletedDirectory)/\(file.index)"
            while !taken.insert(Array(path.utf8)).inserted { path += "-" }
            return VaultFileInfo(index: file.index, relativePath: path, byteCount: 0, pixelWidth: nil, pixelHeight: nil, deleted: true)
        }
        return ItemManifest(formatVersion: formatVersion, title: title, lockedAt: lockedAt, files: remaining)
    }

    /// Seals the manifest under the item key, bound to the item's ID.
    func sealed(itemID: UUID, key: SymmetricKey) throws -> Data {
        try VaultCrypto.seal(
            JSONEncoder().encode(self), using: key,
            authenticating: VaultCrypto.manifestAuthenticatedData(itemID: itemID))
    }

    /// Opens and validates a sealed manifest. Any failure is ``VaultError/corruptedData``.
    static func open(_ sealed: Data, itemID: UUID, key: SymmetricKey) throws -> ItemManifest {
        let plaintext = try VaultCrypto.open(
            sealed, using: key, authenticating: VaultCrypto.manifestAuthenticatedData(itemID: itemID))
        guard let manifest = try? JSONDecoder().decode(ItemManifest.self, from: plaintext) else {
            throw VaultError.corruptedData
        }
        try manifest.validate()
        return manifest
    }

    /// Checks what every manifest this package writes satisfies. A manifest is authenticated, so
    /// failing here means a bug or a foreign writer; the path rules matter because restoring
    /// writes to these paths, and a `..` or absolute path would escape the destination folder.
    func validate() throws {
        guard formatVersion == Self.currentFormatVersion, PathRules.isSafeName(title) else {
            throw VaultError.corruptedData
        }
        for (position, file) in files.enumerated() {
            guard file.index == position, file.byteCount >= 0, PathRules.isSafeRelativePath(file.relativePath) else {
                throw VaultError.corruptedData
            }
        }
        // Compare bytes: String equality treats NFC and NFD spellings as one name, but the file
        // system reported them as distinct entries.
        guard Set(files.map { Array($0.relativePath.utf8) }).count == files.count else {
            throw VaultError.corruptedData
        }
    }
}

/// What a name or relative path from a manifest may look like.
enum PathRules {
    /// A single path component: not empty, not `.` or `..`, no `/` and no NUL. The last two are
    /// looked for by Unicode scalar: a slash followed by a combining mark is a single Character
    /// that is not equal to "/", yet the file system still reads the slash.
    static func isSafeName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.unicodeScalars.contains { $0 == "/" || $0 == "\0" }
    }

    /// `/`-separated safe names. Rules out absolute paths (leading empty component), `..`, `.`,
    /// doubled and trailing slashes.
    static func isSafeRelativePath(_ path: String) -> Bool {
        PathNames.of(path).allSatisfy(isSafeName)
    }
}
