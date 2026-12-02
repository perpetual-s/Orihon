import OrihonCore
import UIKit

/// The reader's zoom. It holds the pages in `contentView`, at fit exactly its own size,
/// and zooms them as one sheet, so an open spread zooms across the hinge as a whole.
///
/// At fit it does not scroll, so the reader's drags and the page curl have the pages to
/// themselves exactly as they would without it; only its pinch listens. Zoomed, a drag
/// pans with the usual bounce and glide. Limits and settling follow `ZoomRule`.
final class PageZoomView: UIScrollView {
    /// Holds the pages, unscaled: zooming transforms it, so the pages inside keep their
    /// size and layout and nothing is decoded again for the zoom itself.
    let contentView = UIView()

    /// Called when the pages go from fit to zoomed in, or back; see `isZoomed`.
    var onZoomedChange: (() -> Void)?

    /// Whether the pages are zoomed in, by `ZoomRule.isZoomed(scale:)`.
    private(set) var isZoomed = false
    /// The size the pages were laid out for: this view's size, at fit.
    private var fitSize = CGSize.zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        minimumZoomScale = ZoomRule.fitScale
        maximumZoomScale = ZoomRule.maximumScale
        // Pinching past either limit stretches a little and springs back.
        bouncesZoom = true
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        // The pages are full-bleed: the safe area must not inset them.
        contentInsetAdjustmentBehavior = .never
        // Nothing inside handles touches itself; the reader's and the curl's recognizers
        // see them at once either way, and this keeps it so.
        delaysContentTouches = false
        scrollsToTop = false
        // Not by switching the pan recognizer off: UIKit switched it back on before the
        // first layout (iOS 27.2 simulator).
        isScrollEnabled = false
        addSubview(contentView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Asked as a pinch is about to begin; `false` refuses that pinch. The reader refuses
    /// while a page curl follows a finger or is still landing, so a page is never scaled
    /// mid-turn.
    ///
    /// Asked for each pinch instead of switching the recognizer off and on: a recognizer
    /// switched back on as a touch begins has already missed that touch, so the next pinch
    /// after a refused one did nothing.
    var mayBeginPinch: (() -> Bool)?

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === pinchGestureRecognizer, mayBeginPinch?() == false {
            return false
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // A new size is a new arrangement (a fold, a rotation): it starts at fit.
        if bounds.size != fitSize {
            fitSize = bounds.size
            returnToFit(animated: false)
            contentView.frame = CGRect(origin: .zero, size: fitSize)
            contentSize = fitSize
        }
        centreContent()
    }

    /// Returns the pages to fit. At once, any pinch or drag under way lets go and any
    /// glide stops, so nothing carries the zoom on to what is shown next.
    func returnToFit(animated: Bool) {
        if animated {
            setZoomScale(ZoomRule.fitScale, animated: true)
            return
        }
        let gestures: [UIGestureRecognizer?] = [pinchGestureRecognizer, panGestureRecognizer]
        for recognizer in gestures.compactMap({ $0 }) where recognizer.state == .began || recognizer.state == .changed {
            recognizer.isEnabled = false
            recognizer.isEnabled = true
        }
        setZoomScale(ZoomRule.fitScale, animated: false)
        // Setting the offset without animation also stops a glide.
        setContentOffset(.zero, animated: false)
        updateZoomed()
    }

    /// While a pinch takes the pages below fit, keeps them centred rather than pinned to
    /// the top left corner, as they spring back.
    private func centreContent() {
        let size = contentView.frame.size
        let inset = CGPoint(x: max((bounds.width - size.width) / 2, 0), y: max((bounds.height - size.height) / 2, 0))
        contentView.center = CGPoint(x: size.width / 2 + inset.x, y: size.height / 2 + inset.y)
    }

    private func updateZoomed() {
        let zoomed = ZoomRule.isZoomed(scale: zoomScale)
        guard zoomed != isZoomed else { return }
        isZoomed = zoomed
        isScrollEnabled = zoomed
        onZoomedChange?()
    }
}

extension PageZoomView: UIScrollViewDelegate {
    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        contentView
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        updateZoomed()
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        let settled = ZoomRule.settledScale(afterZoomEndingAt: scale)
        if settled != scale {
            setZoomScale(settled, animated: true)
        }
    }
}
