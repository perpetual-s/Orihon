import CoreGraphics
import Testing
@testable import OrihonCore

@Suite("Page turn rule: taps")
struct PageTurnTapTests {
    @Test("Right to left: the left zone reads forward, the right zone back")
    func rightToLeftZones() {
        #expect(PageTurnRule.tapAction(atFraction: 0.1, direction: .rightToLeft) == .turn(readingForward: true))
        #expect(PageTurnRule.tapAction(atFraction: 0.9, direction: .rightToLeft) == .turn(readingForward: false))
    }

    @Test("Left to right: the right zone reads forward, the left zone back")
    func leftToRightZones() {
        #expect(PageTurnRule.tapAction(atFraction: 0.9, direction: .leftToRight) == .turn(readingForward: true))
        #expect(PageTurnRule.tapAction(atFraction: 0.1, direction: .leftToRight) == .turn(readingForward: false))
    }

    @Test("The middle toggles the controls, up to the zone boundaries", arguments: ReadingDirection.allCases)
    func middleTogglesControls(direction: ReadingDirection) {
        for x in [0.3, 0.5, 0.7] as [CGFloat] {
            #expect(PageTurnRule.tapAction(atFraction: x, direction: direction) == .toggleControls)
        }
        #expect(PageTurnRule.tapAction(atFraction: 0.299, direction: direction) != .toggleControls)
        #expect(PageTurnRule.tapAction(atFraction: 0.701, direction: direction) != .toggleControls)
    }
}

@Suite("Page turn rule: drags")
struct PageTurnDragTests {
    private let fastRight = CGVector(dx: 1200, dy: 0)
    private let fastLeft = CGVector(dx: -1200, dy: 0)
    private let slowRight = CGVector(dx: 150, dy: 0)

    private func action(
        _ x: CGFloat, _ velocity: CGVector, _ direction: ReadingDirection = .rightToLeft, _ mode: SpreadMode = .single,
        onLastScreen: Bool = false
    ) -> ReaderDragAction {
        PageTurnRule.dragAction(
            startingAtFraction: x, velocity: velocity, direction: direction, mode: mode, isOnLastScreen: onLastScreen)
    }

    @Test("A drag from either outer edge curls, however fast", arguments: [SpreadMode.single, .double])
    func edgeCurls(mode: SpreadMode) {
        for direction in ReadingDirection.allCases {
            for x in [0, 0.05, 0.95, 1] as [CGFloat] {
                for velocity in [fastRight, fastLeft, slowRight, CGVector(dx: 0, dy: 2000)] {
                    #expect(action(x, velocity, direction, mode) == .curl)
                }
            }
        }
    }

    @Test("Single mode: the edge strip is 18% of the reader's width")
    func singleModeEdgeStrip() {
        #expect(action(0.17, fastRight) == .curl)
        #expect(action(0.83, fastRight) == .curl)
        #expect(action(0.19, fastRight) == .turn(readingForward: true))
        #expect(action(0.81, fastRight) == .turn(readingForward: true))
    }

    @Test("Double mode: the edge strip is 18% of one page, so 9% of the reader's width")
    func doubleModeEdgeStrip() {
        #expect(action(0.08, fastRight, .rightToLeft, .double) == .curl)
        #expect(action(0.92, fastRight, .rightToLeft, .double) == .curl)
        #expect(action(0.10, fastRight, .rightToLeft, .double) == .turn(readingForward: true))
        #expect(action(0.90, fastRight, .rightToLeft, .double) == .turn(readingForward: true))
    }

    @Test("The spine is not an outer edge")
    func spineIsNotAnEdge() {
        #expect(action(0.5, fastRight, .rightToLeft, .double) == .turn(readingForward: true))
        #expect(action(0.5, slowRight, .rightToLeft, .double) == .curl)
    }

    @Test("A slow drag away from the edges curls", arguments: [SpreadMode.single, .double])
    func slowDragCurls(mode: SpreadMode) {
        for direction in ReadingDirection.allCases {
            for velocity in [slowRight, CGVector(dx: -300, dy: 0), CGVector(dx: 200, dy: 250), .zero] {
                #expect(action(0.5, velocity, direction, mode) == .curl)
            }
        }
    }

    @Test("Slow means under 350 points per second across")
    func slowThreshold() {
        #expect(action(0.5, CGVector(dx: 349.9, dy: 0)) == .curl)
        #expect(action(0.5, CGVector(dx: 350, dy: 0)) == .turn(readingForward: true))
        #expect(action(0.5, CGVector(dx: -349.9, dy: 0)) == .curl)
        #expect(action(0.5, CGVector(dx: -350, dy: 0)) == .turn(readingForward: false))
    }

    @Test("Right to left: a quick swipe to the right reads forward, to the left back", arguments: [SpreadMode.single, .double])
    func rightToLeftSwipes(mode: SpreadMode) {
        #expect(action(0.5, fastRight, .rightToLeft, mode) == .turn(readingForward: true))
        #expect(action(0.5, fastLeft, .rightToLeft, mode) == .turn(readingForward: false))
    }

    @Test("Left to right: a quick swipe to the left reads forward, to the right back", arguments: [SpreadMode.single, .double])
    func leftToRightSwipes(mode: SpreadMode) {
        #expect(action(0.5, fastLeft, .leftToRight, mode) == .turn(readingForward: true))
        #expect(action(0.5, fastRight, .leftToRight, mode) == .turn(readingForward: false))
    }

    @Test("A quick swipe turns from anywhere between the edge strips")
    func quickSwipeAnywhere() {
        for x in [0.2, 0.3, 0.5, 0.7, 0.8] as [CGFloat] {
            #expect(action(x, fastRight) == .turn(readingForward: true))
        }
    }

    @Test("A quick, mostly vertical flick does nothing")
    func verticalFlickIsIgnored() {
        #expect(action(0.5, CGVector(dx: 0, dy: 1500)) == .ignore)
        #expect(action(0.5, CGVector(dx: 100, dy: -400)) == .ignore)
        #expect(action(0.5, CGVector(dx: 600, dy: 900)) == .ignore)
        // A diagonal swipe counts by its horizontal part.
        #expect(action(0.5, CGVector(dx: 900, dy: 900)) == .turn(readingForward: true))
        #expect(action(0.5, CGVector(dx: 900, dy: 600)) == .turn(readingForward: true))
    }

    @Test("A slow vertical drag is left to the curl, as before")
    func slowVerticalDragCurls() {
        #expect(action(0.5, CGVector(dx: 50, dy: 300)) == .curl)
    }

    @Test("On the last screen a drag that would curl forward turns forward at once", arguments: [SpreadMode.single, .double])
    func forwardCurlOnLastScreenTurns(mode: SpreadMode) {
        // From either edge, however fast, or a slow drag anywhere. Right reads forward in a
        // right-to-left book, left in a left-to-right one.
        for x in [0.02, 0.5, 0.98] as [CGFloat] {
            #expect(action(x, slowRight, .rightToLeft, mode, onLastScreen: true) == .turn(readingForward: true))
            #expect(action(x, CGVector(dx: -150, dy: 0), .leftToRight, mode, onLastScreen: true) == .turn(readingForward: true))
        }
        for x in [0.02, 0.98] as [CGFloat] {
            #expect(action(x, fastRight, .rightToLeft, mode, onLastScreen: true) == .turn(readingForward: true))
            #expect(action(x, fastRight, .rightToLeft, mode, onLastScreen: false) == .curl)
        }
    }

    @Test("On the last screen a drag back still curls, and the rest is unchanged", arguments: [SpreadMode.single, .double])
    func otherDragsOnLastScreen(mode: SpreadMode) {
        // A backward curl has a page to curl to.
        #expect(action(0.02, CGVector(dx: -150, dy: 0), .rightToLeft, mode, onLastScreen: true) == .curl)
        #expect(action(0.98, slowRight, .leftToRight, mode, onLastScreen: true) == .curl)
        #expect(action(0.5, CGVector(dx: -150, dy: 0), .rightToLeft, mode, onLastScreen: true) == .curl)
        // Quick swipes and flicks are decided as anywhere else.
        #expect(action(0.5, fastLeft, .rightToLeft, mode, onLastScreen: true) == .turn(readingForward: false))
        #expect(action(0.5, CGVector(dx: 0, dy: 1500), .rightToLeft, mode, onLastScreen: true) == .ignore)
        // A drag with no sideways movement has no direction.
        #expect(action(0.5, CGVector(dx: 0, dy: 200), .leftToRight, mode, onLastScreen: true) == .curl)
        #expect(action(0.5, .zero, .rightToLeft, mode, onLastScreen: true) == .curl)
    }

    @Test("On the last screen a mostly vertical drag does not ask, even leaning forward", arguments: [SpreadMode.single, .double])
    func verticalDragsOnLastScreen(mode: SpreadMode) {
        // A slow vertical drag in the middle, and a quick vertical flick from either edge strip.
        #expect(action(0.5, CGVector(dx: 3, dy: 200), .rightToLeft, mode, onLastScreen: true) == .curl)
        #expect(action(0.02, CGVector(dx: 40, dy: 1500), .rightToLeft, mode, onLastScreen: true) == .curl)
        #expect(action(0.98, CGVector(dx: -40, dy: -1500), .leftToRight, mode, onLastScreen: true) == .curl)
        // A diagonal drag counts by its horizontal part, as a quick swipe does.
        #expect(action(0.02, CGVector(dx: 900, dy: 900), .rightToLeft, mode, onLastScreen: true) == .turn(readingForward: true))
    }
}

@Suite("Pending page turns")
struct PendingPageTurnsTests {
    // Right-to-left single mode: 7 pages, 7 spreads.
    private let layout = makeLayout(pages: 7, mode: .single)

    @Test("Nothing pending leaves the current spread")
    func emptyKeepsSpread() {
        let pending = PendingPageTurns()
        #expect(pending.isEmpty)
        #expect(pending.targetSpread(from: 3, in: layout) == 3)
    }

    @Test("Each turn moves exactly one screen, in order")
    func turnsMoveOneScreenEach() {
        var pending = PendingPageTurns()
        for _ in 0..<3 { pending.addTurn(readingForward: true) }
        pending.addTurn(readingForward: false)
        #expect(!pending.isEmpty)
        #expect(pending.targetSpread(from: 1, in: layout) == 3)
    }

    @Test("Turns stop at either end of the book, one at a time")
    func turnsStopAtTheEnds() {
        var atEnd = PendingPageTurns()
        atEnd.addTurn(readingForward: true)
        atEnd.addTurn(readingForward: true)
        atEnd.addTurn(readingForward: false)
        // From the last spread: forward, forward (both stopped), then back one.
        #expect(atEnd.targetSpread(from: 6, in: layout) == 5)

        var atStart = PendingPageTurns()
        atStart.addTurn(readingForward: false)
        atStart.addTurn(readingForward: true)
        #expect(atStart.targetSpread(from: 0, in: layout) == 1)
    }

    @Test("A jump replaces the turns before it; turns after it count from the jump")
    func jumpThenTurns() {
        var pending = PendingPageTurns()
        pending.addTurn(readingForward: true)
        pending.addTurn(readingForward: true)
        pending.addJump(toPage: 4)
        #expect(pending.targetSpread(from: 0, in: layout) == 4)
        pending.addTurn(readingForward: false)
        #expect(pending.targetSpread(from: 0, in: layout) == 3)
    }

    @Test("A jump lands on the spread that shows the page")
    func jumpUsesTheLayout() {
        // Double mode, cover alone: [p0 -], [p2 p1], [p4 p3], [p6 p5] in reading order.
        let double = makeLayout(pages: 7, mode: .double)
        var pending = PendingPageTurns()
        pending.addJump(toPage: 4)
        #expect(pending.targetSpread(from: 0, in: double) == 2)
        pending.addTurn(readingForward: true)
        #expect(pending.targetSpread(from: 0, in: double) == 3)
    }

    @Test("A forward turn from the last screen asks past the end")
    func forwardFromLastSpreadAsksPastEnd() {
        var pending = PendingPageTurns()
        pending.addTurn(readingForward: true)
        #expect(pending.asksPastLastSpread(from: 6, in: layout))
        #expect(!pending.asksPastLastSpread(from: 5, in: layout))
        // Held back while a curl landed on the last screen: it asks once the curl has landed.
        pending.addTurn(readingForward: true)
        #expect(pending.asksPastLastSpread(from: 5, in: layout))
        #expect(pending.targetSpread(from: 5, in: layout) == 6)
    }

    @Test("Only the last turn asks: forward then back stays in the book, back from the end does not ask")
    func onlyTheLastTurnAsks() {
        var forwardThenBack = PendingPageTurns()
        forwardThenBack.addTurn(readingForward: true)
        forwardThenBack.addTurn(readingForward: false)
        #expect(!forwardThenBack.asksPastLastSpread(from: 6, in: layout))

        var back = PendingPageTurns()
        back.addTurn(readingForward: false)
        #expect(!back.asksPastLastSpread(from: 6, in: layout))
        #expect(!PendingPageTurns().asksPastLastSpread(from: 6, in: layout))
    }

    @Test("A jump counts as the screen the turns after it start from")
    func jumpThenForwardAsks() {
        var jumpOnly = PendingPageTurns()
        jumpOnly.addJump(toPage: 6)
        #expect(!jumpOnly.asksPastLastSpread(from: 0, in: layout))
        var jumpThenForward = jumpOnly
        jumpThenForward.addTurn(readingForward: true)
        #expect(jumpThenForward.asksPastLastSpread(from: 0, in: layout))
        // Open, the last spread asks whether or not the last page stands alone on it.
        let double = makeLayout(pages: 8, mode: .double)
        #expect(notation(double).last == "- p7")
        var forward = PendingPageTurns()
        forward.addTurn(readingForward: true)
        #expect(forward.asksPastLastSpread(from: double.spreads.count - 1, in: double))
        #expect(!forward.asksPastLastSpread(from: double.spreads.count - 2, in: double))
    }

    @Test("A current spread outside the book is brought inside before turning")
    func outOfRangeCurrentSpread() {
        var pending = PendingPageTurns()
        pending.addTurn(readingForward: false)
        #expect(pending.targetSpread(from: 40, in: layout) == 5)
        #expect(PendingPageTurns().targetSpread(from: -3, in: layout) == 0)
    }
}
