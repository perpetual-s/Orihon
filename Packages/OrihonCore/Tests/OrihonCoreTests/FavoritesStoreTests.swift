import Foundation
import Testing
@testable import OrihonCore

@Suite("Favorites store")
struct FavoritesStoreTests {
    static func day(_ number: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(number) * 86_400) }

    @Test func favoritesComeBackInTheOrderTheyWereAdded() throws {
        let defaults = try ScratchDefaults()
        let store = FavoritesStore(defaults: defaults.defaults)
        #expect(store.bookIDs.isEmpty)
        store.add("folder:B", at: Self.day(1))
        store.add("folder:A", at: Self.day(2))
        store.add("folder:C", at: Self.day(3))
        #expect(store.bookIDs == ["folder:B", "folder:A", "folder:C"])
        #expect(FavoritesStore(defaults: defaults.defaults).entries == [
            FavoriteEntry(bookID: "folder:B", added: Self.day(1)),
            FavoriteEntry(bookID: "folder:A", added: Self.day(2)),
            FavoriteEntry(bookID: "folder:C", added: Self.day(3)),
        ])
    }

    @Test func addingAFavoriteTwiceKeepsItsFirstPlace() throws {
        let defaults = try ScratchDefaults()
        let store = FavoritesStore(defaults: defaults.defaults)
        store.add("folder:A", at: Self.day(1))
        store.add("folder:B", at: Self.day(2))
        store.add("folder:A", at: Self.day(3))
        #expect(store.entries.map(\.bookID) == ["folder:A", "folder:B"])
        #expect(store.entries.first?.added == Self.day(1))
    }

    /// Locked favorites live in the vault's record; the store refuses them outright.
    @Test func aLockedBookIsNeverStored() throws {
        let defaults = try ScratchDefaults()
        let store = FavoritesStore(defaults: defaults.defaults)
        store.add(BookID.locked(LockedBookKey(itemID: UUID(), directory: "")))
        store.add("vault:\(UUID().uuidString):0")
        store.insert([FavoriteEntry(bookID: "vault:x", added: Self.day(1))])
        #expect(defaults.keys.isEmpty)
    }

    @Test func containsAnswersForExactIDsOnly() throws {
        let defaults = try ScratchDefaults()
        let store = FavoritesStore(defaults: defaults.defaults)
        store.add("folder:Vol 1")
        #expect(store.contains("folder:Vol 1"))
        #expect(!store.contains("folder:Vol 10"))
        #expect(!store.contains("folder:Vol"))
    }

    @Test func removingLeavesTheRestInOrder() throws {
        let defaults = try ScratchDefaults()
        let store = FavoritesStore(defaults: defaults.defaults)
        for (day, id) in ["folder:A", "folder:B", "folder:C"].enumerated() { store.add(id, at: Self.day(day)) }
        store.remove("folder:B")
        store.remove("folder:Missing")
        #expect(store.bookIDs == ["folder:A", "folder:C"])
    }

    /// An empty list leaves no key behind.
    @Test func removingTheLastFavoriteRemovesTheKey() throws {
        let defaults = try ScratchDefaults()
        let store = FavoritesStore(defaults: defaults.defaults)
        store.add("folder:A")
        store.remove("folder:A")
        #expect(defaults.keys.isEmpty)
    }

    @Test func removingWhereRemovesEveryMatchAndNothingElse() throws {
        let defaults = try ScratchDefaults()
        let store = FavoritesStore(defaults: defaults.defaults)
        for (day, id) in ["folder:Vol 1", "folder:Vol 10", "folder:Vol 1/Extra"].enumerated() { store.add(id, at: Self.day(day)) }
        #expect(store.entries(atOrBelow: "Vol 1").map(\.bookID) == ["folder:Vol 1", "folder:Vol 1/Extra"])
        store.removeFavorites { BookID.isFolderBook($0, atOrBelow: "Vol 1") }
        #expect(store.bookIDs == ["folder:Vol 10"])
    }

    /// Favorites given back by a removed lock take their old places; one already there stays.
    @Test func insertingKeepsTimesAndExistingFavorites() throws {
        let defaults = try ScratchDefaults()
        let store = FavoritesStore(defaults: defaults.defaults)
        store.add("folder:A", at: Self.day(1))
        store.add("folder:C", at: Self.day(5))
        store.insert([
            FavoriteEntry(bookID: "folder:B", added: Self.day(3)),
            FavoriteEntry(bookID: "folder:A", added: Self.day(9)),
        ])
        #expect(store.entries == [
            FavoriteEntry(bookID: "folder:A", added: Self.day(1)),
            FavoriteEntry(bookID: "folder:B", added: Self.day(3)),
            FavoriteEntry(bookID: "folder:C", added: Self.day(5)),
        ])
    }

    /// The store shares UserDefaults with per-book settings and the system.
    @Test func itTouchesOnlyItsOwnKeys() throws {
        let defaults = try ScratchDefaults()
        let settings = BookSettingsStore(defaults: defaults.defaults, lockedBooks: LockedBookSettingsRoute())
        settings.save(BookSettings(), forBookID: "folder:A")
        defaults.defaults.set("kept", forKey: "favorites.other")
        defaults.defaults.set(["folder:A"], forKey: "unrelated")
        let store = FavoritesStore(defaults: defaults.defaults)
        store.add("folder:A")
        store.add("folder:B")
        store.removeFavorites { $0 == "folder:A" }
        store.add("folder:C")
        store.upgradeLegacyList()
        #expect(defaults.keys == ["book.folder:A", "favoriteFolders", "favorites.other", "unrelated"])
        #expect(defaults.defaults.string(forKey: "favorites.other") == "kept")
        #expect(defaults.defaults.stringArray(forKey: "unrelated") == ["folder:A"])
        #expect(settings.settings(forBookID: "folder:A") == BookSettings())
    }

    @Test func malformedEntriesAreSkipped() throws {
        let defaults = try ScratchDefaults()
        defaults.defaults.set(
            [["id": "folder:A", "added": Self.day(1)], ["id": 3], "folder:B", ["id": "folder:C", "added": "soon"],
             ["id": "vault:x", "added": Self.day(2)]],
            forKey: "favoriteFolders")
        let store = FavoritesStore(defaults: defaults.defaults)
        #expect(store.bookIDs == ["folder:A"])
        store.add("folder:D", at: Self.day(3))
        #expect(store.bookIDs == ["folder:A", "folder:D"])

        defaults.defaults.set(42, forKey: "favoriteFolders")
        #expect(store.bookIDs.isEmpty)
    }

    // MARK: Upgrading the plain ordered list of earlier builds

    @Test func theOldListBecomesTimedEntriesInTheSameOrder() throws {
        let defaults = try ScratchDefaults()
        defaults.defaults.set(["folder:B", "folder:A", "folder:C"], forKey: "favorites")
        let store = FavoritesStore(defaults: defaults.defaults)
        store.upgradeLegacyList()
        #expect(store.bookIDs == ["folder:B", "folder:A", "folder:C"])
        #expect(defaults.keys == ["favoriteFolders"])
        // Anything added from now on comes after all of them.
        store.add("folder:D")
        #expect(store.bookIDs == ["folder:B", "folder:A", "folder:C", "folder:D"])
    }

    /// Locked entries wait for the first unlock with their places kept, and the old list no
    /// longer names any visible folder, one that may be locked later included. Visible favorites
    /// are dated by their rank among visible ones only; a locked one gets a date between its
    /// visible neighbours, which only the vault's record keeps.
    @Test func lockedEntriesOfTheOldListWaitWithTheirPlaces() throws {
        let defaults = try ScratchDefaults()
        let lockedA = "vault:\(UUID().uuidString):0"
        let lockedB = "vault:\(UUID().uuidString):4"
        defaults.defaults.set(["folder:A", lockedA, "folder:Secret", lockedB], forKey: "favorites")
        let store = FavoritesStore(defaults: defaults.defaults)
        store.upgradeLegacyList()
        #expect(store.entries.map(\.added) == [Self.reference(0), Self.reference(1)])
        #expect(store.bookIDs == ["folder:A", "folder:Secret"])
        #expect(defaults.defaults.stringArray(forKey: "favorites") == ["", lockedA, "", lockedB])

        let legacy = store.legacyLockedFavorites()
        #expect(legacy.map(\.bookID) == [lockedA, lockedB])
        #expect(legacy[0].added > Self.reference(0) && legacy[0].added < Self.reference(1))
        #expect(legacy[1].added > Self.reference(1) && legacy[1].added < Self.reference(2))
        let merged = FavoriteEntry.inOrderAdded(store.entries + legacy)
        #expect(merged.map(\.bookID) == ["folder:A", lockedA, "folder:Secret", lockedB])

        store.removeLegacyList()
        #expect(defaults.keys == ["favoriteFolders"])
    }

    /// Dates one second apart from the reference date, as the upgrade gives the old list's visible
    /// favorites.
    static func reference(_ seconds: Double) -> Date {
        Date(timeIntervalSinceReferenceDate: seconds)
    }

    /// Old lists of visible favorites and locked ones (`L0`…, each a different item).
    static let oldListShapes: [[String]] = [
        ["folder:A", "L0", "L1", "folder:B", "L2", "folder:C", "folder:A", "shelf:Future", "L3"],
        ["L0", "folder:A", "folder:B", "L1"],
        ["L0", "L1", "L2", "folder:A"],
        ["folder:A", "folder:B", "folder:C"],
        ["L0", "L1"],
        // A duplicate counts once, so it moves nothing after it.
        ["folder:A", "folder:B", "folder:A", "L0", "folder:C"],
    ]

    /// Once the old list is gone, nothing in UserDefaults may show how many locked favorites there
    /// were or where they sat: the visible dates are consecutive whatever the old list held, and
    /// the merged order is still the old list's.
    @Test(arguments: oldListShapes)
    func visibleDatesAreConsecutiveWhateverTheOldListHeld(_ shape: [String]) throws {
        let defaults = try ScratchDefaults()
        let lockedIDs = (0..<4).map { _ in "vault:\(UUID().uuidString):0" }
        let legacy = shape.map { $0.hasPrefix("L") ? lockedIDs[Int($0.dropFirst())!] : $0 }
        defaults.defaults.set(legacy, forKey: "favorites")
        let store = FavoritesStore(defaults: defaults.defaults)
        store.upgradeLegacyList()
        let imported = store.legacyLockedFavorites()
        store.removeLegacyList()

        var seen = Set<String>()
        let expectedOrder = legacy.filter { (BookID.isLocked($0) || BookID.folderPath(of: $0) != nil) && seen.insert($0).inserted }
        #expect(FavoriteEntry.inOrderAdded(store.entries + imported).map(\.bookID) == expectedOrder)

        let stored = (defaults.defaults.array(forKey: "favoriteFolders") as? [[String: Any]]) ?? []
        let dates = stored.compactMap { $0["added"] as? Date }
        #expect(dates == (0..<dates.count).map { Self.reference(Double($0)) })
        #expect(!defaultsMention("vault:", in: defaults))
    }

    /// A locked favorite of the old list is dated inside the vault at a fraction of the gap between
    /// its visible neighbours that tells how many locked ones shared it. When its lock is removed it
    /// comes back at the gap's midpoint, so after any number of locks removed every date in
    /// UserDefaults is a whole second or exactly half of one, and the order is still the old list's.
    @Test(arguments: oldListShapes)
    func aFavoriteGivenBackShowsOnlyItsOwnPlace(_ shape: [String]) throws {
        let defaults = try ScratchDefaults()
        let itemIDs = (0..<4).map { _ in UUID() }
        let legacy = shape.map { $0.hasPrefix("L") ? "vault:\(itemIDs[Int($0.dropFirst())!].uuidString):0" : $0 }
        defaults.defaults.set(legacy, forKey: "favorites")
        let store = FavoritesStore(defaults: defaults.defaults)
        store.upgradeLegacyList()
        var state = LockedContentState()
        state.importLegacy(
            LegacyLockedState(settings: [:], favorites: store.legacyLockedFavorites()),
            firstFileDirectories: Dictionary(uniqueKeysWithValues: itemIDs.map { ($0, [0: "Book"]) }))
        store.removeLegacyList()

        for (index, itemID) in itemIDs.enumerated() where shape.contains("L\(index)") {
            store.insert(state.giveBack(item: itemID, restoredAt: "Restored \(index)").favorites)
            let stored = (defaults.defaults.array(forKey: "favoriteFolders") as? [[String: Any]]) ?? []
            for date in stored.compactMap({ $0["added"] as? Date }) {
                let halves = date.timeIntervalSinceReferenceDate * 2
                #expect(halves == halves.rounded(), "\(date.timeIntervalSinceReferenceDate) after giving back L\(index)")
            }
        }

        var seen = Set<String>()
        let expectedOrder = shape
            .map { $0.hasPrefix("L") ? "folder:Restored \($0.dropFirst())/Book" : $0 }
            .filter { BookID.folderPath(of: $0) != nil && seen.insert($0).inserted }
        #expect(store.bookIDs == expectedOrder)
        #expect(!defaultsMention("vault:", in: defaults))
    }

    /// Only the upgrade's dates are moved to a midpoint. A favorite added since carries a real
    /// time, fractional seconds included, and comes back with exactly that time.
    @Test func aFavoriteAddedSinceComesBackWithItsOwnTime() {
        let added = Date(timeIntervalSinceReferenceDate: 815_000_000.375)
        #expect(FavoritesStore.visibleDate(ofReturning: added) == added)

        let itemID = UUID()
        var state = LockedContentState()
        state.addFavorite(LockedBookKey(itemID: itemID, directory: ""), at: added)
        let returned = state.giveBack(item: itemID, restoredAt: "Restored").favorites
        #expect(returned == [FavoriteEntry(bookID: "folder:Restored", added: added)])
    }

    /// Upgrading runs at every launch until it is done; it must never bring back a favorite that
    /// was removed since.
    @Test func upgradingAgainChangesNothing() throws {
        let defaults = try ScratchDefaults()
        defaults.defaults.set(["folder:A", "vault:\(UUID().uuidString):0"], forKey: "favorites")
        let store = FavoritesStore(defaults: defaults.defaults)
        store.upgradeLegacyList()
        store.remove("folder:A")
        store.upgradeLegacyList()
        #expect(store.bookIDs.isEmpty)
        #expect(defaults.keys == ["favoriteFolders", "favorites"])
    }

    /// Interrupted after the new list was written: the next launch finishes the job.
    @Test func anInterruptedUpgradeFinishes() throws {
        let defaults = try ScratchDefaults()
        defaults.defaults.set(["folder:A", "folder:B"], forKey: "favorites")
        let store = FavoritesStore(defaults: defaults.defaults)
        store.upgradeLegacyList()
        defaults.defaults.set(["folder:A", "folder:B"], forKey: "favorites")
        store.upgradeLegacyList()
        #expect(store.bookIDs == ["folder:A", "folder:B"])
        #expect(defaults.keys == ["favoriteFolders"])
    }

    @Test func inOrderAddedIsTotal() {
        let tie = Self.day(1)
        let entries = [
            FavoriteEntry(bookID: "folder:B", added: tie),
            FavoriteEntry(bookID: "folder:A", added: tie),
            FavoriteEntry(bookID: "folder:C", added: Self.day(0)),
        ]
        for _ in 0..<10 {
            #expect(FavoriteEntry.inOrderAdded(entries.shuffled()).map(\.bookID) == ["folder:C", "folder:A", "folder:B"])
        }
    }

    /// A favorite keeps its place across a lock: it leaves the store for the record with its time.
    @Test func aLockedFavoriteKeepsItsPlaceInTheMergedOrder() throws {
        let defaults = try ScratchDefaults()
        let store = FavoritesStore(defaults: defaults.defaults)
        for (day, id) in ["folder:A", "folder:Secret", "folder:C"].enumerated() { store.add(id, at: Self.day(day)) }
        let itemID = UUID()
        var state = LockedContentState()
        state.takeIn(
            lockOfFolderAt: "Secret", intoItem: itemID, bookDirectories: [""],
            visible: VisibleBookState(settings: [:], favorites: store.entries(atOrBelow: "Secret")))
        store.removeFavorites { BookID.isFolderBook($0, atOrBelow: "Secret") }
        let locked = state.favorites.map { FavoriteEntry(bookID: BookID.locked($0.key), added: $0.value) }
        #expect(FavoriteEntry.inOrderAdded(store.entries + locked).map(\.bookID) == [
            "folder:A", BookID.locked(LockedBookKey(itemID: itemID, directory: "")), "folder:C",
        ])
    }
}

@Suite("Favorites resolution")
struct FavoritesResolutionTests {
    let itemID = UUID()

    func key(_ directory: String) -> LockedBookKey {
        LockedBookKey(itemID: itemID, directory: directory)
    }

    func id(_ directory: String) -> String {
        BookID.locked(key(directory))
    }

    /// A series locked as one item: its own pages, two chapters, and a sibling sharing a prefix.
    var listing: LockedBookListing {
        .listed(books: [key(""), key("Ch 1"), key("Ch 2"), key("Vol 10")], itemsWithNoListedBook: [])
    }

    @Test func favoritesShowInTheOrderTheyWereAdded() {
        let result = FavoritesResolution.resolve(["folder:B", id("Ch 1"), "folder:A"], lockedBooks: listing, folderExists: { _ in true })
        #expect(result.shown == [.folder(relativePath: "B"), .lockedBook(key("Ch 1")), .folder(relativePath: "A")])
        #expect(result.gone.isEmpty)
    }

    /// The reading model: a folder with something to read below it is a shelf, even when it has
    /// pages of its own.
    @Test func aDirectoryWithBooksBelowItIsALockedShelf() {
        let result = FavoritesResolution.resolve([id("")], lockedBooks: listing, folderExists: { _ in true })
        #expect(result.shown == [.lockedShelf(key(""))])
        let shelfOnly = FavoritesResolution.resolve(
            [id("Series")], lockedBooks: .listed(books: [key("Series/Vol 1"), key("Series/Vol 2")], itemsWithNoListedBook: []),
            folderExists: { _ in true })
        #expect(shelfOnly.shown == [.lockedShelf(key("Series"))])
    }

    /// "Vol 10" is not inside "Vol 1", so a favorite of "Vol 1" with nothing else has nothing to show.
    @Test func aSiblingSharingAPrefixDoesNotMakeAShelf() {
        let result = FavoritesResolution.resolve([id("Vol 1")], lockedBooks: listing, folderExists: { _ in true })
        #expect(result.shown.isEmpty)
        #expect(result.gone == [id("Vol 1")])
    }

    /// While locked, the result is exactly what it would be without the locked favorites.
    @Test func whileLockedALockedFavoriteLeavesNoTrace() {
        let exists: (String) -> Bool = { $0 != "Gone" }
        let withLocked = FavoritesResolution.resolve(
            ["folder:A", id(""), id("Ch 1"), "folder:Gone"], lockedBooks: .unavailable, folderExists: exists)
        let without = FavoritesResolution.resolve(["folder:A", "folder:Gone"], lockedBooks: .unavailable, folderExists: exists)
        #expect(withLocked == without)
        let onlyLocked = FavoritesResolution.resolve([id(""), id("Ch 2")], lockedBooks: .unavailable, folderExists: exists)
        #expect(onlyLocked == FavoritesResolution())
    }

    @Test func aFavoriteWhoseFolderIsGoneIsDropped() {
        let result = FavoritesResolution.resolve(
            ["folder:A", "folder:Gone"], lockedBooks: .unavailable, folderExists: { $0 == "A" })
        #expect(result.shown == [.folder(relativePath: "A")])
        #expect(result.gone == ["folder:Gone"])
    }

    @Test func aLockedFavoriteNoLongerInTheVaultIsDroppedOnlyWhileOpen() {
        let missing = BookID.locked(LockedBookKey(itemID: UUID(), directory: ""))
        let open = FavoritesResolution.resolve([missing], lockedBooks: listing, folderExists: { _ in true })
        #expect(open.gone == [missing])
        let locked = FavoritesResolution.resolve([missing], lockedBooks: .unavailable, folderExists: { _ in true })
        #expect(locked.gone.isEmpty)
    }

    /// A damaged item still exists and may be readable by another version of the app.
    @Test func aFavoriteInADamagedItemIsKeptButNotShown() {
        let result = FavoritesResolution.resolve(
            [id("Ch 1"), id("")], lockedBooks: .listed(books: [], itemsWithNoListedBook: [itemID]), folderExists: { _ in true })
        #expect(result == FavoritesResolution())
    }

    @Test func anIDOfAnUnknownKindIsKeptButNotShown() {
        let result = FavoritesResolution.resolve(
            ["shelf:Future", "vault:\(itemID.uuidString):0"], lockedBooks: listing, folderExists: { _ in false })
        #expect(result == FavoritesResolution())
    }
}
