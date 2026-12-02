import CoreGraphics

/// The layout a reader picked for a book. `auto` follows the window shape and the fold.
public enum LayoutPreference: String, Codable, Sendable, CaseIterable {
    case auto
    case single
    case double
}

/// Which mode the reader shows, following "Which mode" in `docs/design.md`.
public enum SpreadModeRule {
    /// How much wider than tall the reader's view must be for automatic double mode. A little
    /// above 1 so a nearly square window does not flip between modes.
    public static let doubleModeMinimumAspect: CGFloat = 1.1

    /// The mode for a reader view of `viewSize`.
    ///
    /// - Parameter hingeIsClosed: Whether the device reports its hinge closed. False on a device
    ///   without a hinge, or when the hinge state is unknown: the window shape decides then.
    /// - Returns: The preferred mode when one is forced. Under `auto`, double when the view is
    ///   at least ``doubleModeMinimumAspect`` times wider than tall and the hinge is not closed;
    ///   single otherwise, including for an empty size.
    public static func mode(viewSize: CGSize, hingeIsClosed: Bool, preference: LayoutPreference) -> SpreadMode {
        switch preference {
        case .single:
            return .single
        case .double:
            return .double
        case .auto:
            guard viewSize.width > 0, viewSize.height > 0 else { return .single }
            // The ratio, not `1.1 * height`: that product rounds above 110 for a height of
            // 100, which would put a window exactly at the threshold on the wrong side.
            let isWide = viewSize.width / viewSize.height >= doubleModeMinimumAspect
            return isWide && !hingeIsClosed ? .double : .single
        }
    }
}
