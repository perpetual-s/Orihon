import Foundation

/// Tuning for a ``Vault``.
public struct VaultConfiguration: Sendable {
    /// PBKDF2-HMAC-SHA256 iterations used when a passcode is set or changed. Unlocking uses the
    /// count stored in the keybag, so changing this later does not lock anyone out.
    public var kdfIterations: Int
    /// The size of the pieces a large file is sealed in; 4 MiB by default.
    ///
    /// A file up to this size is sealed whole, which holds it in memory a few times over while it
    /// is sealed and verified; a larger one is sealed a chunk at a time, so a file of any size can
    /// be locked, read and restored (the vault once refused files over 64 MiB because all were
    /// sealed whole). Manga pages are a few MiB and stay whole. Each sealed file records its own
    /// chunk size, so changing this later does not affect files already locked.
    public var chunkBytes: Int

    /// Creates a configuration. `kdfIterations` must be in `1...UInt32.max` and `chunkBytes` in
    /// 1 byte...64 MiB.
    public init(kdfIterations: Int = 600_000, chunkBytes: Int = 4 * 1024 * 1024) {
        self.kdfIterations = kdfIterations
        self.chunkBytes = chunkBytes
    }
}

/// Where a ``Vault`` is in its passcode lifecycle.
public enum VaultState: Sendable {
    /// No passcode has been set; the vault holds nothing.
    case noPasscode
    /// A passcode exists and the master key is not in memory.
    case locked
    /// The master key is in memory; items can be listed, read, added and restored.
    case unlocked
}

/// One file of a locked item, as recorded in its encrypted manifest.
public struct VaultFileInfo: Codable, Hashable, Sendable {
    /// Position in the item, assigned in natural order of `relativePath`; also the sealed file's name on disk.
    public let index: Int
    /// The file's path inside the original folder, `/`-separated, for example `Chapter 01/001.webp`.
    public let relativePath: String
    /// Size of the original file in bytes.
    public let byteCount: Int
    /// Width as displayed (orientation applied), or nil when ImageIO cannot read the file as an image.
    public let pixelWidth: Int?
    /// Height as displayed (orientation applied), or nil when ImageIO cannot read the file as an image.
    public let pixelHeight: Int?
    /// True on the entry that stands in for a file deleted from the item (`ItemManifest.removing`).
    /// Absent from every other entry, so a manifest nothing was deleted from is written as it
    /// always was. Never seen outside the package: ``VaultItemInfo/files`` leaves such entries out.
    var deleted: Bool? = nil
}

/// The pages of one book inside a locked item: the images directly in one directory.
public struct VaultBookInfo: Hashable, Sendable {
    /// The directory's path inside the item, `/`-separated; `""` for the item's top level.
    public let relativeDirectory: String
    /// The images directly in that directory, in natural name order.
    public let pages: [VaultFileInfo]
}

/// A locked folder.
public struct VaultItemInfo: Identifiable, Hashable, Sendable {
    /// Random ID; names the item's directory on disk and keys any app state about it.
    public let id: UUID
    /// The original folder's name.
    public let title: String
    /// When the folder was locked.
    public let lockedAt: Date
    /// Every file in the item, ordered by ``VaultFileInfo/index``. The indices have gaps once
    /// something was deleted from the item (``Vault/deleteFiles(directlyIn:ofItem:)``): a file
    /// keeps the index it was locked under.
    public let files: [VaultFileInfo]

    /// One book per directory that directly contains images, in natural order of directory path.
    ///
    /// Follows the reading model in docs/design.md: an image is a file ImageIO could measure, and
    /// hidden files and anything under `__MACOSX` are not pages. They are still in ``files`` so a
    /// restore gives back the folder exactly.
    public var books: [VaultBookInfo] {
        var pagesByDirectory: [String: [VaultFileInfo]] = [:]
        for file in files where file.isPage {
            pagesByDirectory[file.directory, default: []].append(file)
        }
        // Indices follow natural path order, so index order is natural name order within a directory.
        return pagesByDirectory
            .map { VaultBookInfo(relativeDirectory: $0.key, pages: $0.value.sorted { $0.index < $1.index }) }
            .sorted { NaturalOrder.pathPrecedes($0.relativeDirectory, $1.relativeDirectory) }
    }
}

/// Progress of a long vault operation, reported once before the first file and after each file.
public struct VaultProgress: Hashable, Sendable {
    /// Files finished so far.
    public let completedFiles: Int
    /// Files in the whole operation.
    public let totalFiles: Int
}

/// The progress callback shape shared by the long operations.
typealias ProgressHandler = @Sendable (VaultProgress) -> Void

extension VaultItemInfo {
    init(id: UUID, manifest: ItemManifest) {
        self.init(id: id, title: manifest.title, lockedAt: manifest.lockedAt, files: manifest.liveFiles)
    }

    /// Natural title order, then lock time and ID so the order is total and stable.
    static func precedes(_ lhs: VaultItemInfo, _ rhs: VaultItemInfo) -> Bool {
        if lhs.title != rhs.title {
            return NaturalOrder.precedes(lhs.title, rhs.title)
        }
        if lhs.lockedAt != rhs.lockedAt {
            return lhs.lockedAt < rhs.lockedAt
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}

extension VaultFileInfo {
    /// Whether this entry stands in for a file deleted from the item.
    var isDeleted: Bool { deleted == true }

    /// The directory part of ``relativePath``; `""` at the top level.
    var directory: String {
        PathNames.parent(of: relativePath) ?? ""
    }

    /// Whether the reader shows this file as a page.
    var isPage: Bool {
        guard pixelWidth != nil, pixelHeight != nil else { return false }
        return !PathNames.of(relativePath).contains { $0.hasPrefix(".") || $0 == "__MACOSX" }
    }
}
