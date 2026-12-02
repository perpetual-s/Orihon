/// Maps a layout's reading order to the left-to-right visual order that
/// `UIPageViewController` navigates.
///
/// `UIPageViewController` always treats its pages as a left-bound book: "after" is the page
/// to the right. In a left-to-right book that is reading order, so screen and spread indices
/// are equal. In a right-to-left book the order is reversed, `screen = screenCount - 1 -
/// spread`, so reading forward moves toward lower screen numbers and the cover is the last
/// screen.
///
/// Double mode uses the mid-spine style, where each half of the screen is its own view
/// controller and one sheet's back is the next screen's left half. For that, the screens
/// are also a linear run of halves, two per screen: half `2 * screen` is the left side and
/// `2 * screen + 1` the right side. A page turn moves one half forward or back.
///
/// Spread and screen arguments outside the book are clamped to the nearest valid index, as
/// `SpreadLayout.spreadIndex(forPage:)` does; an empty book answers 0.
public struct SheetSequence: Sendable {
    private let layout: SpreadLayout

    public init(layout: SpreadLayout) {
        self.layout = layout
    }

    /// The number of screens; equal to `layout.spreads.count`.
    public var screenCount: Int { layout.spreads.count }

    /// The visual position of a spread.
    public func screen(forSpread spreadIndex: Int) -> Int {
        mirrored(clamped(spreadIndex))
    }

    /// The spread at a visual position.
    public func spread(forScreen screen: Int) -> Int {
        mirrored(clamped(screen))
    }

    /// The number of halves: `2 * screenCount` in double mode, 0 in single mode.
    public var halfCount: Int {
        layout.options.mode == .double ? 2 * screenCount : 0
    }

    /// The slot on a half; `nil` for a blank half, a half outside `0..<halfCount`, or any
    /// half in single mode.
    public func slot(atHalf half: Int) -> PageSlot? {
        guard let spreadIndex = spread(forHalf: half) else { return nil }
        switch layout.spreads[spreadIndex].content {
        case .double(let left, let right):
            return half.isMultiple(of: 2) ? left : right
        case .single:
            // Not reached: `spread(forHalf:)` answers only in double mode, whose layouts
            // contain only double spreads.
            return nil
        }
    }

    /// The spread a half belongs to; `nil` for a half outside `0..<halfCount`, which
    /// includes every half in single mode.
    public func spread(forHalf half: Int) -> Int? {
        guard (0..<halfCount).contains(half) else { return nil }
        return spread(forScreen: half / 2)
    }

    /// The halves showing a spread, by screen side. Meaningful in double mode only: in
    /// single mode `halfCount` is 0 and these indices address nothing.
    public func halves(forSpread spreadIndex: Int) -> (left: Int, right: Int) {
        let screen = screen(forSpread: spreadIndex)
        return (left: 2 * screen, right: 2 * screen + 1)
    }

    private func clamped(_ index: Int) -> Int {
        min(max(index, 0), max(screenCount - 1, 0))
    }

    /// Converts a spread index to a screen index or back; the mapping is its own inverse.
    private func mirrored(_ index: Int) -> Int {
        switch layout.options.direction {
        case .leftToRight: index
        case .rightToLeft: screenCount == 0 ? 0 : screenCount - 1 - index
        }
    }
}
