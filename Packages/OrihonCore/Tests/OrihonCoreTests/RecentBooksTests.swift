import Foundation
import Testing
@testable import OrihonCore

@Suite("Recently read books")
struct RecentBooksTests {
    static func day(_ number: Int) -> Date {
        Date(timeIntervalSince1970: TimeInterval(number) * 86_400)
    }

    @Test func newestFirst() {
        let dates = ["folder:A": Self.day(2), "folder:B/Vol 1": Self.day(9), "folder:C": Self.day(5)]
        #expect(RecentBooks.mostRecent(dates) == ["folder:B/Vol 1", "folder:C", "folder:A"])
    }

    /// Only the most recent are kept.
    @Test func atMostTheLimitAndTheNewestOfThem() {
        let dates = Dictionary(uniqueKeysWithValues: (0..<150).map { ("folder:Vol \($0)", Self.day($0)) })
        let recent = RecentBooks.mostRecent(dates)
        #expect(recent.count == RecentBooks.limit)
        #expect(RecentBooks.limit == 100)
        #expect(recent.first == "folder:Vol 149")
        #expect(recent.last == "folder:Vol 50")
        #expect(RecentBooks.mostRecent(dates, limit: 3) == ["folder:Vol 149", "folder:Vol 148", "folder:Vol 147"])
        #expect(RecentBooks.mostRecent(dates, limit: 0).isEmpty)
    }

    /// Entries of books that are gone are passed over and do not use up the limit.
    @Test func entriesWithNoBookDoNotCrowdOutOlderBooks() {
        let dates = Dictionary(uniqueKeysWithValues: (0..<150).map { ("folder:Vol \($0)", Self.day($0)) })
        // The 120 most recently opened were deleted since.
        let found = RecentBooks.mostRecent(dates) { bookID, date in
            date < Self.day(30) ? bookID : nil
        }
        #expect(found.count == 30)
        #expect(found.first == "folder:Vol 29")
        #expect(found.last == "folder:Vol 0")
    }

    /// Nothing is looked up once enough books are found.
    @Test func lookingUpStopsAtTheLimit() {
        let dates = Dictionary(uniqueKeysWithValues: (0..<50).map { ("folder:Vol \($0)", Self.day($0)) })
        var asked: [String] = []
        let found = RecentBooks.mostRecent(dates, limit: 3) { bookID, _ in
            asked.append(bookID)
            // Every other entry has no book.
            return asked.count.isMultiple(of: 2) ? bookID : nil
        }
        #expect(found == ["folder:Vol 48", "folder:Vol 46", "folder:Vol 44"])
        #expect(asked.count == 6)
        #expect(RecentBooks.mostRecent(dates, limit: 0) { bookID, _ in bookID }.isEmpty)
    }

    /// However many entries have no book, only so many are tried.
    @Test func lookingUpGivesUpAfterTheTries() {
        let dates = Dictionary(uniqueKeysWithValues: (0..<50).map { ("folder:Vol \($0)", Self.day($0)) })
        var asked = 0
        let found = RecentBooks.mostRecent(dates, tries: 10) { bookID, date -> String? in
            asked += 1
            return date < Self.day(5) ? bookID : nil
        }
        #expect(found.isEmpty)
        #expect(asked == 10)
        #expect(RecentBooks.triesLimit == 1_000)
    }

    /// Each book comes with the date it was found under.
    @Test func findIsGivenEachEntrysDate() {
        let dates = ["folder:A": Self.day(2), "folder:B": Self.day(9)]
        let found = RecentBooks.mostRecent(dates) { bookID, date in "\(bookID) \(Int(date.timeIntervalSince1970 / 86_400))" }
        #expect(found == ["folder:B 9", "folder:A 2"])
    }

    /// Entries from before openings were dated were opened long ago: after every dated one.
    @Test func undatedEntriesComeLast() {
        let dates = ["folder:Old": Date.distantPast, "folder:New": Self.day(1), "folder:Older": .distantPast]
        #expect(RecentBooks.mostRecent(dates) == ["folder:New", "folder:Old", "folder:Older"])
    }

    @Test func equalDatesFallInOrderOfIDEveryTime() {
        let pairs = (0..<30).map { ("folder:Ch \($0)", Self.day($0 % 3)) }
        let expected = RecentBooks.mostRecent(Dictionary(uniqueKeysWithValues: pairs))
        #expect(Array(expected.prefix(3)) == ["folder:Ch 11", "folder:Ch 14", "folder:Ch 17"])
        for _ in 0..<20 {
            #expect(RecentBooks.mostRecent(Dictionary(uniqueKeysWithValues: pairs.shuffled())) == expected)
        }
    }

    /// A book marked unread has no date, as visible and as locked, so it is never listed.
    @Test func unreadBooksAreLeftOut() throws {
        let defaults = try ScratchDefaults()
        let store = BookSettingsStore(defaults: defaults.defaults, lockedBooks: LockedBookSettingsRoute())
        store.recordOpening(ofBookID: "folder:Read", at: Self.day(1))
        store.recordOpening(ofBookID: "folder:Unread", at: Self.day(2))
        store.markUnread(bookID: "folder:Unread")
        #expect(RecentBooks.mostRecent(store.lastOpenedDates()) == ["folder:Read"])

        let itemID = UUID()
        let read = LockedBookKey(itemID: itemID, directory: "Read")
        let unread = LockedBookKey(itemID: itemID, directory: "Unread")
        var state = LockedContentState()
        state.recordOpening(of: read, at: Self.day(3))
        state.recordOpening(of: unread, at: Self.day(4))
        var settings = try #require(state.settings(for: unread))
        settings.markUnread()
        state.save(settings, for: unread)
        #expect(RecentBooks.lockedDates(of: [read, unread], in: state) == [BookID.locked(read): Self.day(3)])
    }

    /// The record can remember a directory the vault no longer lists as a book; only listed
    /// books, opened at least once, are dated.
    @Test func onlyListedLockedBooksThatWereOpenedAreDated() {
        let itemID = UUID()
        let listed = LockedBookKey(itemID: itemID, directory: "Vol 1")
        let neverOpened = LockedBookKey(itemID: itemID, directory: "Vol 2")
        let gone = LockedBookKey(itemID: itemID, directory: "Removed")
        var state = LockedContentState()
        state.recordOpening(of: listed, at: Self.day(2))
        state.recordOpening(of: gone, at: Self.day(5))
        state.save(BookSettings(), for: LockedBookKey(itemID: itemID, directory: "Undated"))
        let dates = RecentBooks.lockedDates(
            of: [listed, neverOpened, LockedBookKey(itemID: itemID, directory: "Undated")], in: state)
        #expect(dates == [
            BookID.locked(listed): Self.day(2),
            BookID.locked(LockedBookKey(itemID: itemID, directory: "Undated")): .distantPast,
        ])
    }

    /// Visible and locked books are one list by date, as the tab merges them while the vault is
    /// open, and the cap applies to the merged list.
    @Test func visibleAndLockedBooksMergeByDate() {
        let itemID = UUID()
        let lockedNew = LockedBookKey(itemID: itemID, directory: "")
        let lockedOld = LockedBookKey(itemID: itemID, directory: "Extras")
        var state = LockedContentState()
        state.recordOpening(of: lockedNew, at: Self.day(8))
        state.recordOpening(of: lockedOld, at: Self.day(1))
        let visible = ["folder:A": Self.day(9), "folder:B": Self.day(4), "folder:Legacy": .distantPast]
        let merged = visible.merging(RecentBooks.lockedDates(of: [lockedNew, lockedOld], in: state)) { first, _ in first }
        #expect(RecentBooks.mostRecent(merged) == [
            "folder:A", BookID.locked(lockedNew), "folder:B", BookID.locked(lockedOld), "folder:Legacy",
        ])
        #expect(RecentBooks.mostRecent(merged, limit: 2) == ["folder:A", BookID.locked(lockedNew)])
        // With the vault locked there is nothing to merge: the list is the visible books' alone.
        #expect(RecentBooks.mostRecent(visible) == ["folder:A", "folder:B", "folder:Legacy"])
    }
}
