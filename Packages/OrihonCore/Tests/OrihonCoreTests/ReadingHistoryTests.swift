import Foundation
import Testing
@testable import OrihonCore

@Suite("Reading history")
struct ReadingHistoryTests {
    static func day(_ number: Int) -> Date {
        Date(timeIntervalSince1970: TimeInterval(number) * 86_400)
    }

    @Test func aBookCountsItsOwnLastOpening() {
        let history = ReadingHistory(lastOpened: ["folder:Vol 1": Self.day(3)])
        #expect(history.lastRead(atOrBelow: "Vol 1") == Self.day(3))
        #expect(history.lastRead(atOrBelow: "Vol 2") == nil)
    }

    /// A series sorts by the chapter read most recently.
    @Test func aFolderCountsTheMostRecentBookBelowIt() {
        let history = ReadingHistory(lastOpened: [
            "folder:Series/Ch 1": Self.day(5),
            "folder:Series/Ch 2": Self.day(9),
            "folder:Author/Series/Vol 1": Self.day(2),
            "folder:Author/Other/Vol 1": Self.day(7),
            "folder:Author": Self.day(1),
        ])
        #expect(history.lastRead(atOrBelow: "Series") == Self.day(9))
        #expect(history.lastRead(atOrBelow: "Series/Ch 1") == Self.day(5))
        #expect(history.lastRead(atOrBelow: "Author") == Self.day(7))
        #expect(history.lastRead(atOrBelow: "Author/Series") == Self.day(2))
    }

    /// "Vol 1" must not take the date of "Vol 10" just because the names start alike.
    @Test func aSiblingSharingAPrefixDoesNotCount() {
        let history = ReadingHistory(lastOpened: ["folder:Vol 10": Self.day(4), "folder:Vol 1 Extras/A": Self.day(6)])
        #expect(history.lastRead(atOrBelow: "Vol 1") == nil)
        #expect(history.lastRead(atOrBelow: "Vol 1 Extras") == Self.day(6))
    }

    /// Locked books' dates come from the vault's record, never from here.
    @Test func aLockedBookNeverCountsAsAFolder() {
        let lockedID = BookID.locked(LockedBookKey(itemID: UUID(), directory: ""))
        let history = ReadingHistory(lastOpened: [lockedID: Self.day(8)])
        #expect(history.lastRead(atOrBelow: "") == nil)
    }

    /// Pages lying loose at the top of Documents are the book with the empty path.
    @Test func loosePagesAtTheTopAreTheirOwnBook() {
        let history = ReadingHistory(lastOpened: ["folder:": Self.day(2), "folder:Vol 1": Self.day(5)])
        #expect(history.lastRead(atOrBelow: "") == Self.day(2))
        #expect(history.lastRead(atOrBelow: "Vol 1") == Self.day(5))
    }

    @Test func theSameResultWhateverOrderTheEntriesArrive() {
        let dates = (0..<30).map { ("folder:S/Ch \($0)", Self.day($0)) }
        for _ in 0..<10 {
            let history = ReadingHistory(lastOpened: Dictionary(uniqueKeysWithValues: dates.shuffled()))
            #expect(history.lastRead(atOrBelow: "S") == Self.day(29))
        }
    }
}
