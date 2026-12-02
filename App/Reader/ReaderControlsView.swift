import OrihonCore
import UIKit

/// The reader's controls, drawn over the page. Touches outside the controls themselves
/// fall through to the page underneath.
///
/// They sit over black-and-white art, so they stay neutral: white on system glass, no
/// accent colour. They keep to the safe area, which on the iPhone Duo's outer screen
/// includes the camera strip on its right edge; the pages underneath stay full-bleed.
final class ReaderControlsView: UIView {
    var onClose: (() -> Void)?
    /// The page under the slider's thumb while it is dragged.
    var onScrub: ((Int) -> Void)?
    /// The page the slider was released on.
    var onScrubEnd: ((Int) -> Void)?

    /// Spacing shared by every control.
    @MainActor private enum Metrics {
        /// From the safe area's edges to the controls.
        static let margin: CGFloat = 16
        /// Between neighbouring controls.
        static let gap: CGFloat = 12
        static let buttonSize: CGFloat = 48
        /// Inside a panel, between its edge and its content.
        static let panelPadding = NSDirectionalEdgeInsets(top: 8, leading: 20, bottom: 8, trailing: 20)
        static let bottomPanelCornerRadius: UICornerRadius = 24
    }

    private let closeButton = UIButton(configuration: .glass())
    private let menuButton = UIButton(configuration: .glass())
    private let titlePanel = UIVisualEffectView(effect: UIGlassEffect())
    private let titleLabel = UILabel()
    private let pageLabel = UILabel()
    private let bottomPanel = UIVisualEffectView(effect: UIGlassEffect())
    private let slider = UISlider()
    #if DEBUG
    /// Hinge, mode and sizes, for checking the fold handling. Debug builds only, shown by
    /// a long press on the page counter.
    private let diagnosticsLabel = UILabel()
    #endif

    override init(frame: CGRect) {
        super.init(frame: frame)
        overrideUserInterfaceStyle = .dark
        tintColor = .white
        configureButtons()
        configureTitlePanel()
        configureBottomPanel()
        layOut()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }

    /// The menu is rebuilt each time it opens, so it always shows the current settings.
    func setMenuProvider(_ provider: @escaping () -> [UIMenuElement]) {
        menuButton.menu = UIMenu(children: [
            UIDeferredMenuElement.uncached { completion in completion(provider()) },
        ])
    }

    func setTitle(_ title: String) {
        titleLabel.text = title
    }

    /// The page counter, and the sentence VoiceOver reads for it and for the slider's value.
    func setPageText(_ text: String, spoken: String) {
        pageLabel.text = text
        pageLabel.accessibilityLabel = spoken
        slider.accessibilityValue = spoken
    }

    #if DEBUG
    func setDiagnostics(_ text: String) {
        // Called on every layout pass of the reader; an unchanged text must not
        // invalidate layout again.
        guard diagnosticsLabel.text != text else { return }
        diagnosticsLabel.text = text
    }
    #endif

    /// Places the slider on `page`, mirrored in a right-to-left book so it fills in the
    /// reading direction.
    func setSlider(page: Int, pageCount: Int, direction: ReadingDirection) {
        // A mirror transform, because UISlider does not redraw when its semantic content
        // attribute changes after it has been laid out.
        slider.transform = direction == .rightToLeft ? CGAffineTransform(scaleX: -1, y: 1) : .identity
        slider.minimumValue = 0
        slider.maximumValue = Float(max(pageCount - 1, 0))
        slider.isEnabled = pageCount > 1
        if !slider.isTracking {
            slider.value = Float(page)
        }
    }

    private func configureButtons() {
        let buttons = [
            (closeButton, "xmark", String(localized: "Close", comment: "Accessibility label of the reader's button that closes the book.")),
            (menuButton, "ellipsis", String(localized: "Reading Options", comment: "Accessibility label of the reader's ··· button: direction, spreads and layout.")),
        ]
        for (button, symbol, label) in buttons {
            button.configuration?.image = UIImage(systemName: symbol)
            button.configuration?.baseForegroundColor = .white
            button.accessibilityLabel = label
        }
        closeButton.addAction(UIAction { [weak self] _ in self?.onClose?() }, for: .primaryActionTriggered)
        menuButton.showsMenuAsPrimaryAction = true
    }

    private func configureTitlePanel() {
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .label
        titleLabel.textAlignment = .center
        titleLabel.lineBreakMode = .byTruncatingMiddle
        // Digits of equal width, so the counter does not shift as the pages change. The
        // base size is the default text size's; the metrics scale it to the reader's.
        let defaultSize = UITraitCollection(preferredContentSizeCategory: .large)
        let baseSize = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: defaultSize).pointSize
        pageLabel.font = UIFontMetrics(forTextStyle: .subheadline).scaledFont(
            for: .monospacedDigitSystemFont(ofSize: baseSize, weight: .regular)
        )
        pageLabel.adjustsFontForContentSizeCategory = true
        pageLabel.textColor = .secondaryLabel
        pageLabel.textAlignment = .center

        let stack = UIStackView(arrangedSubviews: [titleLabel, pageLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 2
        titlePanel.cornerConfiguration = .capsule()
        titlePanel.contentView.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        pin(stack, inside: titlePanel.contentView, padding: Metrics.panelPadding)

        #if DEBUG
        titlePanel.addGestureRecognizer(
            UILongPressGestureRecognizer(target: self, action: #selector(toggleDiagnostics(_:)))
        )
        #endif
    }

    private func configureBottomPanel() {
        slider.accessibilityLabel = String(localized: "Page", comment: "Accessibility label of the reader's page slider.")
        slider.minimumTrackTintColor = .white
        slider.maximumTrackTintColor = UIColor(white: 1, alpha: 0.25)
        slider.addAction(UIAction { [weak self] _ in
            // The slider also reports a change after the touch ends, which would replace
            // the settled page text with a preview.
            guard let self, self.slider.isTracking else { return }
            self.onScrub?(Int(self.slider.value.rounded()))
        }, for: .valueChanged)
        slider.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.onScrubEnd?(Int(self.slider.value.rounded()))
        }, for: [.touchUpInside, .touchUpOutside, .touchCancel])

        let stack = UIStackView(arrangedSubviews: [slider])
        stack.axis = .vertical
        stack.spacing = Metrics.gap
        #if DEBUG
        diagnosticsLabel.font = .monospacedSystemFont(
            ofSize: UIFont.preferredFont(forTextStyle: .caption2).pointSize, weight: .regular
        )
        diagnosticsLabel.textColor = .secondaryLabel
        diagnosticsLabel.numberOfLines = 0
        diagnosticsLabel.isHidden = true
        stack.addArrangedSubview(diagnosticsLabel)
        #endif

        bottomPanel.cornerConfiguration = .uniformCorners(radius: Metrics.bottomPanelCornerRadius)
        bottomPanel.contentView.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        pin(stack, inside: bottomPanel.contentView, padding: Metrics.panelPadding)
    }

    #if DEBUG
    @objc private func toggleDiagnostics(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else { return }
        diagnosticsLabel.isHidden.toggle()
    }
    #endif

    private func pin(_ content: UIView, inside container: UIView, padding: NSDirectionalEdgeInsets) {
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: padding.leading),
            content.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -padding.trailing),
            content.topAnchor.constraint(equalTo: container.topAnchor, constant: padding.top),
            content.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -padding.bottom),
        ])
    }

    private func layOut() {
        let safe = safeAreaLayoutGuide
        for view in [closeButton, menuButton, titlePanel, bottomPanel] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            closeButton.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: Metrics.margin),
            closeButton.topAnchor.constraint(equalTo: safe.topAnchor, constant: Metrics.margin),
            closeButton.widthAnchor.constraint(equalToConstant: Metrics.buttonSize),
            closeButton.heightAnchor.constraint(equalToConstant: Metrics.buttonSize),

            menuButton.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -Metrics.margin),
            menuButton.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            menuButton.widthAnchor.constraint(equalToConstant: Metrics.buttonSize),
            menuButton.heightAnchor.constraint(equalToConstant: Metrics.buttonSize),

            titlePanel.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            titlePanel.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            titlePanel.leadingAnchor.constraint(greaterThanOrEqualTo: closeButton.trailingAnchor, constant: Metrics.gap),
            titlePanel.trailingAnchor.constraint(lessThanOrEqualTo: menuButton.leadingAnchor, constant: -Metrics.gap),

            bottomPanel.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: Metrics.margin),
            bottomPanel.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -Metrics.margin),
            bottomPanel.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -Metrics.margin),
        ])
    }
}
