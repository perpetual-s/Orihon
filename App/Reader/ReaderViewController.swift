import OrihonCore
import UIKit

/// Shows one book with page curl, one page or a two-page spread per screen depending on
/// the window shape, the fold and the user's choice.
///
/// It depends only on a `ReaderBook`: a page source, a title and a stable ID. What follows the
/// book is the caller's: it is told when the last screen shows and when a forward turn is asked
/// there.
final class ReaderViewController: UIViewController {
    private let book: ReaderBook
    private let store: BookSettingsStore
    private let onClose: () -> Void
    private let onShowsLastScreen: () -> Void
    private let onAsksPastLastScreen: () -> Void
    private let provider: PageImageProvider
    private var settings: BookSettings
    /// The first page of the current screen: the place kept across every relayout.
    private var currentPage: Int

    private lazy var foldObserver = FoldObserver { [weak self] _ in self?.arrangeIfNeeded() }
    /// `nil` until measured off the main thread; the layout depends on it.
    private var widePages: Set<Int>?
    private var pageController: PageCurlController?
    /// The page area's size when the pages were last arranged or prefetched for.
    private var arrangedSize = CGSize.zero
    /// Turns and slider jumps not yet made because the page curl could not take new pages.
    private var pendingTurns = PendingPageTurns()
    /// Set once the vault locked under a locked book; nothing is shown again.
    private var isDiscarded = false

    /// Decides, as each drag is recognized, whether it curls or turns at once. The page
    /// curl waits for it to fail, so it fails for exactly the drags that should curl.
    private let dragRecognizer = UIPanGestureRecognizer()
    /// Where the drag being recognized touched down, as a fraction of the page area's width.
    private var dragStartFraction: CGFloat = 0.5
    /// What the recognized drag does; set when it begins.
    private var dragAction = ReaderDragAction.ignore

    /// Taps in the turn zones, which turn at once and never wait for a second tap.
    private let turnTapRecognizer = UITapGestureRecognizer()
    /// Single taps in the middle zone, which show or hide the controls once a double tap
    /// has been ruled out.
    private let controlsTapRecognizer = UITapGestureRecognizer()
    /// Double taps in the middle zone, which zoom in or back to fit.
    private let zoomTapRecognizer = UITapGestureRecognizer()
    /// Hands a touch to the pinch once a second finger lands.
    private let fingerCounter = FingerCountRecognizer()
    /// True from the moment a second finger lands until every finger has lifted.
    private var isMultiFingerTouch = false

    /// The page area: the reader's recognizers live here, and its coordinates are the
    /// screen's whatever the zoom.
    private let pageContainer = UIView()
    /// Zooms the pages, which it holds in its `contentView`.
    private let zoomView = PageZoomView()
    private let controls = ReaderControlsView()
    private let messageLabel = UILabel()
    private let spinner = UIActivityIndicatorView(style: .large)
    private var areControlsShown = false

    init(
        book: ReaderBook, store: BookSettingsStore, onClose: @escaping () -> Void,
        onShowsLastScreen: @escaping () -> Void, onAsksPastLastScreen: @escaping () -> Void
    ) {
        self.book = book
        self.store = store
        self.onClose = onClose
        self.onShowsLastScreen = onShowsLastScreen
        self.onAsksPastLastScreen = onAsksPastLastScreen
        self.provider = PageImageProvider(source: book.source)
        let settings = store.settings(forBookID: book.id)
        self.settings = settings
        self.currentPage = settings.lastPage
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        // A dark surface in every colour theme, so its messages (no pages, a page that could not
        // be read) are drawn for black even when a light theme forces the window light.
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = .black
        configureSubviews()
        foldObserver.attach(to: view)
        if book.isLocked {
            NotificationCenter.default.addObserver(self, selector: #selector(vaultDidLock), name: .vaultDidLock, object: nil)
        }
        measureWidePages()
    }

    /// The vault locked: decrypted pages must not outlive the session, even for the moment
    /// before this reader is dismissed.
    @objc private func vaultDidLock() {
        // Back to fit first, so the slots on screen let go of their larger decodes.
        zoomView.returnToFit(animated: false)
        provider.purge()
        if let old = pageController?.pageViewController {
            old.willMove(toParent: nil)
            old.view.removeFromSuperview()
            old.removeFromParent()
        }
        pageController = nil
        isDiscarded = true
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // A new size returns the zoom to fit and lays the pages out for it before they
        // are arranged.
        zoomView.layoutIfNeeded()
        arrangeIfNeeded()
    }

    // MARK: Setup

    private func configureSubviews() {
        // Pages use the whole screen; only the controls keep to the safe area.
        pageContainer.frame = view.bounds
        pageContainer.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(pageContainer)
        zoomView.frame = pageContainer.bounds
        zoomView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        zoomView.onZoomedChange = { [weak self] in self?.zoomedChanged() }
        zoomView.mayBeginPinch = { [weak self] in self?.pageController?.canChangePages ?? false }
        pageContainer.addSubview(zoomView)

        turnTapRecognizer.addTarget(self, action: #selector(handleTap(_:)))
        controlsTapRecognizer.addTarget(self, action: #selector(handleTap(_:)))
        zoomTapRecognizer.addTarget(self, action: #selector(handleZoomTap(_:)))
        zoomTapRecognizer.numberOfTapsRequired = 2
        controlsTapRecognizer.require(toFail: zoomTapRecognizer)
        dragRecognizer.addTarget(self, action: #selector(handleDrag(_:)))
        dragRecognizer.maximumNumberOfTouches = 1
        for recognizer in [turnTapRecognizer, controlsTapRecognizer, zoomTapRecognizer, dragRecognizer] {
            recognizer.delegate = self
            pageContainer.addGestureRecognizer(recognizer)
        }
        fingerCounter.onChange = { [weak self] count in self?.fingerCountChanged(to: count) }
        pageContainer.addGestureRecognizer(fingerCounter)

        messageLabel.textColor = .secondaryLabel
        messageLabel.font = .preferredFont(forTextStyle: .body)
        messageLabel.textAlignment = .center
        messageLabel.numberOfLines = 0
        messageLabel.isHidden = true
        spinner.color = .white
        spinner.startAnimating()
        for subview in [messageLabel, spinner] as [UIView] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }

        controls.frame = view.bounds
        controls.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        controls.alpha = 0
        controls.isHidden = true
        controls.setTitle(book.title)
        controls.onClose = { [weak self] in self?.onClose() }
        controls.onScrub = { [weak self] page in self?.showPageText(forPages: [page]) }
        controls.onScrubEnd = { [weak self] page in self?.jump(toPage: page) }
        controls.setMenuProvider { [weak self] in
            guard let self else { return [] }
            return ReaderMenu.elements(for: self.settings) { [weak self] edit in self?.changeSettings(edit) }
        }
        view.addSubview(controls)

        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            messageLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            messageLabel.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 32),
            messageLabel.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -32),
        ])
    }

    /// Wide pages decide the layout, and measuring them reads every page's header.
    private func measureWidePages() {
        let source = book.source
        Task { [weak self] in
            let widePages = await Task.detached(priority: .userInitiated) { source.widePages() }.value
            guard let self else { return }
            self.widePages = widePages
            self.spinner.stopAnimating()
            if source.pageCount == 0 {
                self.messageLabel.text = String(localized: "This book has no pages.", comment: "Reader, in place of pages.")
                self.messageLabel.isHidden = false
            }
            self.arrangeIfNeeded()
        }
    }

    // MARK: Arrangement

    /// The layout the reader should show now, or `nil` before it can be known.
    private func wantedOptions() -> SpreadLayoutOptions? {
        let size = pageContainer.bounds.size
        guard !isDiscarded, widePages != nil, book.source.pageCount > 0, size.width > 0, size.height > 0 else { return nil }
        let mode = SpreadModeRule.mode(
            viewSize: size, hingeIsClosed: foldObserver.state.status == .closed, preference: settings.layout)
        return SpreadLayoutOptions(mode: mode, direction: settings.direction, coverStandsAlone: settings.coverStandsAlone)
    }

    /// Rebuilds the pages when the mode or a layout option changed, keeping the current
    /// page on screen, then makes any turns held back. Waits while the page curl cannot
    /// take new pages; it is called again when it can.
    private func arrangeIfNeeded() {
        updateDiagnostics()
        guard let options = wantedOptions(), let widePages else { return }
        if let pageController {
            guard pageController.canChangePages else { return }
            if pageController.layout.options == options {
                // Same layout at a new size: the visible pages redecode themselves, and
                // the neighbours are decoded again for the new slot size.
                if arrangedSize != pageContainer.bounds.size {
                    arrangedSize = pageContainer.bounds.size
                    pageController.prefetchNeighbours()
                }
                applyPendingTurns()
                return
            }
        }
        let layout = SpreadLayout(pageCount: book.source.pageCount, widePages: widePages, options: options)
        install(PageCurlController(layout: layout, provider: provider, initialSpread: layout.spreadIndex(forPage: currentPage)))
        applyPendingTurns()
    }

    private func install(_ controller: PageCurlController) {
        zoomView.returnToFit(animated: false)
        if let old = pageController?.pageViewController {
            old.willMove(toParent: nil)
            old.view.removeFromSuperview()
            old.removeFromParent()
        }
        let pageViewController = controller.pageViewController
        addChild(pageViewController)
        pageViewController.view.frame = zoomView.contentView.bounds
        pageViewController.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        zoomView.contentView.addSubview(pageViewController.view)
        pageViewController.didMove(toParent: self)

        controller.onSettle = { [weak self] spread in self?.didSettle(on: spread) }
        controller.onIdle = { [weak self] in self?.arrangeIfNeeded() }
        controller.letCurlBegin(onlyAfterFailureOf: dragRecognizer)
        pageController = controller
        updateDragTurning()
        pageViewController.view.layoutIfNeeded()
        arrangedSize = pageContainer.bounds.size
        controller.prefetchNeighbours()
        updateControls()
        if isOnLastScreen { onShowsLastScreen() }
    }

    private func didSettle(on spread: Int) {
        // Zoom never carries over to other pages. Turns made at once return to fit before
        // the pages change, and a curl runs only at fit; this keeps that true whatever
        // changed the pages.
        zoomView.returnToFit(animated: false)
        guard let layout = pageController?.layout else { return }
        currentPage = layout.spreads[spread].firstPageIndex
        settings.lastPage = currentPage
        store.save(settings, forBookID: book.id)
        updateControls()
        if isOnLastScreen { onShowsLastScreen() }
    }

    private var isOnLastScreen: Bool {
        pageController.map { $0.currentSpread == $0.layout.spreads.count - 1 } ?? false
    }

    private func changeSettings(_ edit: (inout BookSettings) -> Void) {
        zoomView.returnToFit(animated: false)
        edit(&settings)
        store.save(settings, forBookID: book.id)
        arrangeIfNeeded()
        updateControls()
    }

    // MARK: Input

    // Which touches curl and which turn at once is `PageTurnRule`'s decision.

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        let width = pageContainer.bounds.width
        guard width > 0 else { return }
        let fraction = recognizer.location(in: pageContainer).x / width
        switch PageTurnRule.tapAction(atFraction: fraction, direction: settings.direction) {
        case .turn(let readingForward): turn(readingForward: readingForward)
        case .toggleControls: setControlsShown(!areControlsShown)
        }
    }

    /// Runs only for drags `PageTurnRule` does not hand to the curl.
    @objc private func handleDrag(_ recognizer: UIPanGestureRecognizer) {
        guard recognizer.state == .began, case .turn(let readingForward) = dragAction else { return }
        turn(readingForward: readingForward)
    }

    /// Turns one screen at once, or as soon as the page curl can take new pages. Ignored
    /// before the book is shown.
    private func turn(readingForward: Bool) {
        guard pageController != nil else { return }
        pendingTurns.addTurn(readingForward: readingForward)
        applyPendingTurns()
    }

    private func jump(toPage page: Int) {
        pendingTurns.addJump(toPage: page)
        applyPendingTurns()
        updateControls()
    }

    /// Makes the held-back turns and jumps as one change of pages, so the page view
    /// controller is never given new pages while a curl runs. A forward turn asked on the
    /// last screen, which has nowhere to go, is passed on (`onAsksPastLastScreen`).
    private func applyPendingTurns() {
        guard !pendingTurns.isEmpty, let pageController, pageController.canChangePages else { return }
        let target = pendingTurns.targetSpread(from: pageController.currentSpread, in: pageController.layout)
        let asksPastLastScreen = pendingTurns.asksPastLastSpread(from: pageController.currentSpread, in: pageController.layout)
        pendingTurns = PendingPageTurns()
        if target != pageController.currentSpread {
            zoomView.returnToFit(animated: false)
        }
        pageController.show(spread: target)
        if asksPastLastScreen { onAsksPastLastScreen() }
    }

    // MARK: Zoom

    /// A double tap in the middle zone zooms in on the tapped point, or back to fit.
    /// Ignored while a curl is landing, as a pinch is.
    @objc private func handleZoomTap(_ recognizer: UITapGestureRecognizer) {
        guard let pageController, pageController.canChangePages else { return }
        let content = zoomView.contentView
        let action = ZoomRule.doubleTapAction(
            at: recognizer.location(in: content), fitSize: content.bounds.size, currentScale: zoomView.zoomScale)
        switch action {
        case .zoom(let rect): zoomView.zoom(to: rect, animated: true)
        case .fit: zoomView.returnToFit(animated: true)
        }
    }

    /// Zoomed in, the slots on screen show a sharper decode and drags pan; back at fit,
    /// they drop it and drags turn pages again.
    private func zoomedChanged() {
        updateDragTurning()
        for slot in pageController?.visibleSlots ?? [] {
            slot.setShowsZoomedImage(zoomView.isZoomed)
        }
    }

    /// A second finger makes the touch a pinch: the drag turn and the curl stand aside
    /// until every finger has lifted, so the first finger cannot start a turn the pinch
    /// would then fight. A curl already following the first finger is left to finish
    /// (`setCurlEnabled`), and a turn the first finger already made stands.
    ///
    /// The pinch itself is refused while a curl follows a finger or is landing
    /// (`PageZoomView.mayBeginPinch`), so a page is never scaled mid-turn.
    private func fingerCountChanged(to count: Int) {
        let isMultiFinger = count > 1 || (count > 0 && isMultiFingerTouch)
        guard isMultiFinger != isMultiFingerTouch else { return }
        isMultiFingerTouch = isMultiFinger
        updateDragTurning()
    }

    /// The page turn by drag and the curl are on only at fit, with one finger down.
    private func updateDragTurning() {
        let isEnabled = !zoomView.isZoomed && !isMultiFingerTouch
        // The curl goes first: it waits for the drag recognizer to fail, and switching
        // that off counts as failing.
        pageController?.setCurlEnabled(isEnabled)
        dragRecognizer.isEnabled = isEnabled
    }

    // MARK: Controls

    private func setControlsShown(_ isShown: Bool) {
        areControlsShown = isShown
        if isShown {
            controls.isHidden = false
            updateControls()
        }
        UIView.animate(withDuration: 0.2) {
            self.controls.alpha = isShown ? 1 : 0
        } completion: { _ in
            if !self.areControlsShown { self.controls.isHidden = true }
        }
    }

    private func updateControls() {
        let pageCount = book.source.pageCount
        if let pageController {
            showPageText(forPages: pageController.layout.spreads[pageController.currentSpread].pageIndices)
        }
        controls.setSlider(page: currentPage, pageCount: pageCount, direction: settings.direction)
        updateDiagnostics()
    }

    private func showPageText(forPages pages: [Int]) {
        guard let first = pages.first.map({ $0 + 1 }), let last = pages.last.map({ $0 + 1 }) else { return }
        let pageCount = book.source.pageCount
        // Numbers in the reader's own format, and a sentence for VoiceOver, which would read the
        // counter's dash and slash out as symbols.
        if first == last {
            controls.setPageText(
                String(localized: "\(first) / \(pageCount)", comment: "Reader's page counter: the page shown, then how many pages the book has."),
                spoken: String(
                    localized: "Page \(first) of \(pageCount)",
                    comment: "VoiceOver reading of the reader's page counter. The first placeholder is the page shown, the second how many pages the book has."))
        } else {
            controls.setPageText(
                String(
                    localized: "\(first)–\(last) / \(pageCount)",
                    comment: "Reader's page counter for two pages side by side: the first and last page shown, then how many pages the book has."),
                spoken: String(
                    localized: "Pages \(first) and \(last) of \(pageCount)",
                    comment: "VoiceOver reading of the page counter for two pages side by side: the two pages shown, then how many pages the book has."))
        }
    }

    /// The hinge, mode and size readout; debug builds only.
    private func updateDiagnostics() {
        #if DEBUG
        let fold = foldObserver.state
        let angle = fold.angleDegrees.map { String(format: "%.0f°", $0) } ?? "no angle"
        let mode = pageController.map { $0.layout.options.mode.rawValue } ?? "none"
        let size = pageContainer.bounds.size
        let safe = view.safeAreaInsets
        controls.setDiagnostics(
            "hinge \(fold.status) \(angle) · mode \(mode) (\(settings.layout.rawValue)) · "
                + "view \(Int(size.width))×\(Int(size.height)) · "
                + "safe area T\(Int(safe.top)) L\(Int(safe.left)) B\(Int(safe.bottom)) R\(Int(safe.right))"
        )
        #endif
    }
}

extension ReaderViewController: UIGestureRecognizerDelegate {
    /// Gives each tap recognizer the taps of its zone, by where the finger lands: only
    /// middle-zone taps can be double taps, so only they wait for one.
    ///
    /// Records where a drag touches down: by the time it is recognized the finger has
    /// moved on, and its translation then still reads zero (measured in the iOS 27.2
    /// simulator).
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        let width = pageContainer.bounds.width
        let fraction = width > 0 ? touch.location(in: pageContainer).x / width : 0.5
        switch gestureRecognizer {
        case turnTapRecognizer:
            return !ZoomRule.doubleTapZooms(atFraction: fraction)
        case controlsTapRecognizer, zoomTapRecognizer:
            return ZoomRule.doubleTapZooms(atFraction: fraction)
        case dragRecognizer:
            if dragRecognizer.numberOfTouches == 0 {
                dragStartFraction = fraction
            }
            return true
        default:
            return true
        }
    }

    /// Failing here lets the page curl take the drag. On the last screen a drag that would
    /// curl forward has no page to curl to, and turns forward at once instead.
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === dragRecognizer else { return true }
        guard let mode = pageController?.layout.options.mode else { return false }
        let velocity = dragRecognizer.velocity(in: pageContainer)
        dragAction = PageTurnRule.dragAction(
            startingAtFraction: dragStartFraction,
            velocity: CGVector(dx: velocity.x, dy: velocity.y),
            direction: settings.direction,
            mode: mode,
            isOnLastScreen: isOnLastScreen
        )
        return dragAction != .curl
    }
}
