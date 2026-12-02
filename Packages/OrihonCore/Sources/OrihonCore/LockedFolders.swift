import Foundation

/// A locked book and the locked folder it is shown in.
public struct LockedBookPlace: Equatable, Sendable {
    public let key: LockedBookKey
    /// The folder's path: names joined by "/", `""` for the top of the locked books.
    public let folder: String
    /// What the book is called in that folder.
    public let name: String
    /// Whether the book's directory, as it was locked, holds other books too: a volume with a
    /// folder of extras inside it, say. The library shows such a folder as a shelf with its own
    /// pages first in it, and so is it shown here (`isOwnPages`).
    public let hadBooksBelow: Bool

    public init(key: LockedBookKey, folder: String, name: String, hadBooksBelow: Bool = false) {
        self.key = key
        self.folder = folder
        self.name = name
        self.hadBooksBelow = hadBooksBelow
    }

    /// Where a book lies by how it was locked: in a folder named for the locked folder (the vault
    /// item's title), then its directories inside it; a locked folder that is itself the book
    /// lies at the top under its own title. So what was locked as one shelf is shown as one.
    ///
    /// A book whose directory holds other books (`hadBooksBelow`) lies inside the folder of its
    /// own name, with them, as that folder's own pages: beside it, every volume with a folder
    /// of colour pages would show twice, once as a book and once as a folder, and moving the
    /// folder would leave the volume's pages behind.
    public static func asLocked(_ key: LockedBookKey, itemTitle: String, hadBooksBelow: Bool = false) -> LockedBookPlace {
        let names = [itemTitle] + (key.directory.isEmpty ? [] : PathNames.of(key.directory))
        let folder = hadBooksBelow ? names : Array(names.dropLast())
        return LockedBookPlace(
            key: key, folder: folder.joined(separator: "/"), name: names.last ?? itemTitle, hadBooksBelow: hadBooksBelow)
    }

    /// Every book of a listing where it lies as it was locked. `books` is each book's key with
    /// the title of its vault item; whether a book's directory holds other books is worked out
    /// from the listing itself.
    public static func asLocked(_ books: [(key: LockedBookKey, itemTitle: String)]) -> [LockedBookPlace] {
        // Every directory with a book somewhere below it, by item.
        var holdingBooks: Set<LockedBookKey> = []
        for book in books where !book.key.directory.isEmpty {
            var directory = book.key.directory
            while let parent = PathNames.parent(of: directory) {
                guard holdingBooks.insert(LockedBookKey(itemID: book.key.itemID, directory: parent)).inserted else { break }
                directory = parent
            }
            holdingBooks.insert(LockedBookKey(itemID: book.key.itemID, directory: ""))
        }
        return books.map { asLocked($0.key, itemTitle: $0.itemTitle, hadBooksBelow: holdingBooks.contains($0.key)) }
    }

    /// Whether the book is shown as the own pages of the folder it lies in: it was locked as a
    /// directory with other books in it, and still lies in the folder of its name. Moved out on
    /// its own, it is a book like any other.
    public var isOwnPages: Bool {
        hadBooksBelow && !folder.isEmpty && PathNames.of(folder).last == name
    }

    /// The folder's names and the book's, as a title that says where it is. A folder's own pages
    /// are named by the folder alone.
    public var pathNames: [String] {
        let folderNames = folder.isEmpty ? [] : PathNames.of(folder)
        return isOwnPages ? folderNames : folderNames + [name]
    }
}

/// The locked books as the owner has arranged them: which folders there are and what lies in
/// each. Worked out from the vault's listing and the record, and kept nowhere: it holds locked
/// titles, so it lives in memory only while the vault is open.
public struct LockedArrangement: Sendable {
    /// Every book with the folder it is shown in, in the order they were given.
    public let books: [LockedBookPlace]
    /// For each folder, the books directly in it, as positions in `books`.
    private let booksIn: [String: [Int]]
    /// For each folder, the books in it and in every folder below it.
    private let booksBelow: [String: [Int]]
    /// For each folder, the names of the folders directly in it, in the order first met.
    private let foldersIn: [String: [String]]
    /// Every folder there is, the top (`""`) included.
    private let known: Set<String>
    private let places: [LockedBookKey: Int]

    public init(asLocked: [LockedBookPlace], state: LockedContentState) {
        // A place or a made folder with an empty name in its path is not one the app writes (a
        // folder's name is never empty); it would show a book in no folder at all, or a folder
        // without a name. Such an entry is passed over, so the book lies where it was locked.
        let books = asLocked.map { book in
            guard let folder = state.places[book.key], Self.isPath(folder) else { return book }
            return LockedBookPlace(key: book.key, folder: folder, name: book.name, hadBooksBelow: book.hadBooksBelow)
        }
        var booksIn: [String: [Int]] = [:], booksBelow: [String: [Int]] = ["": Array(books.indices)]
        var foldersIn: [String: [String]] = [:]
        var known: Set<String> = [""]
        // A folder exists because a book lies in it or below it, or because the owner made it;
        // every folder on the way to one exists with it.
        func note(_ folder: String) {
            var path = ""
            for name in folder.isEmpty ? [] : PathNames.of(folder) {
                let child = LockedFolders.path(of: name, in: path)
                if known.insert(child).inserted { foldersIn[path, default: []].append(name) }
                path = child
            }
        }
        for (index, book) in books.enumerated() {
            note(book.folder)
            booksIn[book.folder, default: []].append(index)
            var path = ""
            for name in book.folder.isEmpty ? [] : PathNames.of(book.folder) {
                path = LockedFolders.path(of: name, in: path)
                booksBelow[path, default: []].append(index)
            }
        }
        for folder in state.madeFolders.sorted() where !folder.isEmpty && Self.isPath(folder) { note(folder) }
        self.books = books
        self.booksIn = booksIn
        self.booksBelow = booksBelow
        self.foldersIn = foldersIn
        self.known = known
        places = Dictionary(books.enumerated().map { ($0.element.key, $0.offset) }, uniquingKeysWith: { first, _ in first })
    }

    /// Whether `folder` reads as a folder's path: the top (`""`), or names none of which is empty.
    private static func isPath(_ folder: String) -> Bool {
        folder.isEmpty || !PathNames.of(folder).contains(where: \.isEmpty)
    }

    /// Whether `folder` is the top or a folder that exists.
    public func hasFolder(_ folder: String) -> Bool {
        known.contains(folder)
    }

    /// The names of the folders directly in `folder`, in no particular order.
    public func folders(in folder: String) -> [String] {
        foldersIn[folder] ?? []
    }

    /// The books directly in `folder`.
    public func books(in folder: String) -> [LockedBookPlace] {
        (booksIn[folder] ?? []).map { books[$0] }
    }

    /// The books in `folder` and in every folder below it, in the order they were given.
    public func books(atOrBelow folder: String) -> [LockedBookPlace] {
        (booksBelow[folder] ?? []).map { books[$0] }
    }

    /// How many books lie in `folder` or below it.
    public func bookCount(atOrBelow folder: String) -> Int {
        booksBelow[folder]?.count ?? 0
    }

    /// How many folders and books lie directly in `folder`: what a shelf's cell counts.
    public func itemCount(in folder: String) -> Int {
        (foldersIn[folder]?.count ?? 0) + (booksIn[folder]?.count ?? 0)
    }

    /// Where `book` is shown; `nil` for a book that is not listed.
    public func place(of book: LockedBookKey) -> LockedBookPlace? {
        places[book].map { books[$0] }
    }
}

/// What the owner does to arrange locked books without removing a lock: make a folder, move
/// books and folders into another, remove a folder that holds nothing.
///
/// A locked book is sealed inside the vault item it was locked with, under that item's key.
/// Putting it in another item would mean decrypting it and sealing it again, and removing a lock
/// to rearrange decrypts everything, for hours on a large library, with the pages lying in
/// Documents meanwhile (the owner's request, 2026-11-27: locked books could not be moved among
/// each other). So the arrangement is kept beside the books and not in them: the vault's record
/// notes, for each book that was moved, the folder it is shown in (`LockedContentState.places`),
/// and the folders the owner made (`madeFolders`). Nothing sealed is touched, so nothing can be
/// lost by it and every step is instant; a record that loses the arrangement shows the books
/// where they were locked again.
///
/// It is an arrangement of how locked books are shown, not of the files: removing a lock gives
/// the folder back as it was locked, to where it was locked from. A book keeps its name, and a
/// folder is known by its path, so two folders of one name in one place are one folder: a move
/// of a folder is refused where its name is taken, and a book may lie beside another of its
/// name, each still itself.
public struct LockedFolders: Sendable {
    public enum Failure: Error, Hashable {
        /// The name is empty, hidden, or holds a character a folder name may not.
        case invalidName
        /// A folder of that name is already there.
        case nameTaken
        /// The folder to make a folder in, or to move into, is not there.
        case destinationNotAFolder
        /// What was to be moved or removed is not a folder that exists.
        case notAFolder
        /// A folder cannot be moved into itself or into a folder inside it.
        case intoItself
        /// Only a folder that holds no book is removed.
        case notEmpty
    }

    /// A folder that was not moved, and why.
    public struct Refusal: Equatable, Sendable {
        public let name: String
        public let failure: Failure
    }

    /// Every locked book where it lies as it was locked, from the vault's listing.
    public let asLocked: [LockedBookPlace]

    public init(asLocked: [LockedBookPlace]) {
        self.asLocked = asLocked
    }

    public func arrangement(of state: LockedContentState) -> LockedArrangement {
        LockedArrangement(asLocked: asLocked, state: state)
    }

    /// The path of what is called `name` in `folder`.
    public static func path(of name: String, in folder: String) -> String {
        folder.isEmpty ? name : folder + "/" + name
    }

    /// `path` taken relative to `folder`: `""` for the folder itself, `nil` when it is neither
    /// the folder nor inside it. The top (`""`) holds everything.
    static func path(_ path: String, below folder: String) -> String? {
        folder.isEmpty ? path : PathNames.path(path, below: folder)
    }

    /// Makes an empty folder called `proposed` in `parent` and returns its path. The name goes
    /// by the rules of a folder made in the library (`LibraryFolders.validName`).
    @discardableResult
    public func createFolder(named proposed: String, in parent: String, state: inout LockedContentState) throws -> String {
        guard let name = LibraryFolders.validName(proposed) else { throw Failure.invalidName }
        let arrangement = arrangement(of: state)
        guard arrangement.hasFolder(parent) else { throw Failure.destinationNotAFolder }
        let folder = Self.path(of: name, in: parent)
        guard !arrangement.hasFolder(folder) else { throw Failure.nameTaken }
        state.setMadeFolders(state.madeFolders.union([folder]))
        return folder
    }

    /// Moves `books` and `folders` into `destination`, a folder that exists or the top (`""`),
    /// and returns the folders that could not go, each with why. A book or folder already there
    /// stays as it is; a book inside one of the folders goes with that folder; of folders one
    /// inside another, the outer one is moved.
    @discardableResult
    public func move(
        books: [LockedBookKey], folders: [String], into destination: String, state: inout LockedContentState
    ) throws -> [Refusal] {
        guard arrangement(of: state).hasFolder(destination) else { throw Failure.destinationNotAFolder }
        let asLockedFolder = Dictionary(asLocked.map { ($0.key, $0.folder) }, uniquingKeysWith: { first, _ in first })
        func show(_ book: LockedBookKey, in folder: String) {
            // No entry where that is where it was locked: the record stays as small as it can.
            state.setPlace(asLockedFolder[book] == folder ? nil : folder, for: book)
        }

        var refusals: [Refusal] = []
        let outermost = folders.enumerated().filter { index, folder in
            !folders.enumerated().contains { other, otherFolder in
                other != index && Self.path(folder, below: otherFolder) != nil && (folder != otherFolder || other < index)
            }
        }.map(\.element)
        // Everything is decided from the arrangement as it is before any of the move. It is the
        // size of the whole locked library, and working it out again for every folder froze the
        // screen for seconds when dozens of folders were moved among tens of thousands of books
        // (an independent review's measurement, 2026-11-27). Once is enough: the folders moved
        // are separate trees, so each move changes only the paths under its own folder and adds
        // one name in the destination, which `arrived` keeps. A name freed in the destination
        // by this same move still counts as taken; moving again settles it.
        let before = arrangement(of: state)
        let carried = Set(outermost.flatMap { before.books(atOrBelow: $0).map(\.key) })
        var arrived: Set<String> = []
        var madeFolders = state.madeFolders
        for folder in outermost {
            let name = PathNames.of(folder).last ?? folder
            guard !folder.isEmpty, before.hasFolder(folder) else {
                refusals.append(Refusal(name: name, failure: .notAFolder))
                continue
            }
            guard Self.path(destination, below: folder) == nil else {
                refusals.append(Refusal(name: name, failure: .intoItself))
                continue
            }
            let moved = Self.path(of: name, in: destination)
            guard moved != folder else { continue }
            guard !before.hasFolder(moved), arrived.insert(moved).inserted else {
                refusals.append(Refusal(name: name, failure: .nameTaken))
                continue
            }
            for book in before.books(atOrBelow: folder) {
                show(book.key, in: Self.rePathed(book.folder, from: folder, to: moved))
            }
            madeFolders = Set(madeFolders.map { made in
                Self.path(made, below: folder) == nil ? made : Self.rePathed(made, from: folder, to: moved)
            })
        }
        state.setMadeFolders(madeFolders)

        for book in books where !carried.contains(book) {
            guard let place = before.place(of: book), place.folder != destination else { continue }
            show(book, in: destination)
        }
        return refusals
    }

    /// `path`, which is `folder` or inside it, as it is once `folder` is at `moved`.
    private static func rePathed(_ path: String, from folder: String, to moved: String) -> String {
        guard let below = Self.path(path, below: folder), !below.isEmpty else { return moved }
        return moved + "/" + below
    }

    /// Removes `folder` and the folders in it, which the owner made and which hold no book.
    /// Nothing locked is touched: a folder with a book anywhere inside is refused.
    public func removeFolder(at folder: String, state: inout LockedContentState) throws {
        let arrangement = arrangement(of: state)
        guard !folder.isEmpty, arrangement.hasFolder(folder) else { throw Failure.notAFolder }
        guard arrangement.bookCount(atOrBelow: folder) == 0 else { throw Failure.notEmpty }
        state.setMadeFolders(state.madeFolders.filter { Self.path($0, below: folder) == nil })
    }
}
