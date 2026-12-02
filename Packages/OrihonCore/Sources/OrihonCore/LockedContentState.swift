import Foundation

/// Everything the app remembers about locked content: each locked book's settings (page,
/// direction, cover option, layout, when last opened), the locked favorites with when each was
/// added, the folder each locked folder was taken from, and how the owner has arranged the
/// locked books into folders (`LockedFolders`).
///
/// It is kept only inside the vault, as one sealed record (`record()`), read after the vault opens
/// and dropped from memory when it locks. Nothing of it is ever written to UserDefaults: there,
/// even a name-free key would show that locked books exist, how many were read or favorited, and
/// when.
public struct LockedContentState: Equatable, Sendable {
    /// The record's format. A record of a newer format is not read (`RecordError.newerFormat`),
    /// so that this version never overwrites what it does not understand.
    public static let currentFormatVersion = 1

    public private(set) var books: [LockedBookKey: BookSettings] = [:]
    /// Each favorite with when it was added, the order Favorites shows by default. A favorite may
    /// be a book or a shelf; which one is decided from the vault's listing when it is shown.
    public private(set) var favorites: [LockedBookKey: Date] = [:]
    /// For each item locked from inside a shelf, the path below Documents of the folder it lay
    /// in, so removing its lock can put it back there. An item locked from the top of Documents
    /// has none, and neither has one locked before this was kept; both go back to the top. It
    /// names a visible folder, and like everything here it is kept only inside the vault: outside
    /// it, the entry would say that something from that folder is locked.
    public private(set) var origins: [UUID: String] = [:]
    /// For each locked book the owner has moved, the locked folder it is shown in: names joined
    /// by "/", `""` for the top of the locked books. A book never moved has no entry and lies
    /// where it was locked (`LockedBookPlace.asLocked`). Only `LockedFolders` changes these.
    public private(set) var places: [LockedBookKey: String] = [:]
    /// The locked folders the owner made, by path, so that one holding nothing is still shown.
    /// A folder that books lie in needs no entry.
    public private(set) var madeFolders: Set<String> = []

    public init() {}

    /// Shows `book` in `folder`, or where it was locked for `nil`. For `LockedFolders`, which
    /// holds the rules.
    mutating func setPlace(_ folder: String?, for book: LockedBookKey) {
        places[book] = folder
    }

    /// For `LockedFolders`, which holds the rules.
    mutating func setMadeFolders(_ folders: Set<String>) {
        madeFolders = folders
    }

    public func settings(for book: LockedBookKey) -> BookSettings? {
        books[book]
    }

    public mutating func save(_ settings: BookSettings, for book: LockedBookKey) {
        books[book] = settings
    }

    /// As `BookSettingsStore.recordOpening`: the entry, created if needed, is dated, stops being
    /// marked unread, and keeps everything else.
    public mutating func recordOpening(of book: LockedBookKey, at date: Date) {
        var settings = books[book] ?? BookSettings()
        settings.lastOpened = date
        settings.isUnread = false
        books[book] = settings
    }

    /// When the book was last opened, for "Recently read": `nil` if never or marked unread since,
    /// and long ago for an entry with no date, as for visible books
    /// (`BookSettingsStore.lastOpenedDates()`).
    public func lastRead(_ book: LockedBookKey) -> Date? {
        guard let settings = books[book], !settings.isUnread else { return nil }
        return settings.lastOpened ?? .distantPast
    }

    public func isFavorite(_ key: LockedBookKey) -> Bool {
        favorites[key] != nil
    }

    /// Adds a favorite; one already there keeps the time it was first added.
    public mutating func addFavorite(_ key: LockedBookKey, at date: Date) {
        if favorites[key] == nil { favorites[key] = date }
    }

    public mutating func removeFavorite(_ key: LockedBookKey) {
        favorites[key] = nil
    }

    /// The folder, below Documents, that item `itemID` was locked from; `nil` for the top of
    /// Documents and for an item locked before this was kept.
    public func origin(of itemID: UUID) -> String? {
        origins[itemID]
    }

    /// Remembers that the folder now locked as `itemID` lay at `folderPath` below Documents.
    /// Only the folder it lay in is kept; a folder at the top of Documents has none.
    public mutating func recordOrigin(of itemID: UUID, lockedFromFolderAt folderPath: String) {
        origins[itemID] = PathNames.parent(of: folderPath)
    }

    /// Every vault item something is remembered about.
    public var itemIDs: Set<UUID> {
        Set(books.keys.map(\.itemID)).union(favorites.keys.map(\.itemID)).union(origins.keys)
            .union(places.keys.map(\.itemID))
    }

    /// Forgets everything about these items, as when they are deleted from the vault.
    public mutating func removeItems(_ ids: Set<UUID>) {
        books = books.filter { !ids.contains($0.key.itemID) }
        favorites = favorites.filter { !ids.contains($0.key.itemID) }
        origins = origins.filter { !ids.contains($0.key) }
        // A folder the owner made stays, empty if need be: it is theirs to remove.
        places = places.filter { !ids.contains($0.key.itemID) }
    }

    /// Forgets everything about `deleted`, books deleted from items that are still in the vault:
    /// their settings and where they are shown, and their favorites. `remaining` is every book
    /// those items still hold: a favorite of a folder inside an item (a locked shelf) goes too
    /// once no book is left in or below it, and stays while one is. Where an item was locked
    /// from is kept, for the day its lock is removed.
    public mutating func removeBooks(_ deleted: Set<LockedBookKey>, leaving remaining: [LockedBookKey]) {
        books = books.filter { !deleted.contains($0.key) }
        places = places.filter { !deleted.contains($0.key) }
        let items = Set(deleted.map(\.itemID))
        favorites = favorites.filter { favorite, _ in
            !items.contains(favorite.itemID) || remaining.contains { favorite.contains($0) }
        }
    }

    /// Forgets every item not in `kept`: state left for items that are gone from the vault, by a
    /// crash between restoring a folder and removing its state, for example.
    public mutating func removeItems(notIn kept: Set<UUID>) {
        removeItems(itemIDs.subtracting(kept))
    }
}

// MARK: - The record

extension LockedContentState {
    public enum RecordError: Error, Equatable {
        /// Not a record of any format this version knows.
        case unreadable
        /// A record written by a newer version of the app.
        case newerFormat
    }

    /// The state as the bytes the vault seals. The same state always gives the same bytes.
    public func record() throws -> Data {
        let stored = StoredRecord(
            formatVersion: Self.currentFormatVersion,
            books: books.map { StoredBook(item: $0.key.itemID, directory: $0.key.directory, settings: $0.value) }
                .sorted { ($0.item.uuidString, $0.directory) < ($1.item.uuidString, $1.directory) },
            favorites: favorites.map { StoredFavorite(item: $0.key.itemID, directory: $0.key.directory, added: $0.value) }
                .sorted { ($0.item.uuidString, $0.directory) < ($1.item.uuidString, $1.directory) },
            origins: origins.isEmpty ? nil : origins.map { StoredOrigin(item: $0.key, folder: $0.value) }
                .sorted { $0.item.uuidString < $1.item.uuidString },
            // Each entry's sort key is made once: thousands of books can have been arranged, and
            // a key made anew for every comparison took most of the time the record took to write.
            places: places.isEmpty ? nil : places
                .map { (key: ($0.key.itemID.uuidString, $0.key.directory), stored: StoredPlace(item: $0.key.itemID, directory: $0.key.directory, folder: $0.value)) }
                .sorted { $0.key < $1.key }.map(\.stored),
            folders: madeFolders.isEmpty ? nil : madeFolders.sorted())
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(stored)
    }

    /// Reads a record made by `record()`.
    public init(record: Data) throws {
        guard let version = try? JSONDecoder().decode(StoredVersion.self, from: record) else {
            throw RecordError.unreadable
        }
        guard version.formatVersion <= Self.currentFormatVersion else { throw RecordError.newerFormat }
        guard let stored = try? JSONDecoder().decode(StoredRecord.self, from: record) else {
            throw RecordError.unreadable
        }
        self.init()
        for book in stored.books {
            books[LockedBookKey(itemID: book.item, directory: book.directory)] = book.settings
        }
        for favorite in stored.favorites {
            favorites[LockedBookKey(itemID: favorite.item, directory: favorite.directory)] = favorite.added
        }
        for origin in stored.origins ?? [] {
            origins[origin.item] = origin.folder
        }
        for place in stored.places ?? [] {
            places[LockedBookKey(itemID: place.item, directory: place.directory)] = place.folder
        }
        madeFolders = Set(stored.folders ?? [])
    }

    private struct StoredVersion: Decodable {
        let formatVersion: Int
    }

    private struct StoredRecord: Codable {
        let formatVersion: Int
        let books: [StoredBook]
        let favorites: [StoredFavorite]
        /// Absent in records written before origins were kept, and left out while there are
        /// none, so such a record's bytes are what they were. A build from before then reads a
        /// record that has them, ignores them, and writes it back without: those folders then go
        /// back to the top of Documents, as they did then. The format version is therefore
        /// unchanged.
        let origins: [StoredOrigin]?
        /// The owner's arrangement of the locked books, absent while there is none, on the same
        /// terms as `origins`: a build from before it ignores both and writes the record back
        /// without them, so the books are then shown where they were locked again.
        let places: [StoredPlace]?
        let folders: [String]?
    }

    private struct StoredPlace: Codable {
        let item: UUID
        let directory: String
        let folder: String
    }

    private struct StoredBook: Codable {
        let item: UUID
        let directory: String
        let settings: BookSettings
    }

    private struct StoredOrigin: Codable {
        let item: UUID
        let folder: String
    }

    private struct StoredFavorite: Codable {
        let item: UUID
        let directory: String
        let added: Date
    }
}
