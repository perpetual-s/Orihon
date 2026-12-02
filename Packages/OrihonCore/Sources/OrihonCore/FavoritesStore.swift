import Foundation

/// A favorite with when it was added. Favorites are shown in that order by default, visible and
/// locked ones together, so a favorite keeps its place when its folder is locked and unlocked.
public struct FavoriteEntry: Hashable, Sendable {
    public let bookID: String
    public let added: Date

    public init(bookID: String, added: Date) {
        self.bookID = bookID
        self.added = added
    }

    /// Oldest first; equal times by ID, so the order is the same every time.
    public static func inOrderAdded(_ entries: [FavoriteEntry]) -> [FavoriteEntry] {
        entries.sorted { ($0.added, $0.bookID) < ($1.added, $1.bookID) }
    }
}

/// The visible books and shelves marked as favorites, with when each was added, in UserDefaults.
///
/// A favorite is a `folder:` book ID and a path below Documents. Locked favorites are kept in the
/// vault's record (`LockedContentState`); this store refuses any `vault:` ID. When a folder is
/// locked, its favorites move into the record (`LockedContentState.takeIn`) and are removed here.
///
/// All favorites live in one key, as an array of `id` and `added` pairs, so every change is a
/// single write. This is the only code that reads or writes that key and the old list it
/// replaces.
public struct FavoritesStore {
    static let key = "favoriteFolders"
    /// Earlier builds kept one plain ordered list of IDs, locked books' included.
    static let legacyKey = "favorites"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Every favorite, oldest first. Malformed entries, and any locked one, are skipped.
    public var entries: [FavoriteEntry] {
        let stored = (defaults.array(forKey: Self.key) ?? []).compactMap { element -> FavoriteEntry? in
            guard let fields = element as? [String: Any],
                  let bookID = fields["id"] as? String, !BookID.isLocked(bookID),
                  let added = fields["added"] as? Date
            else { return nil }
            return FavoriteEntry(bookID: bookID, added: added)
        }
        return Self.firstOfEach(FavoriteEntry.inOrderAdded(stored))
    }

    public var bookIDs: [String] {
        entries.map(\.bookID)
    }

    public func contains(_ bookID: String) -> Bool {
        entries.contains { $0.bookID == bookID }
    }

    /// Adds a favorite; one that is already there keeps its place.
    public func add(_ bookID: String, at date: Date = Date()) {
        insert([FavoriteEntry(bookID: bookID, added: date)])
    }

    /// Adds favorites with the times they carry, such as those a removed lock gives back. One
    /// already there keeps its own time; locked IDs are refused.
    public func insert(_ added: [FavoriteEntry]) {
        var all = entries
        let countBefore = all.count
        var known = Set(all.map(\.bookID))
        for entry in added where !BookID.isLocked(entry.bookID) && !known.contains(entry.bookID) {
            all.append(entry)
            known.insert(entry.bookID)
        }
        if all.count != countBefore { write(FavoriteEntry.inOrderAdded(all)) }
    }

    public func remove(_ bookID: String) {
        removeFavorites { $0 == bookID }
    }

    /// Removes every favorite whose ID matches.
    public func removeFavorites(whereBookID matches: (String) -> Bool) {
        let all = entries
        let kept = all.filter { !matches($0.bookID) }
        if kept.count != all.count { write(kept) }
    }

    /// The favorites of the folder at `relativePath` and of everything below it, for a lock to
    /// take into the vault.
    public func entries(atOrBelow relativePath: String) -> [FavoriteEntry] {
        entries.filter { BookID.isFolderBook($0.bookID, atOrBelow: relativePath) }
    }

    // MARK: The list earlier builds kept

    /// The time given to the visible favorite of `rank` among the old list's visible favorites:
    /// one second apart from the reference date on, so their order is kept and anything added now
    /// comes after. Ranked among visible favorites only, so the dates left in UserDefaults are
    /// consecutive and show nothing of the locked entries that sat between them.
    static func legacyAddedDate(visibleRank rank: Int) -> Date {
        Date(timeIntervalSinceReferenceDate: TimeInterval(rank))
    }

    /// The upgrade's dates all fall before this; anything added since is decades later.
    private static let legacyDatesEnd = Date(timeIntervalSinceReferenceDate: 86_400)

    /// The date a favorite of the old list gets back in UserDefaults when its lock is removed. Its
    /// date in the vault's record is a fraction of the gap between its visible neighbours that
    /// tells how many locked favorites shared that gap; back outside it takes the gap's midpoint,
    /// which shows only its own place. Several from one gap tie and fall in order by ID. Every
    /// other date is kept.
    static func visibleDate(ofReturning added: Date) -> Date {
        let seconds = added.timeIntervalSinceReferenceDate
        guard added < legacyDatesEnd, seconds != seconds.rounded(.down) else { return added }
        return Date(timeIntervalSinceReferenceDate: seconds.rounded(.down) + 0.5)
    }

    /// Moves the visible favorites of the old list into this store, with times that keep their
    /// order, and makes the old list name no visible folder: each is replaced by `""`, so locked
    /// entries keep their places until the first unlock imports them
    /// (`legacyLockedFavorites()`). Safe to run at every launch; once done it changes nothing.
    public func upgradeLegacyList() {
        guard let legacy = defaults.stringArray(forKey: Self.legacyKey) else { return }
        if defaults.object(forKey: Self.key) == nil {
            var seen = Set<String>()
            var visible: [FavoriteEntry] = []
            for bookID in legacy where BookID.folderPath(of: bookID) != nil && seen.insert(bookID).inserted {
                visible.append(FavoriteEntry(bookID: bookID, added: Self.legacyAddedDate(visibleRank: visible.count)))
            }
            // Written even when empty while locked entries wait, so this part runs once.
            defaults.set(Self.encode(visible), forKey: Self.key)
        }
        let waiting = Self.waitingList(legacy)
        if !waiting.contains(where: BookID.isLocked) {
            removeLegacyList()
        } else if waiting != legacy {
            defaults.set(waiting, forKey: Self.legacyKey)
        }
    }

    /// The locked favorites of the old list, for the one-time import. Each is dated between its
    /// visible neighbours' dates (`legacyAddedDate(visibleRank:)`), a run of them spread evenly
    /// over the gap, so the old list's order is kept; that precision lives only in the vault's
    /// record.
    public func legacyLockedFavorites() -> [FavoriteEntry] {
        var found: [FavoriteEntry] = []
        var visibleBefore = 0
        var run: [String] = []
        func dateRun() {
            for (index, bookID) in run.enumerated() {
                let offset = Double(index + 1) / Double(run.count + 1)
                found.append(FavoriteEntry(
                    bookID: bookID, added: Date(timeIntervalSinceReferenceDate: Double(visibleBefore - 1) + offset)))
            }
            run = []
        }
        for bookID in Self.waitingList(defaults.stringArray(forKey: Self.legacyKey) ?? []) {
            if BookID.isLocked(bookID) {
                run.append(bookID)
            } else {
                dateRun()
                visibleBefore += 1
            }
        }
        dateRun()
        return found
    }

    /// The old list as it waits for the import: each visible favorite, counted once, as `""`,
    /// locked entries as they were, anything else dropped. A `""` stands for the visible favorite
    /// of the same rank, so the locked entries keep their places without any folder being named.
    private static func waitingList(_ legacy: [String]) -> [String] {
        var seen = Set<String>()
        return legacy.compactMap { bookID in
            if BookID.isLocked(bookID) || bookID.isEmpty { return bookID }
            guard BookID.folderPath(of: bookID) != nil, seen.insert(bookID).inserted else { return nil }
            return ""
        }
    }

    /// Deletes the old list, once its locked favorites are safely in the vault's record.
    public func removeLegacyList() {
        defaults.removeObject(forKey: Self.legacyKey)
        if entries.isEmpty { defaults.removeObject(forKey: Self.key) }
    }

    /// With nothing left the key is removed rather than kept as an empty list, unless the old
    /// list is still waiting, when the key records that the upgrade is done.
    private func write(_ entries: [FavoriteEntry]) {
        if entries.isEmpty && defaults.object(forKey: Self.legacyKey) == nil {
            defaults.removeObject(forKey: Self.key)
        } else {
            defaults.set(Self.encode(entries), forKey: Self.key)
        }
    }

    private static func encode(_ entries: [FavoriteEntry]) -> [[String: Any]] {
        entries.map { ["id": $0.bookID, "added": $0.added] }
    }

    /// Each ID once, at its earliest place; `entries` is in the order added.
    private static func firstOfEach(_ entries: [FavoriteEntry]) -> [FavoriteEntry] {
        var seen = Set<String>()
        return entries.filter { seen.insert($0.bookID).inserted }
    }
}
