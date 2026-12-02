import Foundation
import Testing
@testable import OrihonCore

/// A folder name may begin with a combining mark. Swift then reads the slash before it and the
/// mark as one Character that is not "/", and everything that takes a path apart by Character
/// reads two names as one.
@Suite("Path names")
struct PathNamesTests {
    /// "Vol", with a combining acute accent first.
    static let marked = "\u{301}Vol"

    @Test func aPathIsCutAtEverySlash() {
        #expect(PathNames.of("Series/Vol 1") == ["Series", "Vol 1"])
        #expect(PathNames.of("") == [""])
        #expect(PathNames.of("/a//b/") == ["", "a", "", "b", ""])
        // The premise: by Character this is one name.
        let path = "Series/" + Self.marked
        try? #require(path.split(separator: "/").count == 1)
        #expect(PathNames.of(path) == ["Series", Self.marked])
    }

    @Test func theParentIsEverythingBeforeTheLastSlash() {
        #expect(PathNames.parent(of: "Series/Arc/Vol 1") == "Series/Arc")
        #expect(PathNames.parent(of: "Series") == nil)
        #expect(PathNames.parent(of: "") == nil)
        #expect(PathNames.parent(of: "Series/" + Self.marked) == "Series")
    }

    @Test func aPathBelowAFolderIsTakenNameByName() {
        #expect(PathNames.path("Series", below: "Series") == "")
        #expect(PathNames.path("Series/Arc/Vol 1", below: "Series") == "Arc/Vol 1")
        #expect(PathNames.path("Series 10/Vol 1", below: "Series 1") == nil)
        #expect(PathNames.path("Other/Series", below: "Series") == nil)
        #expect(PathNames.path("Series", below: "Series/Vol 1") == nil)
        #expect(PathNames.path("Series/" + Self.marked + "/x", below: "Series") == Self.marked + "/x")
        // Either spelling of a name is that name.
        let composed = "만화".precomposedStringWithCanonicalMapping
        #expect(PathNames.path(composed.decomposedStringWithCanonicalMapping + "/가", below: composed) == "가")
    }

    /// The lock finds everything at or below the folder it locks by this rule: a settings key or
    /// a favorite naming such a folder used to survive its parent's lock.
    @Test func aFolderWhoseNameBeginsWithACombiningMarkIsInsideItsParent() {
        let path = "Series/" + Self.marked
        #expect(BookID.isPath(path, atOrBelow: "Series"))
        #expect(BookID.isFolderBook(BookID.folder(relativePath: path), atOrBelow: "Series"))
        #expect(!BookID.isFolderBook(BookID.folder(relativePath: path), atOrBelow: "Serie"))
        // Unchanged: only Documents' own loose pages are "at or below" Documents itself.
        #expect(BookID.isPath("", atOrBelow: ""))
        #expect(!BookID.isPath("Series", atOrBelow: ""))
    }

    @Test func aLockTakesSuchAFoldersSettingsAndLeavesItsSiblings() throws {
        let defaults = try ScratchDefaults()
        let store = BookSettingsStore(defaults: defaults.defaults)
        let inside = BookID.folder(relativePath: "Series/" + Self.marked)
        store.save(BookSettings(), forBookID: inside)
        store.save(BookSettings(), forBookID: "folder:Series 2/Vol")

        #expect(Array(store.settings(atOrBelow: "Series").keys) == [inside])
        store.removeSettings { BookID.isFolderBook($0, atOrBelow: "Series") }

        #expect(defaults.keys == ["book.folder:Series 2/Vol"])
    }

    @Test func lockedDirectoriesAreTakenNameByName() {
        let item = UUID()
        let shelf = LockedBookKey(itemID: item, directory: "Series")
        #expect(shelf.contains(LockedBookKey(itemID: item, directory: "Series/" + Self.marked)))
        #expect(shelf.contains(LockedBookKey(itemID: item, directory: "Series")))
        #expect(!shelf.contains(LockedBookKey(itemID: item, directory: "Series 2")))
        #expect(!shelf.contains(LockedBookKey(itemID: UUID(), directory: "Series/Vol")))
        #expect(LockedBookKey(itemID: item, directory: "").contains(LockedBookKey(itemID: item, directory: "Anything/Below")))
        #expect(LockedBookKey.directory(ofPath: "Shelf/Series/" + Self.marked, inFolderAt: "Shelf/Series") == Self.marked)
        #expect(LockedBookKey.directory(ofPath: "Shelf/Series", inFolderAt: "Shelf/Series") == "")
        #expect(LockedBookKey.directory(ofPath: "Shelf/Series 2/Vol", inFolderAt: "Shelf/Series") == nil)
    }

    /// Covers are purged for a locked folder by its path below Documents, read from a spelling.
    @Test func aPathBelowDocumentsIsReadWhenItsFirstNameBeginsWithACombiningMark() {
        let spellings = ["/var/mobile/App/Documents", "/private/var/mobile/App/Documents"]
        #expect(BookID.relativePath(ofPath: "/private/var/mobile/App/Documents/" + Self.marked + "/1.png", inDocumentsSpelled: spellings)
            == Self.marked + "/1.png")
        #expect(BookID.relativePath(ofPath: "/var/mobile/App/Documents", inDocumentsSpelled: spellings) == "")
        #expect(BookID.relativePath(ofPath: "/var/mobile/App/Documents 2/x", inDocumentsSpelled: spellings) == nil)
    }

    @Test func aShelfCountsAReadingOfSuchAFolderInside() {
        let date = Date(timeIntervalSince1970: 5)
        let history = ReadingHistory(lastOpened: [BookID.folder(relativePath: "Series/" + Self.marked): date])
        #expect(history.lastRead(atOrBelow: "Series") == date)
    }

    // MARK: A top-level folder whose name begins with a combining mark

    // The last character of a fixed prefix (`folder:`, `file:`, `vault:<id>/`) joins the mark
    // into one Character, so the prefix was not found and the ID or key read as none at all.

    @Test func aPrefixIsTakenOffByScalar() {
        #expect("folder:Series".removingPrefix("folder:") == "Series")
        #expect("folder:".removingPrefix("folder:") == "")
        #expect("Folder:Series".removingPrefix("folder:") == nil)
        #expect("folde".removingPrefix("folder:") == nil)
        // The premise: by Character this prefix is not there.
        let id = "folder:" + Self.marked
        try? #require(!id.hasPrefix("folder:"))
        #expect(id.removingPrefix("folder:") == Self.marked)
    }

    @Test func aTopLevelFolderWithSuchANameHasAnID() {
        let id = BookID.folder(relativePath: Self.marked)
        #expect(BookID.folderPath(of: id) == Self.marked)
        #expect(BookID.isFolderBook(id, atOrBelow: Self.marked))
        #expect(BookID.isFolderBook(BookID.folder(relativePath: Self.marked + "/Vol 1"), atOrBelow: Self.marked))
        #expect(!BookID.isLocked(id))
    }

    /// Locking it takes its settings out of UserDefaults, and they count as read meanwhile.
    @Test func aLockTakesTheSettingsOfATopLevelFolderWithSuchAName() throws {
        let defaults = try ScratchDefaults()
        let store = BookSettingsStore(defaults: defaults.defaults)
        let book = BookID.folder(relativePath: Self.marked + "/Vol 1")
        store.recordOpening(ofBookID: book, at: Date(timeIntervalSince1970: 5))
        store.save(BookSettings(), forBookID: "folder:Other")

        #expect(store.lastOpenedDates()[book] == Date(timeIntervalSince1970: 5))
        #expect(ReadingHistory(lastOpened: store.lastOpenedDates()).lastRead(atOrBelow: Self.marked) == Date(timeIntervalSince1970: 5))
        #expect(Array(store.settings(atOrBelow: Self.marked).keys) == [book])
        store.removeSettings { BookID.isFolderBook($0, atOrBelow: Self.marked) }

        #expect(defaults.keys == ["book.folder:Other"])
    }

    /// Its settings and favorite go into the vault's record and come back with the folder.
    @Test func theHandOverCarriesATopLevelFolderWithSuchANameBothWays() {
        let item = UUID()
        let book = BookID.folder(relativePath: Self.marked + "/Vol 1")
        var settings = BookSettings()
        settings.lastPage = 4
        let added = Date(timeIntervalSince1970: 1_000_000_000)
        var state = LockedContentState()

        state.takeIn(
            lockOfFolderAt: Self.marked, intoItem: item, bookDirectories: ["Vol 1"],
            visible: VisibleBookState(
                settings: [book: settings], favorites: [FavoriteEntry(bookID: BookID.folder(relativePath: Self.marked), added: added)]))

        #expect(state.settings(for: LockedBookKey(itemID: item, directory: "Vol 1"))?.lastPage == 4)
        #expect(state.isFavorite(LockedBookKey(itemID: item, directory: "")))

        let back = state.giveBack(item: item, restoredAt: Self.marked)
        #expect(back.settings[book]?.lastPage == 4)
        #expect(back.favorites == [FavoriteEntry(bookID: BookID.folder(relativePath: Self.marked), added: added)])
    }

    @Test func aLockedBookWhoseDirectoryBeginsWithSuchANameKeepsItsID() {
        let key = LockedBookKey(itemID: UUID(), directory: Self.marked + "/Vol 1")
        let id = BookID.locked(key)
        #expect(BookID.isLocked(id))
        #expect(BookID.lockedKey(of: id) == key)
        #expect(BookID.folderPath(of: id) == nil)
        // The form earlier builds used still reads, and is not this form.
        let legacy = "vault:\(key.itemID.uuidString):12"
        #expect(BookID.legacyLockedBook(of: legacy)?.firstFileIndex == 12)
        #expect(BookID.lockedKey(of: legacy) == nil)
        #expect(BookID.legacyLockedBook(of: id) == nil)
    }

    /// Its covers leave the thumbnail cache with it.
    @Test func aLockPurgesTheCoversOfATopLevelFolderWithSuchAName() {
        let spellings = ["/var/mobile/App/Documents", "/private/var/mobile/App/Documents"]
        let key = CoverKey.file(
            at: URL(fileURLWithPath: "/private/var/mobile/App/Documents/" + Self.marked + "/Vol 1/1.png"), documentsSpelled: spellings)
        #expect(CoverKey.isKey(key, in: .folder(relativePath: Self.marked)))
        #expect(CoverKey.isKey(key, in: .folder(relativePath: Self.marked + "/Vol 1")))
        #expect(!CoverKey.isKey(key, in: .folder(relativePath: "Vol 1")))
        #expect(!CoverKey.isKey(key, in: .allLocked))
        let item = UUID()
        #expect(CoverKey.isKey(CoverKey.lockedFile(itemID: item, fileIndex: 3), in: .lockedItem(item)))
        #expect(CoverKey.isKey(CoverKey.lockedFile(itemID: item, fileIndex: 3), in: .allLocked))
        #expect(!CoverKey.isKey(CoverKey.lockedFile(itemID: item, fileIndex: 3), in: .lockedItem(UUID())))
    }

    @Test func documentsIsSpelledWithAndWithoutPrivate() {
        #expect(Set(BookID.spellings(of: URL(fileURLWithPath: "/private/var/mobile/App/Documents", isDirectory: true)))
            .isSuperset(of: ["/private/var/mobile/App/Documents", "/var/mobile/App/Documents"]))
    }
}
