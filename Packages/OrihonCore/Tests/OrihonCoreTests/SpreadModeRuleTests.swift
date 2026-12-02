import CoreGraphics
import Testing
@testable import OrihonCore

@Suite("Spread mode rule")
struct SpreadModeRuleTests {
    // Measured on the iPhone Duo simulator (docs/design.md, "Reading model").
    private let innerScreen = CGSize(width: 951, height: 669)
    private let outerScreen = CGSize(width: 466, height: 678)

    @Test("Automatic: the open inner screen shows spreads")
    func openInnerScreenIsDouble() {
        #expect(SpreadModeRule.mode(viewSize: innerScreen, hingeIsClosed: false, preference: .auto) == .double)
    }

    @Test("Automatic: the closed outer screen shows one page")
    func closedOuterScreenIsSingle() {
        #expect(SpreadModeRule.mode(viewSize: outerScreen, hingeIsClosed: true, preference: .auto) == .single)
    }

    @Test("Automatic: a wide window with the hinge reported closed shows one page")
    func closedHingeWinsOverWideWindow() {
        // The outer screen turned sideways is wide, but the book is still closed.
        let sideways = CGSize(width: outerScreen.height, height: outerScreen.width)
        #expect(SpreadModeRule.mode(viewSize: sideways, hingeIsClosed: true, preference: .auto) == .single)
    }

    @Test("Automatic: a tall window shows one page even when open")
    func tallWindowIsSingle() {
        let portrait = CGSize(width: innerScreen.height, height: innerScreen.width)
        #expect(SpreadModeRule.mode(viewSize: portrait, hingeIsClosed: false, preference: .auto) == .single)
    }

    @Test("Automatic: double starts at exactly 1.1 times wider than tall")
    func thresholdIsInclusive() {
        #expect(SpreadModeRule.mode(viewSize: CGSize(width: 110, height: 100), hingeIsClosed: false, preference: .auto) == .double)
        #expect(SpreadModeRule.mode(viewSize: CGSize(width: 109.9, height: 100), hingeIsClosed: false, preference: .auto) == .single)
        #expect(SpreadModeRule.mode(viewSize: CGSize(width: 100, height: 100), hingeIsClosed: false, preference: .auto) == .single)
    }

    @Test("Automatic: an empty size shows one page")
    func emptySizeIsSingle() {
        #expect(SpreadModeRule.mode(viewSize: .zero, hingeIsClosed: false, preference: .auto) == .single)
        #expect(SpreadModeRule.mode(viewSize: CGSize(width: 500, height: 0), hingeIsClosed: false, preference: .auto) == .single)
    }

    @Test("A forced preference ignores the window and the hinge", arguments: [false, true])
    func forcedPreferenceWins(hingeIsClosed: Bool) {
        for size in [innerScreen, outerScreen, .zero] {
            #expect(SpreadModeRule.mode(viewSize: size, hingeIsClosed: hingeIsClosed, preference: .single) == .single)
            #expect(SpreadModeRule.mode(viewSize: size, hingeIsClosed: hingeIsClosed, preference: .double) == .double)
        }
    }

    @Test("Stored preference values stay stable")
    func rawValuesAreStable() {
        // Per-book settings persist these strings; renaming a case would reset every book.
        #expect(LayoutPreference.allCases.map(\.rawValue) == ["auto", "single", "double"])
    }
}
