import Foundation
import Testing
@testable import OrihonCore

@Suite("Move destinations")
struct MoveDestinationsTests {
    @Test("A folder being moved, and every folder inside it, cannot hold it")
    func notIntoItself() {
        let destinations = MoveDestinations(movingFoldersAt: ["Series/Vol 1", "Other"])
        #expect(!destinations.canHold("Series/Vol 1"))
        #expect(!destinations.canHold("Series/Vol 1/Extras"))
        #expect(!destinations.canHold("Other"))
        #expect(!destinations.canHold("Other/A/B"))
        #expect(destinations.canHold(""))
        #expect(destinations.canHold("Series"))
        #expect(destinations.canHold("Series/Vol 2"))
    }

    @Test("Names are compared whole: Vol 1 does not hold Vol 10")
    func nameByName() {
        let destinations = MoveDestinations(movingFoldersAt: ["Vol 1"])
        #expect(destinations.canHold("Vol 10"))
        #expect(destinations.canHold("Vol 10/Inside"))
        #expect(destinations.canMove(into: "Vol 10"))
    }

    @Test("Either spelling of a name is that name")
    func spellings() {
        let composed = "만화".precomposedStringWithCanonicalMapping
        let decomposed = composed.decomposedStringWithCanonicalMapping
        try? #require(Array(composed.unicodeScalars) != Array(decomposed.unicodeScalars))
        let destinations = MoveDestinations(movingFoldersAt: [composed + "/1권"])
        #expect(!destinations.canHold(decomposed + "/1권"))
        #expect(!destinations.canHold(decomposed + "/1권/부록"))
        #expect(!destinations.canMove(into: decomposed))
        #expect(destinations.canMove(into: ""))
    }

    @Test("A name that begins with a combining mark is still inside its parent")
    func combiningMark() {
        let marked = "\u{301}Vol"
        let destinations = MoveDestinations(movingFoldersAt: ["Series/" + marked])
        #expect(!destinations.canHold("Series/" + marked + "/x"))
        #expect(destinations.canHold("Series"))
        #expect(!destinations.canMove(into: "Series"))
    }

    @Test("Moving is off where every folder already is, and on where any is not")
    func alreadyThere() {
        let fromTop = MoveDestinations(movingFoldersAt: ["A", "B"])
        #expect(!fromTop.canMove(into: ""))
        #expect(fromTop.canMove(into: "C"))
        #expect(fromTop.canMove(into: "C/D"))
        #expect(!fromTop.canMove(into: "A"))

        let mixed = MoveDestinations(movingFoldersAt: ["A", "C/B"])
        #expect(mixed.canMove(into: ""))
        #expect(mixed.canMove(into: "C"))
    }

    @Test("Locked books count only where they lie: they never keep a folder from being a destination")
    func lockedBooks() {
        let books = MoveDestinations(movingFoldersAt: [], booksIn: ["작가", "작가"])
        #expect(!books.canMove(into: "작가"))
        #expect(!books.canMove(into: "작가".decomposedStringWithCanonicalMapping))
        #expect(books.canMove(into: ""))
        #expect(books.canMove(into: "작가/별빛"))
        #expect(books.canHold("작가"))

        // A book at the top and a folder already at the top: nothing would change there.
        let mixed = MoveDestinations(movingFoldersAt: ["별빛"], booksIn: [""])
        #expect(!mixed.canMove(into: ""))
        #expect(mixed.canMove(into: "작가"))
        #expect(!mixed.canHold("별빛/1권"))

        // Books from two folders: wherever one of them goes, something moves.
        let spread = MoveDestinations(movingFoldersAt: [], booksIn: ["A", "B"])
        #expect(spread.canMove(into: "A"))
        #expect(spread.canMove(into: "B"))
    }

    @Test("Nothing to move moves nothing")
    func empty() {
        let destinations = MoveDestinations(movingFoldersAt: [])
        #expect(destinations.canHold("A"))
        #expect(!destinations.canMove(into: ""))
        #expect(!destinations.canMove(into: "A"))
    }
}
