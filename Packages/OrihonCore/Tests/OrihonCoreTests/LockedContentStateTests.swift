import Foundation
import Testing
@testable import OrihonCore

@Suite("Locked book keys and IDs")
struct LockedBookKeyTests {
    let itemID = UUID()

    @Test func anIDCarriesTheItemAndTheDirectoryAndReadsBack() {
        let key = LockedBookKey(itemID: itemID, directory: "Chapter 01/Extras")
        let id = BookID.locked(key)
        #expect(id == "vault:\(itemID.uuidString)/Chapter 01/Extras")
        #expect(BookID.lockedKey(of: id) == key)
        #expect(BookID.isLocked(id))
    }

    @Test func theItemsTopFolderHasTheEmptyDirectory() {
        let key = LockedBookKey(itemID: itemID, directory: "")
        #expect(BookID.lockedKey(of: BookID.locked(key)) == key)
    }

    /// Builds before the vault kept a record named a locked book by its first file's index.
    @Test func legacyIDsAreRecognizedButAreNotKeys() {
        let legacy = "vault:\(itemID.uuidString):12"
        #expect(BookID.isLocked(legacy))
        #expect(BookID.lockedKey(of: legacy) == nil)
        let parsed = BookID.legacyLockedBook(of: legacy)
        #expect(parsed?.itemID == itemID)
        #expect(parsed?.firstFileIndex == 12)
        #expect(BookID.legacyLockedBook(of: BookID.locked(LockedBookKey(itemID: itemID, directory: "12"))) == nil)
        #expect(BookID.legacyLockedBook(of: "vault:not-a-uuid:3") == nil)
        #expect(BookID.legacyLockedBook(of: "vault:\(itemID.uuidString):") == nil)
        #expect(BookID.legacyLockedBook(of: "vault:\(itemID.uuidString):-1") == nil)
    }

    @Test func folderIDsAreNotLocked() {
        #expect(!BookID.isLocked("folder:vault:\(itemID.uuidString)/x"))
        #expect(BookID.lockedKey(of: "folder:Series") == nil)
        #expect(BookID.lockedKey(of: "vault:not-a-uuid/x") == nil)
    }

    @Test func aDirectoryContainsItselfAndWhatIsBelowItButNotASiblingSharingItsStart() {
        let vol1 = LockedBookKey(itemID: itemID, directory: "Vol 1")
        #expect(vol1.contains(vol1))
        #expect(vol1.contains(LockedBookKey(itemID: itemID, directory: "Vol 1/Extras")))
        #expect(!vol1.contains(LockedBookKey(itemID: itemID, directory: "Vol 10")))
        #expect(!vol1.contains(LockedBookKey(itemID: itemID, directory: "Vol 1 Extras")))
        #expect(!vol1.contains(LockedBookKey(itemID: UUID(), directory: "Vol 1")))
        let top = LockedBookKey(itemID: itemID, directory: "")
        #expect(top.contains(vol1))
        #expect(top.contains(top))
    }
}

@Suite("State kept for locked content")
struct LockedContentStateTests {
    let itemID = UUID()
    var top: LockedBookKey { LockedBookKey(itemID: itemID, directory: "") }
    var chapter: LockedBookKey { LockedBookKey(itemID: itemID, directory: "Chapter 01") }
    static func day(_ number: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(number) * 86_400) }

    @Test func settingsComeBackAndOpeningsAreDated() {
        var state = LockedContentState()
        #expect(state.settings(for: chapter) == nil)
        var settings = BookSettings()
        settings.lastPage = 4
        settings.direction = .leftToRight
        state.save(settings, for: chapter)
        #expect(state.settings(for: chapter) == settings)
        state.recordOpening(of: chapter, at: Self.day(3))
        settings.lastOpened = Self.day(3)
        #expect(state.settings(for: chapter) == settings)
        #expect(state.lastRead(chapter) == Self.day(3))
        #expect(state.lastRead(top) == nil)
    }

    @Test("What is remembered of a book deleted from a locked folder goes; the rest of that folder's stays")
    func deletedBooksAreForgotten() {
        let other = UUID()
        let volume1 = LockedBookKey(itemID: itemID, directory: "Series/Vol 1")
        let volume2 = LockedBookKey(itemID: itemID, directory: "Series/Vol 2")
        let series = LockedBookKey(itemID: itemID, directory: "Series")
        let extras = LockedBookKey(itemID: itemID, directory: "Extras")
        let elsewhere = LockedBookKey(itemID: other, directory: "Series/Vol 1")
        var state = LockedContentState()
        for book in [volume1, volume2, elsewhere] {
            state.recordOpening(of: book, at: Self.day(1))
            state.addFavorite(book, at: Self.day(1))
            state.setPlace("Shown here", for: book)
        }
        // A locked shelf can be a favorite as well as a book: here the series and a folder of extras.
        state.addFavorite(series, at: Self.day(2))
        state.addFavorite(extras, at: Self.day(2))
        state.recordOrigin(of: itemID, lockedFromFolderAt: "Comics/Series")

        // Volume 1 and the only book of the extras are deleted; volume 2 is left.
        state.removeBooks([volume1, LockedBookKey(itemID: itemID, directory: "Extras/One")], leaving: [volume2])

        #expect(state.settings(for: volume1) == nil && !state.isFavorite(volume1) && state.places[volume1] == nil)
        #expect(state.settings(for: volume2) != nil && state.isFavorite(volume2) && state.places[volume2] == "Shown here")
        // The series still holds a book and stays a favorite; the extras hold none.
        #expect(state.isFavorite(series))
        #expect(!state.isFavorite(extras))
        // Another locked folder with a book of the same path is not touched, and the folder the
        // item came from is kept for when its lock is removed.
        #expect(state.settings(for: elsewhere) != nil && state.isFavorite(elsewhere) && state.places[elsewhere] == "Shown here")
        #expect(state.origin(of: itemID) == "Comics")
    }

    /// As for visible books, an entry without a date was opened long ago.
    @Test func anEntryWithoutADateCountsAsReadLongAgo() {
        var state = LockedContentState()
        state.save(BookSettings(), for: top)
        #expect(state.lastRead(top) == .distantPast)
    }

    /// As for visible books: an unread entry has no date, and opening clears the mark.
    @Test func anUnreadEntryCountsAsNeverReadUntilOpenedAgain() {
        var state = LockedContentState()
        var settings = BookSettings()
        settings.lastPage = 6
        settings.direction = .leftToRight
        state.save(settings, for: chapter)
        state.recordOpening(of: chapter, at: Self.day(3))
        settings.markUnread()
        state.save(settings, for: chapter)
        #expect(state.lastRead(chapter) == nil)
        #expect(state.settings(for: chapter)?.direction == .leftToRight)
        state.recordOpening(of: chapter, at: Self.day(5))
        #expect(state.lastRead(chapter) == Self.day(5))
        #expect(state.settings(for: chapter)?.isUnread == false)
        #expect(state.settings(for: chapter)?.lastPage == 0)
    }

    /// The mark is kept in the record, so an unread locked book is still unread at the next unlock.
    @Test func theUnreadMarkSurvivesTheRecord() throws {
        var state = LockedContentState()
        var settings = BookSettings()
        settings.markUnread()
        state.save(settings, for: chapter)
        let read = try LockedContentState(record: state.record())
        #expect(read.settings(for: chapter)?.isUnread == true)
        #expect(read.lastRead(chapter) == nil)
    }

    @Test func favoritesKeepTheTimeTheyWereFirstAdded() {
        var state = LockedContentState()
        state.addFavorite(chapter, at: Self.day(2))
        state.addFavorite(chapter, at: Self.day(5))
        #expect(state.isFavorite(chapter))
        #expect(state.favorites == [chapter: Self.day(2)])
        state.removeFavorite(chapter)
        #expect(!state.isFavorite(chapter))
        #expect(state.favorites.isEmpty)
    }

    @Test func removingItemsForgetsEverythingAboutThemAndNothingElse() {
        let other = LockedBookKey(itemID: UUID(), directory: "")
        var state = LockedContentState()
        state.save(BookSettings(), for: chapter)
        state.addFavorite(top, at: Self.day(1))
        state.save(BookSettings(), for: other)
        state.addFavorite(other, at: Self.day(2))
        #expect(state.itemIDs == [itemID, other.itemID])

        var deleted = state
        deleted.removeItems([itemID])
        #expect(deleted.books.keys.sorted { $0.directory < $1.directory } == [other])
        #expect(deleted.favorites == [other: Self.day(2)])

        var pruned = state
        pruned.removeItems(notIn: [other.itemID])
        #expect(pruned == deleted)
    }

    // MARK: Where a locked folder was taken from

    /// A folder locked inside a shelf goes back to that shelf; one at the top of Documents has
    /// nothing to remember.
    @Test func lockingAFolderRemembersTheFolderItLayIn() {
        let nested = UUID(), deeper = UUID(), atTop = UUID()
        var state = LockedContentState()
        state.takeIn(lockOfFolderAt: "Comic/Title", intoItem: nested, bookDirectories: [""], visible: VisibleBookState())
        state.takeIn(lockOfFolderAt: "Comic/_작가/김하늘", intoItem: deeper, bookDirectories: [], visible: VisibleBookState())
        state.takeIn(lockOfFolderAt: "Title", intoItem: atTop, bookDirectories: [""], visible: VisibleBookState())

        #expect(state.origin(of: nested) == "Comic")
        #expect(state.origin(of: deeper) == "Comic/_작가")
        #expect(state.origin(of: atTop) == nil)
        #expect(state.origin(of: UUID()) == nil)
        #expect(state.origins.count == 2)
    }

    /// The folder a locked folder lay in is all that is remembered about it until a book in it is
    /// read; the item must still count as remembered, or the next pruning would not know it.
    @Test func anItemWithOnlyAnOriginIsStillAnItemAndIsForgottenWithIt() {
        let nested = UUID(), other = UUID()
        var state = LockedContentState()
        state.recordOrigin(of: nested, lockedFromFolderAt: "Comic/Title")
        state.recordOrigin(of: other, lockedFromFolderAt: "Shelf/Other")
        #expect(state.itemIDs == [nested, other])

        var pruned = state
        pruned.removeItems(notIn: [other])
        #expect(pruned.origins == [other: "Shelf"])

        // Removing a lock gives everything back and forgets where the folder was.
        var unlocked = state
        _ = unlocked.giveBack(item: nested, restoredAt: "Comic/Title")
        #expect(unlocked.origin(of: nested) == nil)
        #expect(unlocked.origin(of: other) == "Shelf")
    }

    /// Locking the same place again, as after a lock was removed, replaces what was remembered.
    @Test func anOriginIsReplacedNotKeptWhenTheItemIsRecordedAgain() {
        let item = UUID()
        var state = LockedContentState()
        state.recordOrigin(of: item, lockedFromFolderAt: "Comic/Title")
        state.recordOrigin(of: item, lockedFromFolderAt: "Title")
        #expect(state.origins.isEmpty)
    }

    @Test func originsSurviveTheRecordAndARecordWithoutThemStillReads() throws {
        let nested = UUID()
        var state = LockedContentState()
        state.save(BookSettings(), for: chapter)
        state.recordOrigin(of: nested, lockedFromFolderAt: "만화/제목")
        state.recordOrigin(of: itemID, lockedFromFolderAt: "Comic/_작가/김하늘")
        let record = try state.record()
        #expect(try LockedContentState(record: record) == state)
        // The same bytes whichever order they were recorded in.
        var reordered = LockedContentState()
        reordered.recordOrigin(of: itemID, lockedFromFolderAt: "Comic/_작가/김하늘")
        reordered.recordOrigin(of: nested, lockedFromFolderAt: "만화/제목")
        reordered.save(BookSettings(), for: chapter)
        #expect(try reordered.record() == record)

        // A record from before origins were kept has no such field, and one with no origins is
        // written without it, byte for byte as before.
        var plain = LockedContentState()
        plain.save(BookSettings(), for: chapter)
        let plainObject = try #require(JSONSerialization.jsonObject(with: plain.record()) as? [String: Any])
        #expect(plainObject["origins"] == nil)
        #expect(Set(plainObject.keys) == ["formatVersion", "books", "favorites"])
        #expect(try LockedContentState(record: plain.record()).origins.isEmpty)
        #expect(try JSONSerialization.jsonObject(with: record) as? [String: Any] != nil)
    }

    // MARK: The record

    @Test func theRecordRoundTrips() throws {
        var state = LockedContentState()
        var settings = BookSettings()
        settings.lastPage = 9
        settings.coverStandsAlone = false
        settings.layout = .double
        settings.lastOpened = Self.day(7)
        state.save(settings, for: chapter)
        state.save(BookSettings(), for: LockedBookKey(itemID: itemID, directory: "바다의 노래/1권"))
        state.addFavorite(top, at: Self.day(4))
        #expect(try LockedContentState(record: state.record()) == state)
        #expect(try LockedContentState(record: LockedContentState().record()) == LockedContentState())
    }

    /// The same state always gives the same bytes, so an unchanged state never looks changed.
    @Test func theRecordIsTheSameForTheSameState() throws {
        var first = LockedContentState()
        var second = LockedContentState()
        let keys = (0..<20).map { LockedBookKey(itemID: itemID, directory: "Chapter \($0)") }
        for key in keys { first.save(BookSettings(), for: key) }
        for key in keys.reversed() { second.save(BookSettings(), for: key) }
        #expect(try first.record() == second.record())
    }

    @Test func theRecordSaysWhichFormatItIs() throws {
        let object = try JSONSerialization.jsonObject(with: LockedContentState().record()) as? [String: Any]
        #expect(object?["formatVersion"] as? Int == LockedContentState.currentFormatVersion)
    }

    /// A record from a newer version is not read as empty, so it is never overwritten by mistake.
    @Test func aNewerFormatIsReportedAsSuch() throws {
        let newer = Data(#"{"formatVersion": 99, "books": [], "favorites": []}"#.utf8)
        #expect(throws: LockedContentState.RecordError.newerFormat) { try LockedContentState(record: newer) }
    }

    @Test func somethingElseIsUnreadable() {
        for bytes in [Data(), Data("not json".utf8), Data(#"{"books": 3}"#.utf8), Data(#"[1, 2]"#.utf8)] {
            #expect(throws: LockedContentState.RecordError.unreadable) { try LockedContentState(record: bytes) }
        }
    }

    /// Settings decode field by field, as visible books' do.
    @Test func aBookEntryWithAnUnknownValueStillReads() throws {
        let record = Data("""
        {"formatVersion": 1,
         "books": [{"item": "\(itemID.uuidString)", "directory": "", "settings": {"lastPage": 3, "direction": "sideways"}}],
         "favorites": [{"item": "\(itemID.uuidString)", "directory": "Chapter 01", "added": 0, "future": true}]}
        """.utf8)
        let state = try LockedContentState(record: record)
        var expected = BookSettings()
        expected.lastPage = 3
        #expect(state.settings(for: top) == expected)
        #expect(state.favorites == [chapter: Date(timeIntervalSinceReferenceDate: 0)])
    }
}

@Suite("Moving state in and out of the vault")
struct LockTransferTests {
    let itemID = UUID()
    static func day(_ number: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(number) * 86_400) }

    func settings(page: Int) -> BookSettings {
        var settings = BookSettings()
        settings.lastPage = page
        return settings
    }

    /// "Shelf/Series" holds its own pages and two chapters; "Notes" has nothing to read.
    var seriesBooks: Set<String> { ["", "Chapter 01", "Chapter 02"] }

    var visible: VisibleBookState {
        VisibleBookState(
            settings: [
                "folder:Shelf/Series": settings(page: 1),
                "folder:Shelf/Series/Chapter 01": settings(page: 2),
                "folder:Shelf/Series/Notes": settings(page: 3),
                "folder:Shelf/Series 2": settings(page: 4),
                "folder:Shelf": settings(page: 5),
            ],
            favorites: [
                FavoriteEntry(bookID: "folder:Other", added: Self.day(1)),
                FavoriteEntry(bookID: "folder:Shelf/Series", added: Self.day(2)),
                FavoriteEntry(bookID: "folder:Shelf/Series/Chapter 02", added: Self.day(3)),
                FavoriteEntry(bookID: "folder:Shelf/Series 2", added: Self.day(4)),
            ])
    }

    func key(_ directory: String) -> LockedBookKey {
        LockedBookKey(itemID: itemID, directory: directory)
    }

    @Test func lockingTakesInTheFolderAndEverythingBelowIt() {
        var state = LockedContentState()
        state.takeIn(lockOfFolderAt: "Shelf/Series", intoItem: itemID, bookDirectories: seriesBooks, visible: visible)
        // A settings entry of something that is not a book has nothing to describe.
        #expect(state.books == [key(""): settings(page: 1), key("Chapter 01"): settings(page: 2)])
        // A favorite keeps the time it was added, so it keeps its place in Favorites.
        #expect(state.favorites == [key(""): Self.day(2), key("Chapter 02"): Self.day(3)])
    }

    /// Locking "Vol 1" must not take "Vol 10" or "Vol 1 Extras" with it.
    @Test func aSiblingSharingTheFoldersStartIsLeftAlone() {
        let visible = VisibleBookState(
            settings: ["folder:Vol 1": settings(page: 1), "folder:Vol 10": settings(page: 2), "folder:Vol 1 Extras": settings(page: 3)],
            favorites: [
                FavoriteEntry(bookID: "folder:Vol 10", added: Self.day(1)),
                FavoriteEntry(bookID: "folder:Vol 1", added: Self.day(2)),
                FavoriteEntry(bookID: "folder:Vol 1 Extras/A", added: Self.day(3)),
            ])
        var state = LockedContentState()
        state.takeIn(lockOfFolderAt: "Vol 1", intoItem: itemID, bookDirectories: [""], visible: visible)
        #expect(state.books == [key(""): settings(page: 1)])
        #expect(state.favorites == [key(""): Self.day(2)])
    }

    @Test func removingTheLockGivesEverythingBackAtTheRestoredPathAndForgetsTheItem() {
        var state = LockedContentState()
        state.takeIn(lockOfFolderAt: "Shelf/Series", intoItem: itemID, bookDirectories: seriesBooks, visible: visible)
        let otherItem = LockedBookKey(itemID: UUID(), directory: "")
        state.save(settings(page: 8), for: otherItem)
        // Restored at the top of Documents, under another name because "Series" was taken.
        let back = state.giveBack(item: itemID, restoredAt: "Series 2")
        #expect(back.settings == ["folder:Series 2": settings(page: 1), "folder:Series 2/Chapter 01": settings(page: 2)])
        #expect(Set(back.favorites) == [
            FavoriteEntry(bookID: "folder:Series 2", added: Self.day(2)),
            FavoriteEntry(bookID: "folder:Series 2/Chapter 02", added: Self.day(3)),
        ])
        #expect(state.itemIDs == [otherItem.itemID])
        #expect(state.settings(for: otherItem) == settings(page: 8))
    }

    /// "Title" was taken, so the vault restored it as "Title 2"; a chapter's place follows it.
    @Test func aRestoredFolderWithANewNameCarriesItsState() {
        var state = LockedContentState()
        state.save(settings(page: 6), for: key("Chapter 01"))
        state.addFavorite(key(""), at: Self.day(9))
        let back = state.giveBack(item: itemID, restoredAt: "Title 2")
        #expect(back == VisibleBookState(
            settings: ["folder:Title 2/Chapter 01": settings(page: 6)],
            favorites: [FavoriteEntry(bookID: "folder:Title 2", added: Self.day(9))]))
        #expect(state == LockedContentState())
    }

    @Test func givingBackAnItemWithNoStateGivesNothing() {
        var state = LockedContentState()
        #expect(state.giveBack(item: itemID, restoredAt: "Series") == VisibleBookState())
    }

    @Test func lockingAndUnlockingInPlaceComesBackTheSame() {
        var state = LockedContentState()
        let inside = VisibleBookState(
            settings: visible.settings.filter { BookID.isFolderBook($0.key, atOrBelow: "Shelf/Series") && !$0.key.hasSuffix("Notes") },
            favorites: visible.favorites.filter { BookID.isFolderBook($0.bookID, atOrBelow: "Shelf/Series") })
        state.takeIn(lockOfFolderAt: "Shelf/Series", intoItem: itemID, bookDirectories: seriesBooks, visible: visible)
        #expect(state.giveBack(item: itemID, restoredAt: "Shelf/Series") == inside)
    }
}
