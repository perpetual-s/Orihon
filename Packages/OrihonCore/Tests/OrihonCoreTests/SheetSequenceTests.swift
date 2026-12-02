import Testing
@testable import OrihonCore

@Suite("Sheet sequence")
struct SheetSequenceTests {
    @Test("Left to right: screens are spreads")
    func leftToRightScreens() {
        let sequence = SheetSequence(layout: makeLayout(pages: 7, mode: .single, direction: .leftToRight))
        #expect(sequence.screenCount == 7)
        #expect((0..<7).map(sequence.screen(forSpread:)) == Array(0..<7))
        #expect((0..<7).map(sequence.spread(forScreen:)) == Array(0..<7))
    }

    @Test("Right to left: screens run backwards, so reading forward lowers the screen number")
    func rightToLeftScreens() {
        let sequence = SheetSequence(layout: makeLayout(pages: 7, mode: .single))
        #expect(sequence.screenCount == 7)
        #expect((0..<7).map(sequence.screen(forSpread:)) == [6, 5, 4, 3, 2, 1, 0])
        #expect((0..<7).map(sequence.spread(forScreen:)) == [6, 5, 4, 3, 2, 1, 0])
    }

    @Test("Single mode has no halves")
    func singleModeHasNoHalves() {
        let sequence = SheetSequence(layout: makeLayout(pages: 7, mode: .single))
        #expect(sequence.halfCount == 0)
        #expect(sequence.slot(atHalf: 0) == nil)
        #expect(sequence.spread(forHalf: 0) == nil)
    }

    @Test("Right-to-left double mode: halves run left to right across reversed spreads")
    func rightToLeftHalves() {
        // Spreads in reading order: [p0 -], [p2 p1], [p4 p3], [p6 p5].
        let sequence = SheetSequence(layout: makeLayout(pages: 7, mode: .double))
        #expect(sequence.screenCount == 4)
        #expect(sequence.halfCount == 8)
        let halves = (0..<8).map { notation(sequence.slot(atHalf: $0)) }
        #expect(halves == ["p6", "p5", "p4", "p3", "p2", "p1", "p0", "-"])
        #expect((0..<8).map(sequence.spread(forHalf:)) == [3, 3, 2, 2, 1, 1, 0, 0])
        #expect(sequence.halves(forSpread: 0) == (left: 6, right: 7))
        #expect(sequence.halves(forSpread: 3) == (left: 0, right: 1))
    }

    @Test("Left-to-right double mode: halves follow reading order")
    func leftToRightHalves() {
        // Spreads: [- p0], [p1 p2], [3L 3R], [p4 -].
        let sequence = SheetSequence(layout: makeLayout(pages: 5, wide: [3], mode: .double, direction: .leftToRight))
        #expect(sequence.halfCount == 8)
        let halves = (0..<8).map { notation(sequence.slot(atHalf: $0)) }
        #expect(halves == ["-", "p0", "p1", "p2", "3L", "3R", "p4", "-"])
        #expect(sequence.halves(forSpread: 2) == (left: 4, right: 5))
    }

    @Test("Out-of-range halves are nil")
    func outOfRangeHalves() {
        let sequence = SheetSequence(layout: makeLayout(pages: 7, mode: .double))
        #expect(sequence.slot(atHalf: -1) == nil)
        #expect(sequence.slot(atHalf: 8) == nil)
        #expect(sequence.spread(forHalf: -1) == nil)
        #expect(sequence.spread(forHalf: 8) == nil)
    }

    @Test("Out-of-range spreads and screens clamp")
    func outOfRangeClamps() {
        let sequence = SheetSequence(layout: makeLayout(pages: 7, mode: .double))
        #expect(sequence.screen(forSpread: -1) == 3)
        #expect(sequence.screen(forSpread: 9) == 0)
        #expect(sequence.spread(forScreen: -1) == 3)
        #expect(sequence.spread(forScreen: 9) == 0)
        #expect(sequence.halves(forSpread: 9) == (left: 0, right: 1))
    }

    @Test("An empty book has no screens and answers 0")
    func emptyBook() {
        for mode in [SpreadMode.single, .double] {
            for direction in ReadingDirection.allCases {
                let sequence = SheetSequence(layout: makeLayout(pages: 0, mode: mode, direction: direction))
                #expect(sequence.screenCount == 0)
                #expect(sequence.halfCount == 0)
                #expect(sequence.screen(forSpread: 0) == 0)
                #expect(sequence.spread(forScreen: 0) == 0)
                #expect(sequence.slot(atHalf: 0) == nil)
                #expect(sequence.spread(forHalf: 0) == nil)
            }
        }
    }

    @Test("Every small layout: screens and halves map back to the same spread")
    func roundTrips() {
        var violations: [String] = []
        for (layout, _) in allLayouts(maxPages: 9) {
            let sequence = SheetSequence(layout: layout)
            let count = layout.spreads.count
            let rightToLeft = layout.options.direction == .rightToLeft
            let isDouble = layout.options.mode == .double
            if sequence.screenCount != count { violations.append("screenCount in \(describe(layout))") }
            if sequence.halfCount != (isDouble ? 2 * count : 0) { violations.append("halfCount in \(describe(layout))") }

            for spreadIndex in 0..<count {
                let screen = sequence.screen(forSpread: spreadIndex)
                if screen != (rightToLeft ? count - 1 - spreadIndex : spreadIndex)
                    || sequence.spread(forScreen: screen) != spreadIndex {
                    violations.append("screen of spread \(spreadIndex) in \(describe(layout))")
                }
                guard isDouble, case .double(let left, let right) = layout.spreads[spreadIndex].content else { continue }
                let halves = sequence.halves(forSpread: spreadIndex)
                if halves.left != 2 * screen || halves.right != 2 * screen + 1
                    || sequence.slot(atHalf: halves.left) != left || sequence.slot(atHalf: halves.right) != right
                    || sequence.spread(forHalf: halves.left) != spreadIndex
                    || sequence.spread(forHalf: halves.right) != spreadIndex {
                    violations.append("halves of spread \(spreadIndex) in \(describe(layout))")
                }
            }
        }
        #expect(violations.isEmpty, "\(violations.count) violations, first: \(violations.prefix(5))")
    }
}
