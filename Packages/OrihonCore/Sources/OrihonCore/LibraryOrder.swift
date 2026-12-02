import Foundation

/// How a list of books and shelves is ordered: by what, and which way round.
///
/// Stored as a short string (`"date.descending"`) under one global key per list kind, never per
/// folder, so no folder name ends up in a preference key.
public struct LibraryOrder: Hashable, Sendable {
    public enum Key: String, CaseIterable, Sendable {
        /// Natural (Finder) name order.
        case name
        /// The folder's modification date.
        case date
        /// When a book was last opened; a shelf counts its most recently opened book.
        case lastRead
        /// The order the items were added in; only Favorites has it.
        case added

        /// The direction a key starts in when it is picked: names from A, dates from newest,
        /// additions from oldest (the order Favorites has always had).
        public var defaultAscending: Bool {
            switch self {
            case .name, .added: true
            case .date, .lastRead: false
            }
        }
    }

    public var key: Key
    /// Names A to Z, dates oldest first.
    public var ascending: Bool

    public init(key: Key, ascending: Bool) {
        self.key = key
        self.ascending = ascending
    }

    /// `key` in the direction it starts in.
    public init(key: Key) {
        self.init(key: key, ascending: key.defaultAscending)
    }

    /// The library's default: natural name order, as the folders read in Finder.
    public static let libraryDefault = LibraryOrder(key: .name)
    /// Favorites' default: the order they were added in.
    public static let favoritesDefault = LibraryOrder(key: .added)
}

extension LibraryOrder: RawRepresentable {
    public var rawValue: String {
        "\(key.rawValue).\(ascending ? "ascending" : "descending")"
    }

    /// `nil` for anything this version does not know, so a caller falls back to its default.
    public init?(rawValue: String) {
        let parts = rawValue.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, let key = Key(rawValue: String(parts[0])) else { return nil }
        switch parts[1] {
        case "ascending": self.init(key: key, ascending: true)
        case "descending": self.init(key: key, ascending: false)
        default: return nil
        }
    }
}

/// What an item is sorted by. Names are compared by rank so that sorting thousands of items
/// never compares strings: a folder listing is already in natural name order.
public struct LibrarySortKeys: Sendable {
    /// The item's place in natural name order among the items being sorted.
    public var nameRank: Int
    /// The item's place in the order it was added; for a folder listing, the same as `nameRank`.
    public var addedRank: Int
    public var date: Date?
    /// `nil` for a book never opened, or a shelf holding none that was.
    public var lastRead: Date?

    public init(nameRank: Int, addedRank: Int, date: Date?, lastRead: Date?) {
        self.nameRank = nameRank
        self.addedRank = addedRank
        self.date = date
        self.lastRead = lastRead
    }
}

extension LibraryOrder {
    /// `items` in this order. Items with no date, or never read, come after the rest whichever
    /// way round, in name order, as do ties. The sort is total, so the result is the same
    /// every time.
    public func sorted<Item>(_ items: [Item], keys: (Item) -> LibrarySortKeys) -> [Item] {
        let keyed = items.map { (item: $0, keys: keys($0)) }
        return keyed.sorted { precedes($0.keys, $1.keys) }.map(\.item)
    }

    func precedes(_ lhs: LibrarySortKeys, _ rhs: LibrarySortKeys) -> Bool {
        switch key {
        case .name:
            return ascending ? lhs.nameRank < rhs.nameRank : lhs.nameRank > rhs.nameRank
        case .added:
            return ascending ? lhs.addedRank < rhs.addedRank : lhs.addedRank > rhs.addedRank
        case .date:
            return datePrecedes(lhs.date, rhs.date, lhs, rhs)
        case .lastRead:
            return datePrecedes(lhs.lastRead, rhs.lastRead, lhs, rhs)
        }
    }

    private func datePrecedes(_ lhsDate: Date?, _ rhsDate: Date?, _ lhs: LibrarySortKeys, _ rhs: LibrarySortKeys) -> Bool {
        switch (lhsDate, rhsDate) {
        case let (left?, right?) where left != right:
            return ascending ? left < right : left > right
        case (.some, nil):
            return true
        case (nil, .some):
            return false
        default:
            return lhs.nameRank < rhs.nameRank
        }
    }

    /// Each name's place in natural name order, for items not listed in that order (favorites).
    public static func nameRanks(of names: [String]) -> [Int] {
        var ranks = Array(repeating: 0, count: names.count)
        for (rank, index) in names.indices.sorted(by: { naturallyPrecedes(names[$0], names[$1]) }).enumerated() {
            ranks[index] = rank
        }
        return ranks
    }
}
