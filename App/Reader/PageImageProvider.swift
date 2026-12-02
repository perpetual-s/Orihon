import CoreGraphics
import Foundation
import OrihonCore

/// One slot's image at the size a slot of a given pixel size shows it.
struct PageRequest: Hashable, Sendable {
    let slot: PageSlot
    let slotPixelWidth: Int
    let slotPixelHeight: Int

    init(slot: PageSlot, slotSize: CGSize, scale: CGFloat) {
        self.slot = slot
        // Rounded up so a slot never gets an image a pixel short of its size.
        slotPixelWidth = Int((slotSize.width * scale).rounded(.up))
        slotPixelHeight = Int((slotSize.height * scale).rounded(.up))
    }

    var slotPixelSize: CGSize { CGSize(width: slotPixelWidth, height: slotPixelHeight) }
}

/// A decoded slot image and the displayed size of the whole page it was cut from, which
/// is what the slot is laid out by.
struct DecodedPage: Sendable {
    let image: CGImage
    let pagePixelSize: CGSize
}

/// How a slot's part of a page is sized inside the slot.
enum PageFit {
    /// The size the slot's part of the page is drawn at, in the units of `slotSize`.
    ///
    /// A half is measured as exactly half of the page, not by its own pixels: for an odd
    /// pixel width the decoder's halves differ by a column, and measuring them apart would
    /// scale them differently and leave a step where they meet at the spine.
    static func shownSize(of crop: PageCrop, pagePixelSize: CGSize, in slotSize: CGSize) -> CGSize {
        let content = crop == .full
            ? pagePixelSize
            : CGSize(width: pagePixelSize.width / 2, height: pagePixelSize.height)
        guard content.width > 0, content.height > 0 else { return .zero }
        let scale = min(slotSize.width / content.width, slotSize.height / content.height)
        return CGSize(width: content.width * scale, height: content.height * scale)
    }
}

/// Decodes page images off the main thread at the size their slot shows them, and keeps
/// them in memory only, never on disk.
///
/// While the pages are zoomed in, the slots on screen also ask for a larger decode
/// (`zoomedPage(for:)`). Those are never cached: only the slot showing one holds it, and
/// only until the zoom returns to fit or the pages change.
@MainActor
final class PageImageProvider {
    private let source: any PageSource
    private let cache = NSCache<NSString, CachedPage>()
    private var inFlight: [PageRequest: Task<DecodedPage?, Never>] = [:]
    private var zoomedInFlight: [PageRequest: Task<DecodedPage?, Never>] = [:]
    /// Set by `purge()`; decodes still running then are not cached when they finish.
    private var isPurged = false

    init(source: any PageSource) {
        self.source = source
        // Room for the screens on either side of the current one at full-screen size.
        cache.totalCostLimit = 256 * 1024 * 1024
    }

    func cachedPage(for request: PageRequest) -> DecodedPage? {
        cache.object(forKey: Self.key(for: request))?.page
    }

    /// The decoded image, or `nil` when the page cannot be read or decoded.
    func page(for request: PageRequest) async -> DecodedPage? {
        if let cached = cachedPage(for: request) { return cached }
        if let running = inFlight[request] { return await running.value }

        let source = self.source
        let task = Task.detached(priority: .userInitiated) {
            Self.decode(request, from: source, zoomed: false)
        }
        inFlight[request] = task
        let page = await task.value
        inFlight[request] = nil
        if let page, !isPurged {
            // A half shares its whole page's pixel buffer, and a cropped image keeps the
            // parent's row stride, so this cost counts the whole buffer the entry holds.
            let cost = page.image.bytesPerRow * page.image.height
            cache.setObject(CachedPage(page), forKey: Self.key(for: request), cost: cost)
        }
        return page
    }

    /// A larger decode of the request's slot, for showing it zoomed in: as large as
    /// `ZoomRule.zoomedDecodeLongestSide` allows. `nil` when no larger decode would be
    /// sharper than the one shown at fit, when the page cannot be read, and once purged.
    func zoomedPage(for request: PageRequest) async -> DecodedPage? {
        guard !isPurged else { return nil }
        let page: DecodedPage?
        if let running = zoomedInFlight[request] {
            page = await running.value
        } else {
            let source = self.source
            let task = Task.detached(priority: .userInitiated) {
                Self.decode(request, from: source, zoomed: true)
            }
            zoomedInFlight[request] = task
            page = await task.value
            zoomedInFlight[request] = nil
        }
        return isPurged ? nil : page
    }

    func prefetch(_ requests: [PageRequest]) {
        for request in requests where !isPurged && cachedPage(for: request) == nil && inFlight[request] == nil {
            Task { _ = await page(for: request) }
        }
    }

    /// Drops every decoded page for good; used when the pages came from the vault and it
    /// locked. Decodes still running are not cached when they finish, and a zoomed one
    /// is not returned either.
    func purge() {
        isPurged = true
        cache.removeAllObjects()
    }

    /// Decodes the slot's image at the size it is shown at fit or, `zoomed`, at the larger
    /// size `ZoomRule` allows; `nil` for a zoomed decode that would be no larger.
    nonisolated private static func decode(_ request: PageRequest, from source: any PageSource, zoomed: Bool) -> DecodedPage? {
        let pageIndex = request.slot.pageIndex
        guard let pageSize = source.pixelSize(ofPage: pageIndex) else { return nil }
        let shown = PageFit.shownSize(of: request.slot.crop, pagePixelSize: pageSize, in: request.slotPixelSize)
        let fitLongestSide = Int(max(shown.width, shown.height).rounded(.up))
        let longestSide = zoomed
            ? ZoomRule.zoomedDecodeLongestSide(pagePixelSize: pageSize, crop: request.slot.crop, fitLongestSide: fitLongestSide)
            : fitLongestSide
        guard let longestSide, longestSide > 0,
              let image = source.image(forPage: pageIndex, crop: request.slot.crop, maxPixelDimension: longestSide) else {
            return nil
        }
        return DecodedPage(image: image, pagePixelSize: pageSize)
    }

    private static func key(for request: PageRequest) -> NSString {
        "\(request.slot.pageIndex)-\(request.slot.crop.rawValue)-\(request.slotPixelWidth)x\(request.slotPixelHeight)" as NSString
    }
}

/// NSCache stores objects only.
private final class CachedPage {
    let page: DecodedPage

    init(_ page: DecodedPage) {
        self.page = page
    }
}
