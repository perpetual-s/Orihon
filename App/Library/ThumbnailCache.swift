import CoreGraphics
import Foundation
import OrihonCore

/// A cover to show: the first page of `source`, cached under `cacheKey`.
struct CoverImage: Equatable, Sendable {
    /// A `CoverKey`: a visible page's path below Documents, or a locked page's vault item ID and
    /// file index, never its title or file names. Covers are purged by `CoverKey.Scope`.
    let cacheKey: String
    let source: any PageSource

    static func == (lhs: CoverImage, rhs: CoverImage) -> Bool {
        lhs.cacheKey == rhs.cacheKey
    }

    /// The cover of a visible folder, read from its image file.
    static func file(_ url: URL) -> CoverImage {
        CoverImage(
            cacheKey: CoverKey.file(at: url, documentsSpelled: DocumentsFolder.spellings),
            source: FolderPageSource(pageURLs: [url]))
    }
}

/// Cover thumbnails, decoded off the main thread and kept in memory only. Covers are page
/// images, which must never reach a disk cache.
@MainActor
final class ThumbnailCache {
    static let shared = ThumbnailCache()

    private let cache = NSCache<NSString, CGImage>()
    /// NSCache cannot list its keys, and purging a locked folder's covers needs them: each
    /// stored key (the cover's key and a size) with the cover's own key, which a purge matches.
    private var keys: [String: String] = [:]
    /// Bumped by every purge, so a decode that started before a purge is not cached after it.
    private var purgeGeneration = 0

    private init() {
        cache.totalCostLimit = 64 * 1024 * 1024
    }

    /// The cover if it is already decoded at this size, without decoding anything; lets a cell
    /// scrolled back into view show its cover in its first frame.
    func cachedThumbnail(for cover: CoverImage, maxPixelDimension: Int) -> CGImage? {
        cache.object(forKey: Self.key(for: cover, maxPixelDimension: maxPixelDimension) as NSString)
    }

    /// The cover downsampled to `maxPixelDimension` on its longest side, or `nil` if it cannot
    /// be read.
    func thumbnail(for cover: CoverImage, maxPixelDimension: Int) async -> CGImage? {
        let key = Self.key(for: cover, maxPixelDimension: maxPixelDimension)
        if let cached = cache.object(forKey: key as NSString) { return cached }
        let generation = purgeGeneration
        let source = cover.source
        let image = await Task.detached(priority: .utility) {
            source.image(forPage: 0, crop: .full, maxPixelDimension: maxPixelDimension)
        }.value
        if let image, generation == purgeGeneration {
            cache.setObject(image, forKey: key as NSString, cost: image.bytesPerRow * image.height)
            keys[key] = cover.cacheKey
        }
        return image
    }

    private static func key(for cover: CoverImage, maxPixelDimension: Int) -> String {
        "\(cover.cacheKey)#\(maxPixelDimension)"
    }

    /// Drops every cached cover in `scope`, and tells every cover view to drop its own copy of one
    /// (`coverThumbnailsPurged`), on screen or not. The same rule decides both (`CoverKey.isKey`).
    func purge(_ scope: CoverKey.Scope) {
        purgeGeneration += 1
        for (key, coverKey) in keys where CoverKey.isKey(coverKey, in: scope) {
            cache.removeObject(forKey: key as NSString)
            keys[key] = nil
        }
        NotificationCenter.default.post(name: .coverThumbnailsPurged, object: nil, userInfo: [Self.purgedScopeKey: scope])
    }

    /// The `userInfo` key of `coverThumbnailsPurged`: the `CoverKey.Scope` dropped.
    static let purgedScopeKey = "scope"
}

extension Notification.Name {
    /// Posted on the main thread when covers are purged, as when their folder is locked or the
    /// vault locks. Memory only; never logged.
    static let coverThumbnailsPurged = Notification.Name("app.orihon.reader.coverThumbnailsPurged")
}
