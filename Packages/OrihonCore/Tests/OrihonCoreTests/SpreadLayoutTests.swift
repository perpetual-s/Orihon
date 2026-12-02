import Testing
@testable import OrihonCore

@Suite("Spread layout, double mode")
struct DoubleModeLayoutTests {
    @Test("Cover stands alone in the second position, right to left")
    func coverAloneRightToLeft() {
        let layout = makeLayout(pages: 7, mode: .double)
        #expect(notation(layout) == ["p0 -", "p2 p1", "p4 p3", "p6 p5"])
    }

    @Test("Without the cover offset pages pair from the first, last odd page alone")
    func coverPairedRightToLeft() {
        let layout = makeLayout(pages: 7, mode: .double, coverStandsAlone: false)
        #expect(notation(layout) == ["p1 p0", "p3 p2", "p5 p4", "- p6"])
    }

    @Test("Left to right is the mirror image")
    func leftToRightMirrors() {
        let coverAlone = makeLayout(pages: 7, mode: .double, direction: .leftToRight)
        #expect(notation(coverAlone) == ["- p0", "p1 p2", "p3 p4", "p5 p6"])

        let coverPaired = makeLayout(pages: 7, mode: .double, direction: .leftToRight, coverStandsAlone: false)
        #expect(notation(coverPaired) == ["p0 p1", "p2 p3", "p4 p5", "p6 -"])
    }

    @Test("The notation helper reflects the real content")
    func contentShape() {
        let layout = makeLayout(pages: 7, mode: .double)
        #expect(layout.spreads[0].content == .double(left: PageSlot(pageIndex: 0, crop: .full), right: nil))
        #expect(layout.spreads[1].content == .double(
            left: PageSlot(pageIndex: 2, crop: .full),
            right: PageSlot(pageIndex: 1, crop: .full)
        ))
    }

    @Test("A wide page fills a spread and pairing restarts after it")
    func widePageMidBook() {
        let layout = makeLayout(pages: 7, wide: [3], mode: .double)
        #expect(notation(layout) == ["p0 -", "p2 p1", "3L 3R", "p5 p4", "- p6"])
        #expect(layout.spreads[2].content == .double(
            left: PageSlot(pageIndex: 3, crop: .leftHalf),
            right: PageSlot(pageIndex: 3, crop: .rightHalf)
        ))
    }

    @Test("A wide page keeps its own left half on the left in a left-to-right book")
    func widePageLeftToRight() {
        let layout = makeLayout(pages: 7, wide: [3], mode: .double, direction: .leftToRight)
        #expect(notation(layout) == ["- p0", "p1 p2", "3L 3R", "p4 p5", "p6 -"])
    }

    @Test("A page whose partner would be wide stays alone in the first position")
    func partnerOfWidePage() {
        let layout = makeLayout(pages: 7, wide: [2], mode: .double)
        #expect(notation(layout) == ["p0 -", "- p1", "2L 2R", "p4 p3", "p6 p5"])
    }

    @Test("A wide cover adds no blank and pairing starts at page 1 in the first position")
    func wideCover() {
        let layout = makeLayout(pages: 4, wide: [0], mode: .double)
        #expect(notation(layout) == ["0L 0R", "p2 p1", "- p3"])
    }

    @Test("Adjacent wide pages each fill their own spread")
    func adjacentWidePages() {
        let layout = makeLayout(pages: 6, wide: [2, 3], mode: .double)
        #expect(notation(layout) == ["p0 -", "- p1", "2L 2R", "3L 3R", "p5 p4"])
    }

    @Test("Every page wide")
    func everyPageWide() {
        let layout = makeLayout(pages: 3, wide: [0, 1, 2], mode: .double)
        #expect(notation(layout) == ["0L 0R", "1L 1R", "2L 2R"])
    }

    @Test("Zero pages give no spreads")
    func emptyBook() {
        #expect(makeLayout(pages: 0, mode: .double).spreads.isEmpty)
        #expect(makeLayout(pages: 0, mode: .double, coverStandsAlone: false).spreads.isEmpty)
    }

    @Test("One page")
    func onePage() {
        #expect(notation(makeLayout(pages: 1, mode: .double)) == ["p0 -"])
        #expect(notation(makeLayout(pages: 1, mode: .double, coverStandsAlone: false)) == ["- p0"])
        #expect(notation(makeLayout(pages: 1, mode: .double, direction: .leftToRight)) == ["- p0"])
        #expect(notation(makeLayout(pages: 1, wide: [0], mode: .double)) == ["0L 0R"])
    }

    @Test("Wide page indices outside the book are ignored")
    func outOfRangeWidePages() {
        let layout = makeLayout(pages: 7, wide: [-1, 7, 100], mode: .double)
        #expect(notation(layout) == notation(makeLayout(pages: 7, mode: .double)))
    }
}

@Suite("Spread layout, single mode")
struct SingleModeLayoutTests {
    @Test("A wide page splits into two screens, right half first in a right-to-left book")
    func splitRightToLeft() {
        let layout = makeLayout(pages: 6, wide: [3], mode: .single)
        #expect(notation(layout) == ["p0", "p1", "p2", "3R", "3L", "p4", "p5"])
        #expect(layout.spreads[3].content == .single(PageSlot(pageIndex: 3, crop: .rightHalf)))
    }

    @Test("Left to right shows the left half first")
    func splitLeftToRight() {
        let layout = makeLayout(pages: 6, wide: [3], mode: .single, direction: .leftToRight)
        #expect(notation(layout) == ["p0", "p1", "p2", "3L", "3R", "p4", "p5"])
    }

    @Test("With splitting off a wide page is one screen")
    func splitOff() {
        let layout = makeLayout(pages: 6, wide: [3], mode: .single, splitsWidePages: false)
        #expect(notation(layout) == ["p0", "p1", "p2", "p3", "p4", "p5"])
        #expect(layout.spreads[3].content == .single(PageSlot(pageIndex: 3, crop: .full)))
    }

    @Test("The cover option does not affect single mode")
    func coverIgnored() {
        let alone = makeLayout(pages: 3, mode: .single)
        let paired = makeLayout(pages: 3, mode: .single, coverStandsAlone: false)
        #expect(notation(alone) == ["p0", "p1", "p2"])
        #expect(notation(paired) == notation(alone))
    }

    @Test("Edge cases: empty, one page, every page wide, out-of-range wide pages")
    func edgeCases() {
        #expect(makeLayout(pages: 0, mode: .single).spreads.isEmpty)
        #expect(notation(makeLayout(pages: 1, mode: .single)) == ["p0"])
        #expect(notation(makeLayout(pages: 2, wide: [0, 1], mode: .single)) == ["0R", "0L", "1R", "1L"])
        #expect(notation(makeLayout(pages: 2, wide: [5, -3], mode: .single)) == ["p0", "p1"])
    }
}

@Suite("Spread page indices and place keeping")
struct SpreadIndexTests {
    @Test("A spread lists its pages in reading order without duplicates")
    func pageIndices() {
        let layout = makeLayout(pages: 7, wide: [3], mode: .double)
        #expect(layout.spreads.map(\.pageIndices) == [[0], [1, 2], [3], [4, 5], [6]])
        #expect(layout.spreads.map(\.firstPageIndex) == [0, 1, 3, 4, 6])

        let single = makeLayout(pages: 5, wide: [3], mode: .single)
        #expect(single.spreads.map(\.pageIndices) == [[0], [1], [2], [3], [3], [4]])
    }

    @Test("spreadIndex(forPage:) finds the first spread showing the page")
    func spreadIndexDouble() {
        let layout = makeLayout(pages: 7, mode: .double)
        #expect((0..<7).map { layout.spreadIndex(forPage: $0) } == [0, 1, 1, 2, 2, 3, 3])
    }

    @Test("A split wide page maps to its first half")
    func spreadIndexSplit() {
        let layout = makeLayout(pages: 6, wide: [3], mode: .single)
        #expect(layout.spreadIndex(forPage: 3) == 3)
        #expect(layout.spreadIndex(forPage: 4) == 5)

        let leftToRight = makeLayout(pages: 6, wide: [3], mode: .single, direction: .leftToRight)
        #expect(leftToRight.spreads[leftToRight.spreadIndex(forPage: 3)].content
            == .single(PageSlot(pageIndex: 3, crop: .leftHalf)))
    }

    @Test("Out-of-range pages clamp, and an empty book answers 0")
    func spreadIndexClamps() {
        let layout = makeLayout(pages: 7, mode: .double)
        #expect(layout.spreadIndex(forPage: -4) == 0)
        #expect(layout.spreadIndex(forPage: 7) == 3)
        #expect(layout.spreadIndex(forPage: 1_000) == 3)
        #expect(makeLayout(pages: 0, mode: .double).spreadIndex(forPage: 0) == 0)
        #expect(makeLayout(pages: 0, mode: .single).spreadIndex(forPage: 12) == 0)
    }

    @Test("Changing mode keeps the reader on the same page")
    func modeChangeKeepsPlace() {
        let double = makeLayout(pages: 9, wide: [4], mode: .double)
        let single = makeLayout(pages: 9, wide: [4], mode: .single)
        // Double, on spread "p6 p5": the place is page 5, and single mode opens on page 5.
        let place = double.spreads[double.spreadIndex(forPage: 6)].firstPageIndex
        #expect(place == 5)
        #expect(single.spreads[single.spreadIndex(forPage: place)].firstPageIndex == 5)
        // Single, on the second half of the wide page: double mode opens on the wide spread.
        let secondHalf = single.spreads[single.spreadIndex(forPage: 4) + 1]
        #expect(notation(secondHalf) == "4L")
        #expect(notation(double.spreads[double.spreadIndex(forPage: secondHalf.firstPageIndex)]) == "4L 4R")
    }

    @Test("A negative page count is treated as an empty book")
    func negativePageCount() {
        let layout = makeLayout(pages: -3, mode: .double)
        #expect(layout.pageCount == 0)
        #expect(layout.spreads.isEmpty)
    }
}

/// Checks the design's rules on every small book, so a rule that only breaks for an
/// unusual mix of wide pages and options cannot hide behind the worked examples.
@Suite("Spread layout invariants")
struct SpreadLayoutInvariantTests {
    @Test("Every layout of up to 9 pages follows the reading model")
    func invariants() {
        var violations: [String] = []
        for (layout, wide) in allLayouts(maxPages: 9) {
            for problem in problems(in: layout, wide: wide) {
                violations.append("\(problem) in \(describe(layout))")
            }
        }
        #expect(violations.isEmpty, "\(violations.count) violations, first: \(violations.prefix(5))")
    }

    @Test("Double mode in one direction is the mirror image of the other")
    func directionsMirror() {
        var violations: [String] = []
        for (layout, wide) in allLayouts(maxPages: 9)
        where layout.options.mode == .double && layout.options.direction == .rightToLeft {
            var options = layout.options
            options.direction = .leftToRight
            let mirror = SpreadLayout(pageCount: layout.pageCount, widePages: wide, options: options)
            let mirrored = layout.spreads.map { spread -> Spread.Content in
                guard case .double(let left, let right) = spread.content,
                      left?.crop == .full || right?.crop == .full else { return spread.content }
                return .double(left: right, right: left)
            }
            if mirror.spreads.map(\.content) != mirrored {
                violations.append(describe(layout))
            }
        }
        #expect(violations.isEmpty, "\(violations.count) violations, first: \(violations.prefix(5))")
    }

    private func problems(in layout: SpreadLayout, wide: Set<Int>) -> [String] {
        var problems: [String] = []
        let options = layout.options
        let rightToLeft = options.direction == .rightToLeft
        var shownInOrder: [Int] = []

        for (index, spread) in layout.spreads.enumerated() {
            let slots: [PageSlot]
            switch spread.content {
            case .single(let slot):
                if options.mode == .double { problems.append("single spread in double mode") }
                slots = [slot]
            case .double(let left, let right):
                if options.mode == .single { problems.append("double spread in single mode") }
                slots = [left, right].compactMap { $0 }
                problems += doubleSpreadProblems(left: left, right: right, index: index, layout: layout, wide: wide)
            }

            if slots.isEmpty { problems.append("spread \(index) shows nothing") }
            let expectedIndices = Array(Set(slots.map(\.pageIndex))).sorted()
            if spread.pageIndices != expectedIndices { problems.append("spread \(index) pageIndices") }
            if let first = expectedIndices.first, spread.firstPageIndex != first {
                problems.append("spread \(index) firstPageIndex")
            }
            for slot in slots where slot.crop != .full && !wide.contains(slot.pageIndex) {
                problems.append("tall page \(slot.pageIndex) cropped")
            }
            if options.mode == .single, case .single(let slot) = spread.content, wide.contains(slot.pageIndex) {
                let firstHalf: PageCrop = rightToLeft ? .rightHalf : .leftHalf
                let previous = index > 0 ? layout.spreads[index - 1].content : nil
                let isSecondHalf = previous == .single(PageSlot(pageIndex: slot.pageIndex, crop: firstHalf))
                let expected: PageCrop = !options.splitsWidePagesInSingleMode ? .full
                    : isSecondHalf ? (rightToLeft ? .leftHalf : .rightHalf) : firstHalf
                if slot.crop != expected { problems.append("wide page \(slot.pageIndex) shown as \(slot.crop)") }
            }
            for page in spread.pageIndices where shownInOrder.last != page {
                shownInOrder.append(page)
            }
        }

        if shownInOrder != Array(0..<layout.pageCount) {
            problems.append("pages shown out of order or missing: \(shownInOrder)")
        }
        for page in 0..<layout.pageCount {
            let first = layout.spreads.firstIndex { $0.pageIndices.contains(page) }
            if layout.spreadIndex(forPage: page) != first { problems.append("spreadIndex(forPage: \(page))") }
        }
        return problems
    }

    /// The double-mode pairing rules, stated in terms of first and second position.
    private func doubleSpreadProblems(
        left: PageSlot?, right: PageSlot?, index: Int, layout: SpreadLayout, wide: Set<Int>
    ) -> [String] {
        let rightToLeft = layout.options.direction == .rightToLeft
        let first = rightToLeft ? right : left
        let second = rightToLeft ? left : right

        if let page = left?.pageIndex, wide.contains(page) || right.map({ wide.contains($0.pageIndex) }) == true {
            let expectedWide = left == PageSlot(pageIndex: page, crop: .leftHalf)
                && right == PageSlot(pageIndex: page, crop: .rightHalf)
            return expectedWide ? [] : ["wide page not alone with its halves in spread \(index)"]
        }
        if left == nil, let right, wide.contains(right.pageIndex) {
            return ["wide page \(right.pageIndex) beside a blank"]
        }

        switch (first, second) {
        case let (first?, second?):
            return second.pageIndex == first.pageIndex + 1 ? [] : ["unpaired pages in spread \(index)"]
        case let (nil, second?):
            let isCover = index == 0 && second.pageIndex == 0
                && layout.options.coverStandsAlone && !wide.contains(0)
            return isCover ? [] : ["page \(second.pageIndex) alone in second position"]
        case let (first?, nil):
            let page = first.pageIndex
            let partnerMissing = page == layout.pageCount - 1 || wide.contains(page + 1)
            let isCoverSlot = page == 0 && layout.options.coverStandsAlone && !wide.contains(0)
            return partnerMissing && !isCoverSlot ? [] : ["page \(page) alone without reason"]
        case (nil, nil):
            return []
        }
    }
}
