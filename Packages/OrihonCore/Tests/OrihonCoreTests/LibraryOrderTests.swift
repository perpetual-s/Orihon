import Foundation
import Testing
@testable import OrihonCore

@Suite("Library order")
struct LibraryOrderTests {
    /// A stand-in for a listed folder: its name rank is its place in the array, as in a listing.
    struct Item: Equatable {
        let name: String
        var date: Date?
        var lastRead: Date?
    }

    static func day(_ number: Int) -> Date {
        Date(timeIntervalSince1970: TimeInterval(number) * 86_400)
    }

    // Already in natural name order, as a folder listing is.
    let items = [
        Item(name: "A", date: day(3), lastRead: nil),
        Item(name: "B", date: day(1), lastRead: day(10)),
        Item(name: "C", date: nil, lastRead: nil),
        Item(name: "D", date: day(3), lastRead: day(20)),
        Item(name: "E", date: day(2), lastRead: .distantPast),
    ]

    func sorted(_ order: LibraryOrder) -> [String] {
        order.sorted(Array(items.enumerated())) { indexed in
            LibrarySortKeys(nameRank: indexed.offset, addedRank: 4 - indexed.offset, date: indexed.element.date, lastRead: indexed.element.lastRead)
        }.map(\.element.name)
    }

    @Test func nameOrderFollowsTheListingEitherWay() {
        #expect(sorted(LibraryOrder(key: .name, ascending: true)) == ["A", "B", "C", "D", "E"])
        #expect(sorted(LibraryOrder(key: .name, ascending: false)) == ["E", "D", "C", "B", "A"])
    }

    /// Equal dates fall back to name order, and a folder whose date could not be read goes last.
    @Test func dateOrderBreaksTiesByNameAndPutsUndatedLast() {
        #expect(sorted(LibraryOrder(key: .date, ascending: false)) == ["A", "D", "E", "B", "C"])
        #expect(sorted(LibraryOrder(key: .date, ascending: true)) == ["B", "E", "A", "D", "C"])
    }

    /// Books never read come after those that were, by name, whichever way round; an entry
    /// from before openings were dated sorts as read long ago.
    @Test func recentlyReadPutsNeverReadLastByName() {
        #expect(sorted(LibraryOrder(key: .lastRead, ascending: false)) == ["D", "B", "E", "A", "C"])
        #expect(sorted(LibraryOrder(key: .lastRead, ascending: true)) == ["E", "B", "D", "A", "C"])
    }

    @Test func addedOrderUsesItsOwnRank() {
        #expect(sorted(LibraryOrder(key: .added, ascending: true)) == ["E", "D", "C", "B", "A"])
        #expect(sorted(LibraryOrder(key: .added, ascending: false)) == ["A", "B", "C", "D", "E"])
    }

    @Test func eachKeyStartsInItsNaturalDirection() {
        #expect(LibraryOrder(key: .name) == LibraryOrder(key: .name, ascending: true))
        #expect(LibraryOrder(key: .date) == LibraryOrder(key: .date, ascending: false))
        #expect(LibraryOrder(key: .lastRead) == LibraryOrder(key: .lastRead, ascending: false))
        #expect(LibraryOrder(key: .added) == LibraryOrder(key: .added, ascending: true))
        #expect(LibraryOrder.libraryDefault == LibraryOrder(key: .name, ascending: true))
        #expect(LibraryOrder.favoritesDefault == LibraryOrder(key: .added, ascending: true))
    }

    @Test func storedFormRoundTrips() {
        for key in LibraryOrder.Key.allCases {
            for ascending in [true, false] {
                let order = LibraryOrder(key: key, ascending: ascending)
                #expect(LibraryOrder(rawValue: order.rawValue) == order)
            }
        }
        #expect(LibraryOrder(key: .date, ascending: false).rawValue == "date.descending")
    }

    /// A value written by a later version, or damaged, falls back to the caller's default.
    @Test func unknownStoredFormsAreRejected() {
        for raw in ["", "date", "size.ascending", "date.sideways", "date.ascending.extra", ".ascending"] {
            #expect(LibraryOrder(rawValue: raw) == nil, "\(raw)")
        }
    }

    @Test func nameRanksAreNaturalOrderPositions() {
        #expect(LibraryOrder.nameRanks(of: ["Vol 10", "Vol 2", "Vol 1"]) == [2, 1, 0])
        #expect(LibraryOrder.nameRanks(of: []) == [])
    }

    @Test func sortingIsTheSameWhateverTheInputOrder() {
        let order = LibraryOrder(key: .date, ascending: false)
        let keyed = items.enumerated().map { (rank: $0.offset, item: $0.element) }
        let expected = order.sorted(keyed) { LibrarySortKeys(nameRank: $0.rank, addedRank: $0.rank, date: $0.item.date, lastRead: nil) }.map(\.item)
        for _ in 0..<20 {
            let shuffled = order.sorted(keyed.shuffled()) { LibrarySortKeys(nameRank: $0.rank, addedRank: $0.rank, date: $0.item.date, lastRead: nil) }
            #expect(shuffled.map(\.item) == expected)
        }
    }
}
