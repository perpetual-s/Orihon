import Foundation

/// What the reader remembers about one book.
public struct BookSettings: Codable, Equatable, Sendable {
    /// The first page of the screen the reader was last on.
    public var lastPage = 0
    public var direction = ReadingDirection.rightToLeft
    public var coverStandsAlone = true
    public var layout = LayoutPreference.auto
    /// When the book was last opened, for sorting by "Recently read". `nil` in entries written
    /// before this was recorded; such a book still counts as opened.
    public var lastOpened: Date?
    /// Marked unread by the owner (`markUnread()`): the entry is kept for the book's reading
    /// options, and everything that asks whether the book was opened reads it as never opened.
    /// Opening the book clears it. Entries written before it existed read as opened.
    public var isUnread = false

    public init() {}

    // Each field falls back to its default on its own, so entries written by an older or
    // newer version of the app still open instead of resetting everything.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = BookSettings()
        lastPage = (try? container.decodeIfPresent(Int.self, forKey: .lastPage)) ?? defaults.lastPage
        direction = (try? container.decodeIfPresent(ReadingDirection.self, forKey: .direction)) ?? defaults.direction
        coverStandsAlone = (try? container.decodeIfPresent(Bool.self, forKey: .coverStandsAlone)) ?? defaults.coverStandsAlone
        layout = (try? container.decodeIfPresent(LayoutPreference.self, forKey: .layout)) ?? defaults.layout
        lastOpened = try? container.decodeIfPresent(Date.self, forKey: .lastOpened)
        isUnread = (try? container.decodeIfPresent(Bool.self, forKey: .isUnread)) ?? defaults.isUnread
    }

    /// Forgets the reading and keeps the options: the book reads as never opened, starts at its
    /// first page next time, and keeps its direction, cover option and layout, which describe
    /// the book rather than how far it was read.
    public mutating func markUnread() {
        lastPage = 0
        lastOpened = nil
        isUnread = true
    }
}

/// Per-book reader state, keyed by the book's stable ID (see `BookID`).
///
/// A visible book's entry is in UserDefaults; this is the only code that reads or writes those
/// entries, so moving a book's state or deleting it touches one type. A key holds the book ID and
/// nothing else. A locked book's settings go through `lockedBooks` to the vault's record while the
/// vault is open and are dropped while it is locked: no `vault:` ID is ever written to
/// UserDefaults, whichever caller saves.
public struct BookSettingsStore {
    private static let keyPrefix = "book."

    private let defaults: UserDefaults
    private let lockedBooks: LockedBookSettingsRoute

    public init(defaults: UserDefaults = .standard, lockedBooks: LockedBookSettingsRoute = .shared) {
        self.defaults = defaults
        self.lockedBooks = lockedBooks
    }

    public func settings(forBookID bookID: String) -> BookSettings {
        savedSettings(forBookID: bookID) ?? BookSettings()
    }

    /// The book's entry, or `nil` when it has none, which means it has never been opened: an
    /// entry is written when a book opens (`recordOpening`) and whenever the reader saves.
    /// An entry that cannot be read still counts as opened, with the defaults; one marked unread
    /// (`isUnread`) does not, though it is returned for its reading options. A locked book has
    /// none while the vault is locked.
    public func savedSettings(forBookID bookID: String) -> BookSettings? {
        if BookID.isLocked(bookID) { return lockedBooks.savedSettings(forBookID: bookID) }
        guard let data = defaults.data(forKey: Self.key(forBookID: bookID)) else { return nil }
        return Self.decode(data)
    }

    public func save(_ settings: BookSettings, forBookID bookID: String) {
        if BookID.isLocked(bookID) { return lockedBooks.save(settings, forBookID: bookID) }
        guard let data = try? PropertyListEncoder().encode(settings) else { return }
        defaults.set(data, forKey: Self.key(forBookID: bookID))
    }

    /// Marks the book as opened at `date`: its entry, created with the defaults if it has none,
    /// gets `lastOpened` set, stops being marked unread, and keeps everything else. The reader
    /// saves only when the page changes, so without this a book opened and closed on its first
    /// page would still read as never opened. Call it before the reader loads the settings, which
    /// it saves back whole.
    public func recordOpening(ofBookID bookID: String, at date: Date = Date()) {
        var settings = savedSettings(forBookID: bookID) ?? BookSettings()
        settings.lastOpened = date
        settings.isUnread = false
        save(settings, forBookID: bookID)
    }

    /// Marks the book unread (`BookSettings.markUnread()`), a locked one in the vault's record.
    /// Returns false, changing nothing, when it has no reading to clear: no entry, or already
    /// unread.
    ///
    /// A locked book's change goes through `save`, which the record writes at once: it is not a
    /// page turn, since it also clears the date and sets the mark.
    @discardableResult
    public func markUnread(bookID: String) -> Bool {
        guard var settings = savedSettings(forBookID: bookID), !settings.isUnread else { return false }
        settings.markUnread()
        save(settings, forBookID: bookID)
        return true
    }

    /// Marks unread every visible book at or below the folder at `relativePath` that has reading
    /// to clear, the folder's own pages included; returns how many changed.
    @discardableResult
    public func markUnread(atOrBelow relativePath: String) -> Int {
        var changed = 0
        for (bookID, var settings) in settings(atOrBelow: relativePath) where !settings.isUnread {
            settings.markUnread()
            save(settings, forBookID: bookID)
            changed += 1
        }
        return changed
    }

    /// How many visible books at or below the folder at `relativePath` have reading to clear:
    /// what `markUnread(atOrBelow:)` would change, for asking first.
    public func openedBookCount(atOrBelow relativePath: String) -> Int {
        settings(atOrBelow: relativePath).values.count(where: { !$0.isUnread })
    }

    /// When each visible book with an entry was last opened, by book ID. An entry written before
    /// openings were recorded counts as opened long ago (`Date.distantPast`), so it sorts after
    /// every dated one but before books never opened; one marked unread is left out, as never
    /// opened. Locked books' dates are in the vault's record (`LockedContentState.lastRead`).
    public func lastOpenedDates() -> [String: Date] {
        var dates: [String: Date] = [:]
        for (bookID, data) in visibleEntries() {
            let settings = try? PropertyListDecoder().decode(BookSettings.self, from: data)
            if settings?.isUnread == true { continue }
            dates[bookID] = settings?.lastOpened ?? .distantPast
        }
        return dates
    }

    /// The entries of the folder at `relativePath` and of every book below it, by book ID, for a
    /// lock to take into the vault, unread ones included for their options.
    public func settings(atOrBelow relativePath: String) -> [String: BookSettings] {
        var found: [String: BookSettings] = [:]
        for (bookID, data) in visibleEntries() where BookID.isFolderBook(bookID, atOrBelow: relativePath) {
            found[bookID] = Self.decode(data)
        }
        return found
    }

    /// Saves the entries a removed lock gives back. A book that already has an entry keeps it.
    public func restore(_ entries: [String: BookSettings]) {
        for (bookID, settings) in entries where !BookID.isLocked(bookID) && savedSettings(forBookID: bookID) == nil {
            save(settings, forBookID: bookID)
        }
    }

    /// Removes the entry of every visible book whose ID matches, by key, whatever it holds: a key
    /// naming a folder that is now locked must go even if its value is not a settings entry.
    public func removeSettings(whereBookID matches: (String) -> Bool) {
        for key in storedKeys() {
            guard let bookID = Self.bookID(ofKey: key) else { continue }
            if !BookID.isLocked(bookID) && matches(bookID) {
                defaults.removeObject(forKey: key)
            }
        }
    }

    /// Moves every visible book's entry to the one spelling of its key that lookups use
    /// (`key(forBookID:)`). Builds before 2026-11-27 saved under the spelling the caller had, so
    /// the reader's entry for a book with a Hangul name could not be found by the library. Run
    /// at launch, before anything reads an entry; it writes nothing when every key is already
    /// spelled that way. Where more than one spelling holds an entry, the one opened last is
    /// kept: it is where the reader really was.
    public func adoptOneSpellingForKeys() {
        for key in storedKeys() {
            guard let bookID = Self.bookID(ofKey: key) else { continue }
            let wanted = Self.key(forBookID: bookID)
            // Unit for unit: Swift's own comparison calls the spellings equal.
            guard !BookID.isLocked(bookID), !wanted.unicodeScalars.elementsEqual(key.unicodeScalars),
                  let data = defaults.data(forKey: key) else { continue }
            let isOlder = defaults.data(forKey: wanted).map {
                (Self.decode($0).lastOpened ?? .distantPast) >= (Self.decode(data).lastOpened ?? .distantPast)
            } ?? false
            if !isOlder { defaults.set(data, forKey: wanted) }
            defaults.removeObject(forKey: key)
        }
    }

    // MARK: Entries earlier builds left

    /// The `book.vault:` entries that builds before the vault kept a record wrote, by their old
    /// book ID, for the one-time import (`LegacyLockedState`).
    public func legacyLockedSettings() -> [String: BookSettings] {
        var found: [String: BookSettings] = [:]
        for key in storedKeys() {
            guard let bookID = Self.lockedBookID(ofKey: key) else { continue }
            found[bookID] = defaults.data(forKey: key).map(Self.decode) ?? BookSettings()
        }
        return found
    }

    /// Deletes every `book.vault:` entry, once they are safely in the vault's record.
    public func removeLegacyLockedSettings() {
        for key in storedKeys() where Self.lockedBookID(ofKey: key) != nil {
            defaults.removeObject(forKey: key)
        }
    }

    /// The book ID a settings key holds; `nil` for any other key.
    private static func bookID(ofKey key: String) -> String? {
        key.removingPrefix(keyPrefix)
    }

    private static func lockedBookID(ofKey key: String) -> String? {
        bookID(ofKey: key).flatMap { BookID.isLocked($0) ? $0 : nil }
    }

    /// Every visible book's entry. Entries of locked books that an earlier build left are not
    /// visible books.
    private func visibleEntries() -> [(bookID: String, data: Data)] {
        storedKeys().compactMap { key in
            guard let bookID = Self.bookID(ofKey: key), !BookID.isLocked(bookID),
                  let data = defaults.data(forKey: key) else { return nil }
            return (bookID, data)
        }
    }

    /// Every key UserDefaults holds, each exactly as it is stored.
    ///
    /// Read through Objective-C on purpose. As a Swift dictionary, `dictionaryRepresentation()`
    /// keeps two keys that differ only in spelling (composed and decomposed Hangul) as one,
    /// since Swift calls them equal, and which of the two survives varies from run to run: a
    /// loop over it would leave one of them stored, where it would go on naming a folder after
    /// its lock. UserDefaults itself keeps them apart and looks each up by its own spelling.
    private func storedKeys() -> [String] {
        let stored = defaults.perform(#selector(UserDefaults.dictionaryRepresentation))?.takeUnretainedValue()
        guard let stored = stored as? NSDictionary else {
            // Not expected. The keys as Swift shows them, so a lock still removes what it can
            // see instead of removing nothing.
            return Array(defaults.dictionaryRepresentation().keys)
        }
        return stored.allKeys.compactMap { $0 as? String }
    }

    private static func decode(_ data: Data) -> BookSettings {
        (try? PropertyListDecoder().decode(BookSettings.self, from: data)) ?? BookSettings()
    }

    /// The UserDefaults key of a visible book's entry, always in the composed spelling of its
    /// ID. UserDefaults matches keys unit for unit, while a book's ID arrives spelled as its path
    /// was read: composed in a folder listing, decomposed where Foundation resolved the path, as
    /// for the reader. Hangul, and kana with voicing marks, differ between the two, so without
    /// this a place the reader saved was never found by the library's cell for the same book.
    private static func key(forBookID bookID: String) -> String {
        keyPrefix + bookID.precomposedStringWithCanonicalMapping
    }
}
