import Foundation
import Testing
@testable import OrihonCore

/// Builds before the vault kept a record left `book.vault:<item>:<index>` settings and
/// `vault:<item>:<index>` favorites in UserDefaults, where `<index>` is the book's first file.
@Suite("Importing what earlier builds kept about locked books")
struct LegacyLockedImportTests {
    let itemID = UUID()
    let otherItemID = UUID()
    static func day(_ number: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(number) * 86_400) }

    /// The item's books as the vault lists them: first file index to directory.
    var directories: [UUID: [Int: String]] {
        [itemID: [0: "", 3: "Chapter 01", 9: "Chapter 02"], otherItemID: [0: ""]]
    }

    func legacyID(_ item: UUID, _ index: Int) -> String {
        "vault:\(item.uuidString):\(index)"
    }

    func settings(page: Int, opened: Date? = nil) -> BookSettings {
        var settings = BookSettings()
        settings.lastPage = page
        settings.lastOpened = opened
        return settings
    }

    @Test func settingsAndFavoritesMoveToTheirBooksByDirectory() {
        let legacy = LegacyLockedState(
            settings: [legacyID(itemID, 3): settings(page: 4, opened: Self.day(2)), legacyID(otherItemID, 0): settings(page: 1)],
            favorites: [FavoriteEntry(bookID: legacyID(itemID, 9), added: Self.day(1))])
        var state = LockedContentState()
        state.importLegacy(legacy, firstFileDirectories: directories)
        #expect(state.books == [
            LockedBookKey(itemID: itemID, directory: "Chapter 01"): settings(page: 4, opened: Self.day(2)),
            LockedBookKey(itemID: otherItemID, directory: ""): settings(page: 1),
        ])
        #expect(state.favorites == [LockedBookKey(itemID: itemID, directory: "Chapter 02"): Self.day(1)])
    }

    /// Gone from the vault, or an index that starts no book: nothing to attach it to.
    @Test func entriesThatNameNoListedBookAreDropped() {
        let legacy = LegacyLockedState(
            settings: [legacyID(UUID(), 0): settings(page: 1), legacyID(itemID, 4): settings(page: 2), "vault:garbage": settings(page: 3)],
            favorites: [FavoriteEntry(bookID: legacyID(UUID(), 0), added: Self.day(1))])
        var state = LockedContentState()
        state.importLegacy(legacy, firstFileDirectories: directories)
        #expect(state == LockedContentState())
    }

    /// An import interrupted after its record was saved runs again at the next unlock. What the
    /// record has, perhaps changed since, wins; nothing is added twice.
    @Test func importingAgainDuplicatesAndOverwritesNothing() {
        let legacy = LegacyLockedState(
            settings: [legacyID(itemID, 0): settings(page: 2)],
            favorites: [FavoriteEntry(bookID: legacyID(itemID, 0), added: Self.day(1))])
        var state = LockedContentState()
        state.importLegacy(legacy, firstFileDirectories: directories)
        let top = LockedBookKey(itemID: itemID, directory: "")
        state.save(settings(page: 7), for: top)
        let afterFirstImport = state
        state.importLegacy(legacy, firstFileDirectories: directories)
        #expect(state == afterFirstImport)
        #expect(state.settings(for: top)?.lastPage == 7)
        #expect(state.favorites == [top: Self.day(1)])
    }

    /// A favorite already in the record keeps its time; a settings entry already there is kept.
    @Test func whatTheRecordHasWins() {
        let top = LockedBookKey(itemID: itemID, directory: "")
        var state = LockedContentState()
        state.addFavorite(top, at: Self.day(5))
        state.save(settings(page: 8), for: top)
        state.importLegacy(
            LegacyLockedState(
                settings: [legacyID(itemID, 0): settings(page: 1)],
                favorites: [FavoriteEntry(bookID: legacyID(itemID, 0), added: Self.day(1))]),
            firstFileDirectories: directories)
        #expect(state.favorites == [top: Self.day(5)])
        #expect(state.settings(for: top)?.lastPage == 8)
    }

    @Test func emptyMeansNothingToImport() {
        #expect(LegacyLockedState(settings: [:], favorites: []).isEmpty)
        #expect(!LegacyLockedState(settings: [legacyID(itemID, 0): BookSettings()], favorites: []).isEmpty)
    }

    /// The whole path through the stores, as the app runs it at the first unlock.
    @Test func theStoresHandOverTheLegacyEntriesAndThenHoldNothingLocked() throws {
        let defaults = try ScratchDefaults()
        let legacySettings = try PropertyListEncoder().encode(settings(page: 5))
        defaults.defaults.set(legacySettings, forKey: "book." + legacyID(itemID, 3))
        defaults.defaults.set(legacySettings, forKey: "book.folder:Visible")
        defaults.defaults.set(["folder:A", legacyID(itemID, 0), "folder:B", legacyID(itemID, 9)], forKey: "favorites")
        let settingsStore = BookSettingsStore(defaults: defaults.defaults, lockedBooks: LockedBookSettingsRoute())
        let favoritesStore = FavoritesStore(defaults: defaults.defaults)
        favoritesStore.upgradeLegacyList()

        let legacy = LegacyLockedState(
            settings: settingsStore.legacyLockedSettings(), favorites: favoritesStore.legacyLockedFavorites())
        var state = LockedContentState()
        state.importLegacy(legacy, firstFileDirectories: directories)
        settingsStore.removeLegacyLockedSettings()
        favoritesStore.removeLegacyList()

        #expect(state.settings(for: LockedBookKey(itemID: itemID, directory: "Chapter 01"))?.lastPage == 5)
        // Times come from the old list's order, so visible and locked favorites interleave as before.
        let merged = FavoriteEntry.inOrderAdded(
            favoritesStore.entries + state.favorites.map { FavoriteEntry(bookID: BookID.locked($0.key), added: $0.value) })
        #expect(merged.map(\.bookID) == [
            "folder:A", BookID.locked(LockedBookKey(itemID: itemID, directory: "")),
            "folder:B", BookID.locked(LockedBookKey(itemID: itemID, directory: "Chapter 02")),
        ])
        #expect(defaults.keys == ["book.folder:Visible", "favoriteFolders"])
        #expect(!defaultsMention("vault:", in: defaults))
        #expect(settingsStore.legacyLockedSettings().isEmpty)
        #expect(favoritesStore.legacyLockedFavorites().isEmpty)
    }
}

/// Whether any key, or any string anywhere in any value, of the suite contains `text`.
func defaultsMention(_ text: String, in defaults: ScratchDefaults) -> Bool {
    func mentions(_ value: Any) -> Bool {
        switch value {
        case let string as String: return string.contains(text)
        case let array as [Any]: return array.contains(where: mentions)
        case let dictionary as [String: Any]: return dictionary.contains { $0.key.contains(text) || mentions($0.value) }
        case let data as Data:
            if let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) { return mentions(plist) }
            return data.range(of: Data(text.utf8)) != nil
        default: return false
        }
    }
    return defaults.keys.contains { $0.contains(text) || mentions(defaults.defaults.object(forKey: $0) as Any) }
}
