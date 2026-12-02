import Foundation
import Testing
@testable import OrihonCore

@Suite("Book IDs")
struct BookIDTests {
    @Test func folderIDIsThePathBelowDocuments() {
        #expect(BookID.folder(relativePath: "Series/Chapter 01") == "folder:Series/Chapter 01")
    }

    @Test func aFolderMatchesItselfAndEverythingBelowIt() {
        #expect(BookID.isFolderBook("folder:Series", atOrBelow: "Series"))
        #expect(BookID.isFolderBook("folder:Series/Chapter 01", atOrBelow: "Series"))
        #expect(BookID.isFolderBook("folder:Series/Arc/Chapter 01", atOrBelow: "Series"))
    }

    /// Locking "Vol 1" must not wipe the settings of "Vol 10" or "Vol 1 Extras".
    @Test func aSiblingThatOnlySharesAPrefixDoesNotMatch() {
        #expect(!BookID.isFolderBook("folder:Vol 10", atOrBelow: "Vol 1"))
        #expect(!BookID.isFolderBook("folder:Vol 1 Extras/Chapter 01", atOrBelow: "Vol 1"))
        #expect(!BookID.isFolderBook("folder:Other/Vol 1", atOrBelow: "Vol 1"))
    }

    @Test func lockedIDsNeverMatchAFolder() {
        let id = BookID.locked(LockedBookKey(itemID: UUID(), directory: "vault"))
        #expect(!BookID.isFolderBook(id, atOrBelow: ""))
        #expect(!BookID.isFolderBook(id, atOrBelow: "vault"))
    }

    @Test func idsAreReadBackIntoTheirParts() {
        #expect(BookID.folderPath(of: "folder:Series/Chapter 01") == "Series/Chapter 01")
        #expect(BookID.folderPath(of: BookID.locked(LockedBookKey(itemID: UUID(), directory: "Series"))) == nil)
    }

    /// A folder just locked no longer exists, so its path can only be read from its spelling, and
    /// the shelves on the two tabs may spell Documents differently.
    @Test func aPathBelowDocumentsIsReadFromEitherSpellingWithoutTheDisk() {
        let spellings = ["/var/mobile/App/Documents", "/private/var/mobile/App/Documents"]
        #expect(BookID.relativePath(ofPath: "/private/var/mobile/App/Documents/Shelf/Vol 1", inDocumentsSpelled: spellings) == "Shelf/Vol 1")
        #expect(BookID.relativePath(ofPath: "/var/mobile/App/Documents/Shelf/Vol 1/", inDocumentsSpelled: spellings) == "Shelf/Vol 1")
        #expect(BookID.relativePath(ofPath: "/var/mobile/App/Documents", inDocumentsSpelled: spellings) == "")
        #expect(BookID.relativePath(ofPath: "/var/mobile/App/Documents 2/Vol 1", inDocumentsSpelled: spellings) == nil)
        #expect(BookID.relativePath(ofPath: "/elsewhere/Vol 1", inDocumentsSpelled: spellings) == nil)
    }

    @Test func documentsIsSpelledWithAndWithoutPrivate() throws {
        let documents = try TemporaryDirectory()
        let spellings = BookID.spellings(of: documents.url)
        let path = documents.url.standardizedFileURL.path
        let plain = path.hasPrefix("/private/") ? String(path.dropFirst("/private".count)) : path
        #expect(spellings.contains(plain))
        #expect(spellings.contains("/private" + plain))
        #expect(BookID.relativePath(ofPath: "/private" + plain + "/Vol 1", inDocumentsSpelled: spellings) == "Vol 1")
        #expect(BookID.relativePath(ofPath: plain + "/Vol 1", inDocumentsSpelled: spellings) == "Vol 1")
    }

    @Test func joiningAnEmptySubfolderIsTheFolderItself() {
        #expect(BookID.joined("Series", "") == "Series")
        #expect(BookID.joined("Series", "Chapter 01") == "Series/Chapter 01")
    }

    @Test func relativePathIsMeasuredBelowDocuments() throws {
        let documents = try TemporaryDirectory()
        let book = documents.url.appendingPathComponent("Series/Chapter 01", isDirectory: true)
        try FileManager.default.createDirectory(at: book, withIntermediateDirectories: true)
        #expect(BookID.relativePath(of: book, in: documents.url) == "Series/Chapter 01")
        #expect(BookID.relativePath(of: documents.url, in: documents.url) == "")
    }

    /// The container is listed as `/private/var/...` but reached as `/var/...`; both must give
    /// the same ID or a book's settings would be orphaned and survive a lock.
    @Test func relativePathIgnoresWhichSymlinkedSpellingWasUsed() throws {
        let documents = try TemporaryDirectory()
        try FileManager.default.createDirectory(
            at: documents.url.appendingPathComponent("Vol 1", isDirectory: true), withIntermediateDirectories: true)
        // On macOS and iOS `/var` is a symbolic link to `/private/var`, so the same directory
        // has two spellings.
        let plainPath = documents.url.path.hasPrefix("/private/")
            ? String(documents.url.path.dropFirst("/private".count))
            : documents.url.path
        let plain = URL(fileURLWithPath: plainPath, isDirectory: true)
        let viaPrivate = URL(fileURLWithPath: "/private" + plainPath, isDirectory: true)
        try #require(FileManager.default.fileExists(atPath: plain.path) && FileManager.default.fileExists(atPath: viaPrivate.path),
                     "the temporary directory is not reachable under both spellings here")
        #expect(BookID.relativePath(of: viaPrivate.appendingPathComponent("Vol 1"), in: plain) == "Vol 1")
        #expect(BookID.relativePath(of: plain.appendingPathComponent("Vol 1"), in: viaPrivate) == "Vol 1")
    }
}

@Suite("Book settings store")
struct BookSettingsStoreTests {
    @Test func aBookWithNoEntryHasTheDefaults() throws {
        let defaults = try ScratchDefaults()
        #expect(BookSettingsStore(defaults: defaults.defaults).settings(forBookID: "folder:A") == BookSettings())
    }

    /// The reader names a book by its resolved path, which Foundation spells decomposed; a
    /// listing names it as the folder is spelled on disk, usually composed. Hangul, and kana with
    /// voicing marks, differ between the two, and UserDefaults matches keys unit for unit.
    @Test func anEntryIsFoundUnderEitherSpellingOfItsBooksName() throws {
        let defaults = try ScratchDefaults()
        let store = BookSettingsStore(defaults: defaults.defaults)
        let composed = "folder:만화/가".precomposedStringWithCanonicalMapping
        let decomposed = composed.decomposedStringWithCanonicalMapping
        try #require(!composed.unicodeScalars.elementsEqual(decomposed.unicodeScalars))
        var settings = BookSettings()
        settings.lastPage = 7

        store.save(settings, forBookID: decomposed)

        #expect(store.savedSettings(forBookID: composed)?.lastPage == 7)
        #expect(store.savedSettings(forBookID: decomposed)?.lastPage == 7)
        #expect(store.markUnread(bookID: composed))
        #expect(store.savedSettings(forBookID: decomposed)?.isUnread == true)
        // One entry, whichever spelling saved it.
        store.recordOpening(ofBookID: composed, at: Date(timeIntervalSince1970: 5))
        #expect(defaults.keys.count == 1)
        #expect(store.lastOpenedDates().count == 1)
    }

    /// Entries that builds before the keys had one spelling saved under the other one are moved,
    /// so a place saved then still shows in the library.
    @Test func entriesSavedUnderTheOtherSpellingAreAdopted() throws {
        let defaults = try ScratchDefaults()
        let store = BookSettingsStore(defaults: defaults.defaults)
        let composed = "folder:만화/가".precomposedStringWithCanonicalMapping
        let decomposed = composed.decomposedStringWithCanonicalMapping
        var old = BookSettings()
        old.lastPage = 3
        old.lastOpened = Date(timeIntervalSince1970: 10)
        defaults.defaults.set(try PropertyListEncoder().encode(old), forKey: "book." + decomposed)
        var plain = BookSettings()
        plain.lastPage = 1
        defaults.defaults.set(try PropertyListEncoder().encode(plain), forKey: "book.folder:Vol 1")
        defaults.defaults.set("list", forKey: "display.layout")

        store.adoptOneSpellingForKeys()

        #expect(store.savedSettings(forBookID: composed)?.lastPage == 3)
        #expect(store.savedSettings(forBookID: "folder:Vol 1")?.lastPage == 1)
        #expect(defaults.keys.count == 3)
        #expect(defaults.keys.allSatisfy { $0.unicodeScalars.elementsEqual($0.precomposedStringWithCanonicalMapping.unicodeScalars) })
        #expect(defaults.defaults.string(forKey: "display.layout") == "list")
    }

    /// Both spellings can hold an entry: the reader saved under one, a mark from the library went
    /// to the other. The one opened more recently is the place the reader was really left.
    @Test func whereBothSpellingsHaveAnEntryTheOneOpenedLaterIsKept() throws {
        let defaults = try ScratchDefaults()
        let store = BookSettingsStore(defaults: defaults.defaults)
        let composed = "folder:가".precomposedStringWithCanonicalMapping
        let decomposed = composed.decomposedStringWithCanonicalMapping
        var earlier = BookSettings()
        earlier.lastPage = 2
        earlier.lastOpened = Date(timeIntervalSince1970: 10)
        var later = BookSettings()
        later.lastPage = 9
        later.lastOpened = Date(timeIntervalSince1970: 20)
        defaults.defaults.set(try PropertyListEncoder().encode(earlier), forKey: "book." + composed)
        defaults.defaults.set(try PropertyListEncoder().encode(later), forKey: "book." + decomposed)

        store.adoptOneSpellingForKeys()

        #expect(defaults.keys.count == 1)
        #expect(store.savedSettings(forBookID: composed)?.lastPage == 9)

        // And the other way round: the composed entry is the later one and stays.
        var newest = BookSettings()
        newest.lastPage = 4
        newest.lastOpened = Date(timeIntervalSince1970: 30)
        defaults.defaults.set(try PropertyListEncoder().encode(newest), forKey: "book." + composed)
        defaults.defaults.set(try PropertyListEncoder().encode(later), forKey: "book." + decomposed)
        store.adoptOneSpellingForKeys()
        #expect(defaults.keys.count == 1)
        #expect(store.savedSettings(forBookID: decomposed)?.lastPage == 4)
    }

    /// UserDefaults keeps the two spellings as two keys, and the test support sees both. The
    /// tests below depend on it.
    @Test func bothSpellingsOfAKeyAreStoredApart() throws {
        let defaults = try ScratchDefaults()
        let composed = "book.folder:가".precomposedStringWithCanonicalMapping
        try defaults.store(BookSettings(), underKey: composed)
        try defaults.store(BookSettings(), underKey: composed.decomposedStringWithCanonicalMapping)
        #expect(defaults.keys.count == 2)
    }

    /// No key may keep naming a folder after it is locked, whichever spellings it was saved in.
    @Test func removingAFoldersSettingsRemovesEverySpellingOfTheirKeys() throws {
        let defaults = try ScratchDefaults()
        let store = BookSettingsStore(defaults: defaults.defaults)
        let composed = "book.folder:만화/가".precomposedStringWithCanonicalMapping
        try defaults.store(BookSettings(), underKey: composed)
        try defaults.store(BookSettings(), underKey: composed.decomposedStringWithCanonicalMapping)
        try defaults.store(BookSettings(), underKey: "book.folder:만화 2/가".precomposedStringWithCanonicalMapping)

        #expect(store.settings(atOrBelow: "만화").count == 1)
        store.removeSettings { BookID.isFolderBook($0, atOrBelow: "만화") }

        #expect(defaults.keys == ["book.folder:만화 2/가".precomposedStringWithCanonicalMapping])
    }

    /// The entries earlier builds left for locked books name their directories, so every spelling
    /// of them must go as well.
    @Test func removingLegacyLockedSettingsRemovesEverySpellingOfTheirKeys() throws {
        let defaults = try ScratchDefaults()
        let store = BookSettingsStore(defaults: defaults.defaults)
        let composed = ("book.vault:" + UUID().uuidString + ":0/가").precomposedStringWithCanonicalMapping
        try defaults.store(BookSettings(), underKey: composed)
        try defaults.store(BookSettings(), underKey: composed.decomposedStringWithCanonicalMapping)
        try #require(defaults.keys.count == 2)

        store.removeLegacyLockedSettings()

        #expect(defaults.keys.isEmpty)
    }

    @Test func savedSettingsComeBack() throws {
        let defaults = try ScratchDefaults()
        let store = BookSettingsStore(defaults: defaults.defaults)
        var settings = BookSettings()
        settings.lastPage = 7
        settings.direction = .leftToRight
        settings.coverStandsAlone = false
        settings.layout = .single
        store.save(settings, forBookID: "folder:A")
        #expect(store.settings(forBookID: "folder:A") == settings)
        #expect(store.settings(forBookID: "folder:B") == BookSettings())
    }

    @Test func removingTouchesOnlyMatchingBookEntries() throws {
        let defaults = try ScratchDefaults()
        let store = BookSettingsStore(defaults: defaults.defaults)
        for id in ["folder:Vol 1", "folder:Vol 1/Extra", "folder:Vol 10"] {
            store.save(BookSettings(), forBookID: id)
        }
        defaults.defaults.set("kept", forKey: "unrelated.folder:Vol 1")
        store.removeSettings { BookID.isFolderBook($0, atOrBelow: "Vol 1") }
        #expect(defaults.keys == ["book.folder:Vol 10", "unrelated.folder:Vol 1"])
    }

    /// A key naming a folder that is now locked must go whatever it holds; one that is not a
    /// settings entry (written by hand, or by a future version) is no exception.
    @Test func removingGoesByKeyWhateverTheValue() throws {
        let defaults = try ScratchDefaults()
        let store = BookSettingsStore(defaults: defaults.defaults, lockedBooks: LockedBookSettingsRoute())
        defaults.defaults.set("not settings", forKey: "book.folder:Secret/Vol 1")
        defaults.defaults.set(42, forKey: "book.folder:Secret")
        store.save(BookSettings(), forBookID: "folder:Secret/Vol 2")
        store.save(BookSettings(), forBookID: "folder:Secret 2")
        store.removeSettings { BookID.isFolderBook($0, atOrBelow: "Secret") }
        #expect(defaults.keys == ["book.folder:Secret 2"])
    }

    @Test func aBookNeverOpenedHasNoSavedSettings() throws {
        let defaults = try ScratchDefaults()
        #expect(BookSettingsStore(defaults: defaults.defaults).savedSettings(forBookID: "folder:A") == nil)
    }

    /// The library tells "never opened" from "on the first page" by whether an entry exists.
    @Test func openingABookOnItsFirstPageStillMarksItOpened() throws {
        let defaults = try ScratchDefaults()
        let store = BookSettingsStore(defaults: defaults.defaults)
        let openedAt = Date(timeIntervalSince1970: 1_800_000_000)
        store.recordOpening(ofBookID: "folder:A", at: openedAt)
        var expected = BookSettings()
        expected.lastOpened = openedAt
        #expect(store.savedSettings(forBookID: "folder:A") == expected)
        #expect(store.savedSettings(forBookID: "folder:A")?.lastPage == 0)
        #expect(defaults.keys == ["book.folder:A"])
    }

    /// Opening dates the entry and changes nothing else in it.
    @Test func recordingAnOpeningKeepsTheSavedPlace() throws {
        let defaults = try ScratchDefaults()
        let store = BookSettingsStore(defaults: defaults.defaults)
        var settings = BookSettings()
        settings.lastPage = 4
        settings.direction = .leftToRight
        store.save(settings, forBookID: "folder:A")
        let openedAt = Date(timeIntervalSince1970: 1_800_000_000)
        store.recordOpening(ofBookID: "folder:A", at: openedAt)
        settings.lastOpened = openedAt
        #expect(store.savedSettings(forBookID: "folder:A") == settings)
    }

    @Test func everyOpeningMovesTheDate() throws {
        let defaults = try ScratchDefaults()
        let store = BookSettingsStore(defaults: defaults.defaults)
        store.recordOpening(ofBookID: "folder:A", at: Date(timeIntervalSince1970: 100))
        store.recordOpening(ofBookID: "folder:A", at: Date(timeIntervalSince1970: 200))
        #expect(store.savedSettings(forBookID: "folder:A")?.lastOpened == Date(timeIntervalSince1970: 200))
    }

    /// Entries written before openings were dated read as they did, with no date.
    @Test func anEntryFromBeforeOpeningDatesStillReads() throws {
        let defaults = try ScratchDefaults()
        let old = try PropertyListSerialization.data(
            fromPropertyList: ["lastPage": 6, "direction": "leftToRight", "coverStandsAlone": false, "layout": "single"],
            format: .binary, options: 0)
        defaults.defaults.set(old, forKey: "book.folder:A")
        let settings = try #require(BookSettingsStore(defaults: defaults.defaults).savedSettings(forBookID: "folder:A"))
        #expect(settings.lastPage == 6)
        #expect(settings.direction == .leftToRight)
        #expect(!settings.coverStandsAlone)
        #expect(settings.layout == .single)
        #expect(settings.lastOpened == nil)
    }

    @Test func anUnreadableDateIsDroppedAlone() throws {
        let defaults = try ScratchDefaults()
        let damaged = try PropertyListSerialization.data(
            fromPropertyList: ["lastPage": 2, "lastOpened": "yesterday"], format: .binary, options: 0)
        defaults.defaults.set(damaged, forKey: "book.folder:A")
        let settings = BookSettingsStore(defaults: defaults.defaults).settings(forBookID: "folder:A")
        #expect(settings.lastPage == 2)
        #expect(settings.lastOpened == nil)
    }

    @Test func theOpeningDateSurvivesAReaderSave() throws {
        let defaults = try ScratchDefaults()
        let store = BookSettingsStore(defaults: defaults.defaults)
        let openedAt = Date(timeIntervalSince1970: 1_800_000_000)
        store.recordOpening(ofBookID: "folder:A", at: openedAt)
        // As the reader does: load the whole entry when it opens, save it back on a page turn.
        var settings = store.settings(forBookID: "folder:A")
        settings.lastPage = 9
        store.save(settings, forBookID: "folder:A")
        #expect(store.savedSettings(forBookID: "folder:A")?.lastOpened == openedAt)
    }

    @Test func lastOpenedDatesListEveryEntry() throws {
        let defaults = try ScratchDefaults()
        let store = BookSettingsStore(defaults: defaults.defaults)
        store.recordOpening(ofBookID: "folder:A", at: Date(timeIntervalSince1970: 100))
        store.recordOpening(ofBookID: "folder:B", at: Date(timeIntervalSince1970: 300))
        store.save(BookSettings(), forBookID: "folder:Old")
        defaults.defaults.set(Data("not a property list".utf8), forKey: "book.folder:Damaged")
        defaults.defaults.set("unrelated", forKey: "favorites.order")
        #expect(store.lastOpenedDates() == [
            "folder:A": Date(timeIntervalSince1970: 100),
            "folder:B": Date(timeIntervalSince1970: 300),
            // Opened before dates were kept, or unreadable: opened, long ago.
            "folder:Old": .distantPast,
            "folder:Damaged": .distantPast,
        ])
    }

    @Test func anUnreadableEntryStillCountsAsOpened() throws {
        let defaults = try ScratchDefaults()
        defaults.defaults.set(Data("not a property list".utf8), forKey: "book.folder:A")
        #expect(BookSettingsStore(defaults: defaults.defaults).savedSettings(forBookID: "folder:A") == BookSettings())
    }

    @Test func progressIsNoneForABookNeverOpened() {
        #expect(ReadingProgress(settings: nil, pageCount: 12) == nil)
    }

    @Test func progressCountsPagesFromOne() throws {
        var settings = BookSettings()
        #expect(try #require(ReadingProgress(settings: settings, pageCount: 12)).page == 1)
        settings.lastPage = 4
        let progress = try #require(ReadingProgress(settings: settings, pageCount: 12))
        #expect(progress.page == 5)
        #expect(progress.pageCount == 12)
    }

    /// Pages may have been removed in Finder since the book was read.
    @Test func progressPastTheEndIsTheLastPage() {
        var settings = BookSettings()
        settings.lastPage = 30
        #expect(ReadingProgress(settings: settings, pageCount: 12)?.page == 12)
        settings.lastPage = -3
        #expect(ReadingProgress(settings: settings, pageCount: 12)?.page == 1)
    }

    @Test func aBookWithNoPagesHasNoProgress() {
        #expect(ReadingProgress(settings: BookSettings(), pageCount: 0) == nil)
    }

    // MARK: Mark as Unread

    func readBook(page: Int, openedAt seconds: TimeInterval) -> BookSettings {
        var settings = BookSettings()
        settings.lastPage = page
        settings.direction = .leftToRight
        settings.coverStandsAlone = false
        settings.layout = .double
        settings.lastOpened = Date(timeIntervalSince1970: seconds)
        return settings
    }

    /// Marking unread forgets how far the book was read and keeps how it is read.
    @Test func markingUnreadClearsTheReadingAndKeepsTheOptions() {
        var settings = readBook(page: 7, openedAt: 100)
        settings.markUnread()
        #expect(settings.lastPage == 0)
        #expect(settings.lastOpened == nil)
        #expect(settings.isUnread)
        #expect(settings.direction == .leftToRight)
        #expect(!settings.coverStandsAlone)
        #expect(settings.layout == .double)
    }

    /// An unread book reads exactly as one never opened: no progress, no ribbon, no date.
    @Test func anUnreadBookReadsAsNeverOpened() throws {
        let defaults = try ScratchDefaults()
        let store = BookSettingsStore(defaults: defaults.defaults)
        store.save(readBook(page: 4, openedAt: 100), forBookID: "folder:A")
        store.save(readBook(page: 2, openedAt: 200), forBookID: "folder:B")
        #expect(store.markUnread(bookID: "folder:A"))
        let unread = try #require(store.savedSettings(forBookID: "folder:A"))
        #expect(ReadingProgress(settings: unread, pageCount: 12) == nil)
        #expect(store.lastOpenedDates() == ["folder:B": Date(timeIntervalSince1970: 200)])
        // Kept for its options; the reader opens it on its first page.
        #expect(unread.direction == .leftToRight)
        #expect(store.settings(forBookID: "folder:A").lastPage == 0)
    }

    @Test func aBookWithNothingToClearIsLeftAlone() throws {
        let defaults = try ScratchDefaults()
        let store = BookSettingsStore(defaults: defaults.defaults)
        #expect(!store.markUnread(bookID: "folder:Never opened"))
        #expect(defaults.keys.isEmpty)
        store.save(readBook(page: 3, openedAt: 100), forBookID: "folder:A")
        #expect(store.markUnread(bookID: "folder:A"))
        #expect(!store.markUnread(bookID: "folder:A"))
    }

    /// Opening the book again clears the mark; the reader then starts at page 1.
    @Test func openingAnUnreadBookMarksItOpenedAgain() throws {
        let defaults = try ScratchDefaults()
        let store = BookSettingsStore(defaults: defaults.defaults)
        store.save(readBook(page: 6, openedAt: 100), forBookID: "folder:A")
        store.markUnread(bookID: "folder:A")
        let openedAt = Date(timeIntervalSince1970: 500)
        store.recordOpening(ofBookID: "folder:A", at: openedAt)
        let reopened = try #require(store.savedSettings(forBookID: "folder:A"))
        #expect(!reopened.isUnread)
        #expect(reopened.lastOpened == openedAt)
        #expect(ReadingProgress(settings: reopened, pageCount: 12)?.page == 1)
        #expect(reopened.direction == .leftToRight)
        #expect(store.lastOpenedDates() == ["folder:A": openedAt])
    }

    /// Entries written before the mark existed have no such field, and were opened.
    @Test func anEntryFromBeforeTheMarkCountsAsOpened() throws {
        let defaults = try ScratchDefaults()
        let old = try PropertyListSerialization.data(fromPropertyList: ["lastPage": 3], format: .binary, options: 0)
        defaults.defaults.set(old, forKey: "book.folder:A")
        let store = BookSettingsStore(defaults: defaults.defaults)
        let settings = try #require(store.savedSettings(forBookID: "folder:A"))
        #expect(!settings.isUnread)
        #expect(ReadingProgress(settings: settings, pageCount: 12)?.page == 4)
        #expect(store.lastOpenedDates() == ["folder:A": .distantPast])
    }

    /// A shelf marks unread its own pages and every book below it, and nothing beside it.
    @Test func aShelfMarksUnreadEverythingAtOrBelowIt() throws {
        let defaults = try ScratchDefaults()
        let store = BookSettingsStore(defaults: defaults.defaults)
        let ids = ["folder:Series", "folder:Series/Vol 1", "folder:Series/Arc/Vol 2", "folder:Series 2", "folder:Other"]
        for (index, id) in ids.enumerated() {
            store.save(readBook(page: index + 1, openedAt: TimeInterval(100 * (index + 1))), forBookID: id)
        }
        store.save(BookSettings(), forBookID: "folder:Series/Vol 3")
        store.markUnread(bookID: "folder:Series/Vol 3")
        #expect(store.openedBookCount(atOrBelow: "Series") == 3)
        #expect(store.markUnread(atOrBelow: "Series") == 3)
        #expect(store.openedBookCount(atOrBelow: "Series") == 0)
        #expect(store.markUnread(atOrBelow: "Series") == 0)
        #expect(store.lastOpenedDates() == [
            "folder:Series 2": Date(timeIntervalSince1970: 400),
            "folder:Other": Date(timeIntervalSince1970: 500),
        ])
        #expect(store.settings(forBookID: "folder:Series/Vol 1").direction == .leftToRight)
        #expect(store.settings(forBookID: "folder:Series 2").lastPage == 4)
    }

    @Test func anEntryWithUnknownOrMissingFieldsStillOpens() throws {
        let defaults = try ScratchDefaults()
        let partial = try PropertyListSerialization.data(
            fromPropertyList: ["lastPage": 5, "direction": "sideways", "futureField": true],
            format: .binary, options: 0)
        defaults.defaults.set(partial, forKey: "book.folder:A")
        var expected = BookSettings()
        expected.lastPage = 5
        #expect(BookSettingsStore(defaults: defaults.defaults).settings(forBookID: "folder:A") == expected)
    }
}

/// A directory under the system's temporary directory, removed when the test ends.
private final class TemporaryDirectory {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("orihon-bookid-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }
}
