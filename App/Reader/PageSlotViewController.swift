import OrihonCore
import UIKit

/// One page, half of a page, or a blank half, as one page of `UIPageViewController`.
final class PageSlotViewController: UIViewController {
    /// Where the image sits inside the slot when it does not fill it.
    enum Placement {
        /// The left half of an open book: against the spine on its right.
        case spineOnRight
        /// The right half of an open book: against the spine on its left.
        case spineOnLeft
        case centered
    }

    /// This page's position in the page view controller's own order.
    let pageControllerIndex: Int
    private let slot: PageSlot?
    private let placement: Placement
    private let provider: PageImageProvider

    private let imageView = UIImageView()
    private let failureLabel = UILabel()
    private var request: PageRequest?
    /// The image at the size the slot shows it at fit.
    private var fitPage: DecodedPage?
    /// A larger decode, shown in place of `fitPage` while the pages are zoomed in.
    private var zoomedPage: DecodedPage?
    private var wantsZoomedPage = false

    /// `slot` is `nil` for a blank half.
    init(pageControllerIndex: Int, slot: PageSlot?, placement: Placement, provider: PageImageProvider) {
        self.pageControllerIndex = pageControllerIndex
        self.slot = slot
        self.placement = placement
        self.provider = provider
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        imageView.contentMode = .scaleToFill
        view.addSubview(imageView)

        failureLabel.font = .preferredFont(forTextStyle: .footnote)
        failureLabel.textColor = .secondaryLabel
        failureLabel.textAlignment = .center
        failureLabel.numberOfLines = 0
        failureLabel.isHidden = true
        view.addSubview(failureLabel)

        if let slot {
            imageView.isAccessibilityElement = true
            imageView.accessibilityLabel = String(
                localized: "Page \(slot.pageIndex + 1)",
                comment: "Accessibility label of a page image in the reader. The placeholder is its page number.")
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        failureLabel.frame = view.bounds.insetBy(dx: 16, dy: 16)
        if let slot, view.bounds.width > 0, view.bounds.height > 0 {
            let scale = max(traitCollection.displayScale, 1)
            let newRequest = PageRequest(slot: slot, slotSize: view.bounds.size, scale: scale)
            if newRequest != request {
                request = newRequest
                load(newRequest)
            }
        }
        layoutImage()
    }

    /// Shows a larger decode while the pages are zoomed in, so they stay sharp, or drops
    /// it and goes back to the fit image. The larger image fills the same frame, so the
    /// swap changes only the sharpness.
    func setShowsZoomedImage(_ shows: Bool) {
        guard shows != wantsZoomedPage else { return }
        wantsZoomedPage = shows
        if shows {
            loadZoomedPage()
        } else {
            zoomedPage = nil
            updateImage()
        }
    }

    private func load(_ request: PageRequest) {
        zoomedPage = nil
        loadZoomedPage()
        // A cached image is shown before this page is first drawn, so a turn onto a
        // prefetched page never flashes black.
        if let cached = provider.cachedPage(for: request) {
            show(cached)
            return
        }
        Task { [weak self, provider] in
            let page = await provider.page(for: request)
            // The slot may have been resized while decoding; only its latest request counts.
            guard let self, self.request == request else { return }
            self.show(page)
        }
    }

    private func loadZoomedPage() {
        guard wantsZoomedPage, let request else { return }
        Task { [weak self, provider] in
            let page = await provider.zoomedPage(for: request)
            // Kept only if the pages are still zoomed and the slot has not been resized.
            guard let self, let page, self.wantsZoomedPage, self.request == request else { return }
            self.zoomedPage = page
            self.updateImage()
        }
    }

    private func show(_ page: DecodedPage?) {
        fitPage = page
        if page == nil, let slot {
            failureLabel.text = String(
                localized: "Page \(slot.pageIndex + 1) could not be read.",
                comment: "Reader, in place of a page whose image can't be decoded. The placeholder is its page number.")
        }
        failureLabel.isHidden = page != nil
        updateImage()
    }

    private func updateImage() {
        imageView.image = (zoomedPage ?? fitPage).map { UIImage(cgImage: $0.image) }
        layoutImage()
    }

    private func layoutImage() {
        // Both decodes carry the same page size, so the frame does not move when they swap.
        guard let page = zoomedPage ?? fitPage, let slot else {
            imageView.frame = .zero
            return
        }
        let bounds = view.bounds
        let size = PageFit.shownSize(of: slot.crop, pagePixelSize: page.pagePixelSize, in: bounds.size)
        let x = switch placement {
        case .spineOnRight: bounds.maxX - size.width
        case .spineOnLeft: bounds.minX
        case .centered: bounds.midX - size.width / 2
        }
        imageView.frame = CGRect(x: x, y: bounds.midY - size.height / 2, width: size.width, height: size.height)
    }
}
