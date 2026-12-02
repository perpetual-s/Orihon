import OrihonCore
import UIKit

/// Drives a page-curl `UIPageViewController` through one layout of a book.
///
/// The page view controller's order is `SheetSequence`'s screens in every mode, so a
/// right-to-left book reads forward toward lower indices, with `.reverse` turns.
///
/// Double mode uses the mid spine, and its pages are the sequence's halves: one sheet's
/// back is the next screen's left half, and in a right-to-left book the left page turns
/// over to the right.
///
/// Single mode puts the spine on the edge the reading direction binds: the left for
/// left-to-right, the right for right-to-left. Measured in the iOS 27.2 simulator, a
/// right-edge spine mirrors the left-edge one: `.reverse` lifts the current page's free
/// left edge and turns it over to the right, and a drag from the left edge toward the
/// right asks for the page before. With the mirrored order that page is the next one in
/// reading order, which is the required right-to-left behavior. (A `.forward` turn there
/// would instead bring the incoming page back over the spine from the right.)
///
/// The curl only ever follows a finger. Turns the reader asks for in code (taps, quick
/// swipes, the slider) change the pages at once, through `show(spread:)`.
@MainActor
final class PageCurlController: NSObject {
    let layout: SpreadLayout
    let pageViewController: UIPageViewController
    private let sequence: SheetSequence
    private let provider: PageImageProvider

    /// The spread on screen; while a curl runs, the one it started from.
    private(set) var currentSpread: Int
    /// True from the moment a curl takes new pages until its animation ends, landed or not.
    private var isTransitioning = false

    /// Called when the pages change to a new spread.
    var onSettle: ((Int) -> Void)?
    /// Called when the page view controller can take new pages again after a curl, or
    /// after a drag that never became one, so work held back meanwhile can run.
    var onIdle: (() -> Void)?

    /// `layout` must have at least one spread.
    init(layout: SpreadLayout, provider: PageImageProvider, initialSpread: Int) {
        self.layout = layout
        self.sequence = SheetSequence(layout: layout)
        self.provider = provider
        self.currentSpread = min(max(initialSpread, 0), layout.spreads.count - 1)

        let spine = Self.spineLocation(for: layout.options)
        pageViewController = UIPageViewController(
            transitionStyle: .pageCurl,
            navigationOrientation: .horizontal,
            options: [.spineLocation: NSNumber(value: spine.rawValue)]
        )
        super.init()

        pageViewController.isDoubleSided = spine == .mid
        pageViewController.dataSource = self
        pageViewController.delegate = self
        pageViewController.loadViewIfNeeded()
        pageViewController.view.backgroundColor = .black
        // The reader owns taps (edge taps turn pages in the reading direction, the middle
        // toggles the controls); the page view controller's own edge taps would compete.
        for recognizer in pageViewController.gestureRecognizers where recognizer is UITapGestureRecognizer {
            recognizer.isEnabled = false
        }
        for pan in curlPans {
            pan.addTarget(self, action: #selector(curlPanChanged(_:)))
        }
        pageViewController.setViewControllers(viewControllers(forSpread: currentSpread), direction: .forward, animated: false)
    }

    /// Whether new pages may be given to the page view controller now: not while a curl
    /// runs, and not while a finger drags the curl recognizer, which may start one.
    var canChangePages: Bool {
        !isTransitioning && !curlPans.contains { $0.state == .began || $0.state == .changed }
    }

    /// Makes the page curl wait until `recognizer` has failed before it may follow a drag,
    /// so `recognizer` decides which drags curl. The page view controller is its curl pan's
    /// delegate; that is left alone.
    func letCurlBegin(onlyAfterFailureOf recognizer: UIGestureRecognizer) {
        for pan in curlPans {
            pan.require(toFail: recognizer)
        }
    }

    /// Turns the page curl on or off; it is off while the pages are zoomed in and while a
    /// pinch is under way. Turning it off leaves a curl already following a finger to
    /// finish, so the page is never dropped mid-turn.
    func setCurlEnabled(_ isEnabled: Bool) {
        for pan in curlPans where isEnabled || !(pan.state == .began || pan.state == .changed) {
            pan.isEnabled = isEnabled
        }
    }

    /// The slots on screen.
    var visibleSlots: [PageSlotViewController] {
        (pageViewController.viewControllers ?? []).compactMap { $0 as? PageSlotViewController }
    }

    /// Shows a spread at once, without a curl. Ignored unless `canChangePages`, and for a
    /// spread outside the layout.
    func show(spread target: Int) {
        guard canChangePages, target != currentSpread, layout.spreads.indices.contains(target) else { return }
        let direction: UIPageViewController.NavigationDirection =
            position(ofSpread: target) > position(ofSpread: currentSpread) ? .forward : .reverse
        pageViewController.setViewControllers(viewControllers(forSpread: target), direction: direction, animated: false)
        settle(on: target)
    }

    /// Starts decoding the screens a reader is likely to turn to next.
    func prefetchNeighbours() {
        let bounds = pageViewController.view.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }
        let slotSize = layout.options.mode == .double
            ? CGSize(width: bounds.width / 2, height: bounds.height)
            : bounds.size
        let scale = max(pageViewController.traitCollection.displayScale, 1)
        let requests = [currentSpread + 1, currentSpread - 1, currentSpread + 2]
            .filter(layout.spreads.indices.contains)
            .flatMap { Self.slots(of: layout.spreads[$0]) }
            .map { PageRequest(slot: $0, slotSize: slotSize, scale: scale) }
        provider.prefetch(requests)
    }

    private func settle(on spread: Int) {
        let changed = spread != currentSpread
        currentSpread = spread
        prefetchNeighbours()
        if changed { onSettle?(spread) }
    }

    /// The page view controller's own pan recognizer, which drives the curl.
    private var curlPans: [UIPanGestureRecognizer] {
        pageViewController.gestureRecognizers.compactMap { $0 as? UIPanGestureRecognizer }
    }

    /// A drag that ends without having started a curl, such as one past the last page,
    /// gets no delegate call; work held back during it runs now. A drag that did start a
    /// curl is still transitioning here, and `didFinishAnimating` reports its end.
    @objc private func curlPanChanged(_ pan: UIPanGestureRecognizer) {
        guard pan.state == .ended || pan.state == .cancelled, canChangePages else { return }
        onIdle?()
    }

    // MARK: Page order

    private static func spineLocation(for options: SpreadLayoutOptions) -> UIPageViewController.SpineLocation {
        switch (options.mode, options.direction) {
        case (.double, _): .mid
        case (.single, .rightToLeft): .max
        case (.single, .leftToRight): .min
        }
    }

    private var pageControllerPageCount: Int {
        layout.options.mode == .double ? sequence.halfCount : layout.spreads.count
    }

    private func spread(atPage index: Int) -> Int {
        layout.options.mode == .double ? sequence.spread(forHalf: index) ?? 0 : sequence.spread(forScreen: index)
    }

    /// A spread's place in the page view controller's order, which decides the direction
    /// a programmatic turn curls.
    private func position(ofSpread spread: Int) -> Int {
        sequence.screen(forSpread: spread)
    }

    private func viewControllers(forSpread spread: Int) -> [UIViewController] {
        switch layout.options.mode {
        case .double:
            let halves = sequence.halves(forSpread: spread)
            return [page(at: halves.left), page(at: halves.right)].compactMap { $0 }
        case .single:
            return [page(at: sequence.screen(forSpread: spread))].compactMap { $0 }
        }
    }

    private func page(at index: Int) -> PageSlotViewController? {
        guard (0..<pageControllerPageCount).contains(index) else { return nil }
        switch layout.options.mode {
        case .double:
            return PageSlotViewController(
                pageControllerIndex: index,
                slot: sequence.slot(atHalf: index),
                placement: index.isMultiple(of: 2) ? .spineOnRight : .spineOnLeft,
                provider: provider
            )
        case .single:
            return PageSlotViewController(
                pageControllerIndex: index,
                slot: Self.slots(of: layout.spreads[sequence.spread(forScreen: index)]).first,
                placement: .centered,
                provider: provider
            )
        }
    }

    private static func slots(of spread: Spread) -> [PageSlot] {
        switch spread.content {
        case .single(let slot): [slot]
        case .double(let left, let right): [left, right].compactMap { $0 }
        }
    }
}

extension PageCurlController: UIPageViewControllerDataSource {
    func pageViewController(_ pageViewController: UIPageViewController, viewControllerBefore viewController: UIViewController) -> UIViewController? {
        (viewController as? PageSlotViewController).flatMap { page(at: $0.pageControllerIndex - 1) }
    }

    func pageViewController(_ pageViewController: UIPageViewController, viewControllerAfter viewController: UIViewController) -> UIViewController? {
        (viewController as? PageSlotViewController).flatMap { page(at: $0.pageControllerIndex + 1) }
    }
}

extension PageCurlController: UIPageViewControllerDelegate {
    func pageViewController(_ pageViewController: UIPageViewController, willTransitionTo pendingViewControllers: [UIViewController]) {
        isTransitioning = true
    }

    func pageViewController(
        _ pageViewController: UIPageViewController,
        didFinishAnimating finished: Bool,
        previousViewControllers: [UIViewController],
        transitionCompleted completed: Bool
    ) {
        isTransitioning = false
        // The first page shown is the left half in double mode, which names the spread.
        if completed, let first = pageViewController.viewControllers?.first as? PageSlotViewController {
            settle(on: spread(atPage: first.pageControllerIndex))
        }
        onIdle?()
    }
}
