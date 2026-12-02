import CoreGraphics

/// What a double tap in the reader's middle zone does.
public enum ReaderDoubleTapAction: Equatable, Sendable {
    /// Zoom in until `rect` fills the reader. `rect` is in the pages' coordinates at fit,
    /// where the pages fill the reader exactly.
    case zoom(to: CGRect)
    /// Return to fit.
    case fit
}

/// How the reader zooms, following "Zoom" in `docs/design.md`.
///
/// Scales are relative to fit, the layout the reader shows unzoomed: 1 is fit, 2 shows
/// everything twice as large. In double mode the whole spread zooms as one sheet.
public enum ZoomRule {
    public static let fitScale: CGFloat = 1
    public static let maximumScale: CGFloat = 4
    /// The scale a double tap zooms to.
    public static let doubleTapScale: CGFloat = 2.5

    /// A zoom that comes to rest below this scale settles back at fit. So little zoom
    /// does not help reading, and while zoomed a drag pans instead of turning the page,
    /// so a pinch that barely moved would otherwise leave the reader in a mode that
    /// looks like fit but does not turn.
    public static let settlesToFitBelow: CGFloat = 1.1

    /// The most pixels a zoomed decode may hold, counting the whole decoded page: a half
    /// of a wide page shares its page's buffer. At 4 bytes a pixel that is 48 MB, so the
    /// two pages of a spread add at most 96 MB beside the reader's 256 MB page cache.
    /// It leaves pages up to a 400 dpi scan of a B5 page (about 2870 x 4050) at full
    /// resolution. Larger scans are decoded smaller: on the iPhone Duo's screens, where a
    /// page at fit is about 2000 pixels tall, a single page still gets about twice the fit
    /// decode's resolution and each half of a wide page about one and a half times, since
    /// the limit counts the whole page.
    public static let zoomedDecodePixelLimit = 12_000_000

    /// Scales this close to fit count as fit; a zoom gesture passes through them on its
    /// way out and in.
    private static let fitTolerance: CGFloat = 0.01

    /// Whether the pages are zoomed in: drags pan instead of turning, and the page curl
    /// is off.
    public static func isZoomed(scale: CGFloat) -> Bool {
        scale > fitScale + fitTolerance
    }

    /// The scale a zoom settles at once the fingers lift at `scale`: fit below
    /// ``settlesToFitBelow``, otherwise `scale` kept within ``maximumScale``.
    public static func settledScale(afterZoomEndingAt scale: CGFloat) -> CGFloat {
        scale < settlesToFitBelow ? fitScale : min(scale, maximumScale)
    }

    /// Whether a double tap at `x`, a fraction of the reader's width, zooms: in the middle
    /// zone, where a single tap shows or hides the controls and so may wait to see whether
    /// a second tap follows. A tap in either turn zone turns the page at once and never
    /// waits.
    public static func doubleTapZooms(atFraction x: CGFloat) -> Bool {
        // The middle zone is the same in both reading directions.
        PageTurnRule.tapAction(atFraction: x, direction: .rightToLeft) == .toggleControls
    }

    /// What a double tap does at `point`, in the pages' coordinates at fit, on pages of
    /// `fitSize` shown at `currentScale`.
    ///
    /// Zoomed in, it returns to fit. At fit, it zooms to ``doubleTapScale`` centred on
    /// `point`, moved only as far as needed to keep the zoomed view inside the pages.
    public static func doubleTapAction(at point: CGPoint, fitSize: CGSize, currentScale: CGFloat) -> ReaderDoubleTapAction {
        if isZoomed(scale: currentScale) {
            return .fit
        }
        let size = CGSize(width: fitSize.width / doubleTapScale, height: fitSize.height / doubleTapScale)
        let x = min(max(point.x - size.width / 2, 0), fitSize.width - size.width)
        let y = min(max(point.y - size.height / 2, 0), fitSize.height - size.height)
        return .zoom(to: CGRect(x: x, y: y, width: size.width, height: size.height))
    }

    /// The longest side, in pixels, to decode a slot's part of a page at while the pages
    /// are zoomed, as `PageImageDecoder.decode(_:crop:maxPixelDimension:)` takes it; `nil`
    /// when no larger decode would be sharper than the one shown at fit.
    ///
    /// The result is the smallest of: what ``maximumScale`` shows of the fit decode, the
    /// part's own size in the file (a decode is never upscaled), and the size at which
    /// the whole decoded page holds ``zoomedDecodePixelLimit`` pixels.
    ///
    /// - Parameters:
    ///   - pagePixelSize: The whole page's displayed size in pixels.
    ///   - crop: The part of the page the slot shows.
    ///   - fitLongestSide: The longest side the part is decoded at for fit.
    public static func zoomedDecodeLongestSide(pagePixelSize: CGSize, crop: PageCrop, fitLongestSide: Int) -> Int? {
        let width = Double(pagePixelSize.width), height = Double(pagePixelSize.height)
        guard width > 0, height > 0, fitLongestSide > 0 else { return nil }
        // A half of an odd width: the decoder's right half is the wider by a column.
        let partWidth = crop == .full ? width : (width / 2).rounded(.up)
        let sideInFile = max(partWidth, height)
        // A decode at this fraction of the file's size holds the limit's pixels in all.
        let limitFraction = min(1, (Double(zoomedDecodePixelLimit) / (width * height)).squareRoot())
        let side = min(Double(fitLongestSide) * Double(maximumScale), sideInFile * limitFraction).rounded(.down)
        return side > Double(fitLongestSide) ? Int(side) : nil
    }
}
