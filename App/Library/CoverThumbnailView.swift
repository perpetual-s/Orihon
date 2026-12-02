import OrihonCore
import SwiftUI

/// A cover image filling its frame, decoded at the frame's pixel size, or at a share of it for a
/// cover mostly hidden. Its shape and edges are `BookCover`'s.
struct CoverThumbnailView: View {
    /// `nil` for a shelf with no book inside.
    let cover: CoverImage?
    /// The share of the frame's pixel size to decode at. A volume behind a shelf's front one
    /// shows only a strip, and decoded whole it would cost as much memory as the cover in front.
    var decodeScale: CGFloat = 1

    @Environment(\.displayScale) private var displayScale
    @State private var image: CGImage?
    /// The cover `image` shows, so a different cover never keeps showing the old one.
    @State private var imageKey: String?
    /// The cover most recently asked for; a decode for any other cover is discarded.
    @State private var requestedKey: String?
    @State private var pixelDimension = 0
    /// Bumped when a purge took this cell's cover, so the cell asks for it again: a purge also
    /// follows a lock that failed, whose covers are still to be shown. A cover that is gone with
    /// its folder or the vault cannot be read again and stays blank.
    @State private var purges = 0

    /// How long a cover must stay on screen before it is decoded. Covers a fast scroll carries
    /// past go by in less, and decoding them would only delay the ones that stop.
    private static let settleDelay = Duration.milliseconds(40)

    var body: some View {
        Rectangle()
            .fill(.raisedBackground)
            .overlay {
                if let shown = shownImage {
                    Image(decorative: shown, scale: 1)
                        .resizable()
                        .scaledToFill()
                } else if cover == nil {
                    Image(systemName: "books.vertical")
                        .font(.title)
                        .foregroundStyle(.secondaryText)
                }
            }
            .clipped()
            .onGeometryChange(for: CGSize.self, of: \.size) { size in
                // Rounded up to a step so small layout changes reuse the cached image.
                let step = 128
                let pixels = Int((max(size.width, size.height) * displayScale * decodeScale).rounded(.up))
                pixelDimension = (pixels + step - 1) / step * step
            }
            .task(id: ThumbnailTaskID(cacheKey: cover?.cacheKey, pixelDimension: pixelDimension, purges: purges)) {
                // A cell can keep its identity while its cover changes, as when a shelf's first
                // book is locked; that book's page must not stay on screen meanwhile.
                let key = cover?.cacheKey
                requestedKey = key
                if imageKey != key {
                    image = nil
                    imageKey = nil
                }
                guard let cover, pixelDimension > 0 else { return }
                if ThumbnailCache.shared.cachedThumbnail(for: cover, maxPixelDimension: pixelDimension) == nil {
                    do { try await Task.sleep(for: Self.settleDelay) } catch { return }
                }
                let decoded = await ThumbnailCache.shared.thumbnail(for: cover, maxPixelDimension: pixelDimension)
                // The decode runs on after this task is cancelled, so a slow, older one must not
                // put its cover back over a newer one.
                guard !Task.isCancelled, requestedKey == key else { return }
                image = decoded
                imageKey = key
            }
            // A cover read from inside a folder now locked, or from the vault now locked, must
            // not stay in memory, even in a cell that is not on screen and so is not redrawn.
            // The cache was purged; this drops the cell's own copy, and a decode still running
            // is discarded when it lands. Drawing straight from the cache instead would blank
            // covers whenever the cache evicts under memory pressure.
            .onReceive(NotificationCenter.default.publisher(for: .coverThumbnailsPurged)) { notification in
                guard let scope = notification.userInfo?[ThumbnailCache.purgedScopeKey] as? CoverKey.Scope,
                      [imageKey, requestedKey].contains(where: { $0.map { CoverKey.isKey($0, in: scope) } ?? false })
                else { return }
                image = nil
                imageKey = nil
                requestedKey = nil
                purges += 1
            }
            .accessibilityHidden(true)
    }

    /// The decoded cover, only while it is still this cell's cover, so a changed or dropped cover
    /// is gone from the very next frame. A cover already in the cache shows at once, before
    /// the task above has run.
    private var shownImage: CGImage? {
        guard let cover else { return nil }
        if imageKey == cover.cacheKey, let image { return image }
        guard pixelDimension > 0 else { return nil }
        return ThumbnailCache.shared.cachedThumbnail(for: cover, maxPixelDimension: pixelDimension)
    }
}

private struct ThumbnailTaskID: Equatable {
    let cacheKey: String?
    let pixelDimension: Int
    let purges: Int
}
