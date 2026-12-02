import CoreGraphics

/// What a tap on the reader's pages does.
public enum ReaderTapAction: Equatable, Sendable {
    /// Turn one screen at once, without the page curl.
    case turn(readingForward: Bool)
    /// Show or hide the reader's controls.
    case toggleControls
}

/// What a drag on the reader's pages does, decided once, when the drag is recognized.
public enum ReaderDragAction: Equatable, Sendable {
    /// Hand the drag to the page curl, which follows the finger.
    case curl
    /// Turn one screen at once, without the page curl.
    case turn(readingForward: Bool)
    /// Nothing: a quick, mostly vertical flick is not a page turn.
    case ignore
}

/// How touches on the reader's pages turn them, following "Page turn" in `docs/design.md`.
///
/// The page curl plays only when the reader takes hold of a page the way they would hold
/// paper: a drag that starts at a page's outer edge or corner, or a slow drag anywhere.
/// Taps and quick swipes turn at once. A drag from the edge curls however fast it is,
/// because grabbing the edge is itself the request for the curl.
///
/// Positions are fractions of the reader's width, 0 at its left edge and 1 at its right.
public enum PageTurnRule {
    /// The share of the reader's width, on each side, where a tap turns a page. A tap
    /// between the two zones shows or hides the controls.
    public static let tapTurnZone: CGFloat = 0.3

    /// How far in from a page's outer edge a drag still takes the page by its edge or
    /// corner, as a fraction of one page's width. Corners lie inside these strips, so they
    /// need no rule of their own.
    ///
    /// Measured against the page rather than the reader so the strip feels the same in both
    /// postures: a page is the whole reader in single mode and half of it in double mode,
    /// which makes the strip about 84 points on the iPhone Duo's outer screen (466 wide)
    /// and 86 on its inner one (951 wide). In double mode the outer edges are the reader's
    /// left and right edges; the spine is not an outer edge.
    public static let edgeGrip: CGFloat = 0.18

    /// The horizontal speed, in points per second when a drag is recognized, below which
    /// the reader is taking their time over the turn and the curl follows the finger.
    /// A drag is recognized after about 10 points of movement, so this is the speed of the
    /// drag's first moment. Set before testing on a device; tune it there.
    public static let slowDragSpeed: CGFloat = 350

    /// The action for a tap at `x`, a fraction of the reader's width.
    ///
    /// The left zone reads forward in a right-to-left book and back in a left-to-right
    /// one; the right zone the opposite.
    public static func tapAction(atFraction x: CGFloat, direction: ReadingDirection) -> ReaderTapAction {
        if x < tapTurnZone {
            return .turn(readingForward: direction == .rightToLeft)
        }
        if x > 1 - tapTurnZone {
            return .turn(readingForward: direction == .leftToRight)
        }
        return .toggleControls
    }

    /// The action for a drag that started at `startX`, a fraction of the reader's width,
    /// and moved at `velocity` (points per second, y downward) when it was recognized.
    ///
    /// In this order: a drag from an outer edge curls; a quick, mostly vertical flick does
    /// nothing; a slow drag curls; any other drag turns at once in the direction it moved.
    /// Moving the finger toward the right reads forward in a right-to-left book, because
    /// that is the way its pages turn over; toward the left reads forward in a
    /// left-to-right one.
    ///
    /// On the book's last screen there is no page to curl to, so a drag that would curl
    /// forward turns forward at once instead, as a tap there does: that is how the reader is
    /// offered the next book (docs/design.md, "Continuing to the next book"). Only a drag that
    /// moves more across than up or down counts, so a vertical flick from an edge or a slow
    /// vertical drag does not bring up the offer; it is left to the curl, as before.
    public static func dragAction(
        startingAtFraction startX: CGFloat,
        velocity: CGVector,
        direction: ReadingDirection,
        mode: SpreadMode,
        isOnLastScreen: Bool
    ) -> ReaderDragAction {
        let action = dragActionWithinBook(startingAtFraction: startX, velocity: velocity, direction: direction, mode: mode)
        guard isOnLastScreen, action == .curl, velocity.dx != 0, abs(velocity.dx) >= abs(velocity.dy),
              readsForward(movingRight: velocity.dx > 0, direction: direction) else { return action }
        return .turn(readingForward: true)
    }

    /// The action where there is a page to curl to.
    private static func dragActionWithinBook(
        startingAtFraction startX: CGFloat,
        velocity: CGVector,
        direction: ReadingDirection,
        mode: SpreadMode
    ) -> ReaderDragAction {
        let pageWidth: CGFloat = mode == .double ? 0.5 : 1
        let edgeStrip = edgeGrip * pageWidth
        if startX < edgeStrip || startX > 1 - edgeStrip {
            return .curl
        }
        let horizontalSpeed = abs(velocity.dx)
        let verticalSpeed = abs(velocity.dy)
        if verticalSpeed > horizontalSpeed, verticalSpeed >= slowDragSpeed {
            return .ignore
        }
        if horizontalSpeed < slowDragSpeed {
            return .curl
        }
        return .turn(readingForward: readsForward(movingRight: velocity.dx > 0, direction: direction))
    }

    private static func readsForward(movingRight: Bool, direction: ReadingDirection) -> Bool {
        movingRight == (direction == .rightToLeft)
    }
}

/// Page changes asked for while the page curl could not take new pages, kept in order
/// until it can.
///
/// The page view controller must not be given new pages while a turn animates, but a tap
/// during the end of a curl still counts: each one moves exactly one screen once the curl
/// has landed.
public struct PendingPageTurns: Equatable, Sendable {
    /// A slider release, which names a page rather than a step.
    private var jumpPage: Int?
    /// One entry per turn asked for after `jumpPage`, `true` for reading forward.
    private var turns: [Bool] = []

    public init() {}

    public var isEmpty: Bool { jumpPage == nil && turns.isEmpty }

    public mutating func addTurn(readingForward: Bool) {
        turns.append(readingForward)
    }

    /// A jump names where to go, so it replaces the turns asked for before it.
    public mutating func addJump(toPage page: Int) {
        jumpPage = page
        turns.removeAll()
    }

    /// The spread to show once every request is applied in order, starting from
    /// `currentSpread`. Each turn moves one screen and stops at either end of the book,
    /// as a turn made at once would.
    public func targetSpread(from currentSpread: Int, in layout: SpreadLayout) -> Int {
        spread(afterTurns: turns[...], from: currentSpread, in: layout)
    }

    /// Whether the last turn asked for reads forward from the book's last screen, where there is
    /// nothing further: the reader asks to go on past the end and is offered the next book
    /// (docs/design.md, "Continuing to the next book"). The turns before it count as
    /// `targetSpread` counts them, so a tap held back while a curl lands on the last screen asks
    /// too, once it has landed.
    public func asksPastLastSpread(from currentSpread: Int, in layout: SpreadLayout) -> Bool {
        guard turns.last == true, !layout.spreads.isEmpty else { return false }
        return spread(afterTurns: turns.dropLast(), from: currentSpread, in: layout) == layout.spreads.count - 1
    }

    private func spread(afterTurns turns: ArraySlice<Bool>, from currentSpread: Int, in layout: SpreadLayout) -> Int {
        let lastSpread = max(layout.spreads.count - 1, 0)
        let start = jumpPage.map(layout.spreadIndex(forPage:)) ?? currentSpread
        return turns.reduce(min(max(start, 0), lastSpread)) { spread, readingForward in
            min(max(spread + (readingForward ? 1 : -1), 0), lastSpread)
        }
    }
}
