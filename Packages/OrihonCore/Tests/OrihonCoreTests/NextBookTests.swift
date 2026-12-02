import Foundation
import Testing
@testable import OrihonCore

/// A folder tree in memory for the visible rule. Each entry is a folder's path below Documents,
/// with a trailing "*" when it has pages of its own ("*" alone: loose pages in Documents); folders
/// above it are made as needed, and subfolders keep the order they are given in. A folder counts
/// as a book exactly when it has pages of its own, as a book or a shelf with pages does, and the
/// open book is a shelf's own pages when a folder below it has pages, as the library finds.
private struct Tree {
    private var subfolders: [[String]: [String]] = [[]: []]
    private var withPages: Set<[String]> = []

    init(_ folders: [String]) {
        for folder in folders {
            let hasPages = folder.hasSuffix("*")
            let path = (hasPages ? String(folder.dropLast()) : folder).split(separator: "/").map(String.init)
            for depth in path.indices where subfolders[Array(path.prefix(depth + 1))] == nil {
                subfolders[Array(path.prefix(depth + 1))] = []
                subfolders[Array(path.prefix(depth)), default: []].append(path[depth])
            }
            if hasPages { withPages.insert(path) }
        }
    }

    func listing(_ path: [String]) -> NextBookRule.Listing? {
        subfolders[path].map { NextBookRule.Listing(subfolders: $0, hasOwnPages: withPages.contains(path)) }
    }

    func book(_ path: [String]) -> String? {
        withPages.contains(path) ? path.joined(separator: "/") : nil
    }

    func isShelf(_ path: [String]) -> Bool {
        withPages.contains { $0.count > path.count && Array($0.prefix(path.count)) == path }
    }

    func next(after path: String, book: (([String]) -> String?)? = nil) -> String? {
        let components = path.split(separator: "/").map(String.init)
        return NextBookRule.book(
            after: components, isShelf: isShelf(components), listing: listing, book: book ?? self.book)
    }
}

@Suite("Next book: the visible rule")
struct NextBookRuleTests {
    @Test("A volume with pages and a colour folder inside is offered, read into, and read out of")
    func volumeWithExtras() {
        let tree = Tree(["Series/Vol 1*", "Series/Vol 2*", "Series/Vol 2/_컬러*", "Series/Vol 3*"])
        #expect(tree.next(after: "Series/Vol 1") == "Series/Vol 2")
        #expect(tree.next(after: "Series/Vol 2") == "Series/Vol 2/_컬러")
        #expect(tree.next(after: "Series/Vol 2/_컬러") == "Series/Vol 3")
        // The series folder only groups: the reading ends with it.
        #expect(tree.next(after: "Series/Vol 3") == nil)
    }

    @Test("A shelf's own pages continue to the first book among its subfolders, passing over what is not one")
    func ownPagesContinueInside() {
        let tree = Tree(["Series*", "Series/Art", "Series/Art/Sketches*", "Series/Vol 1*", "Series/Vol 2*"])
        #expect(tree.next(after: "Series") == "Series/Vol 1")
    }

    @Test("A volume whose subfolders hold nothing to read carries on beside it")
    func volumeWithNothingInside() {
        let tree = Tree(["Series/Vol 1*", "Series/Vol 1/Notes", "Series/Vol 1/Empty", "Series/Vol 2*"])
        #expect(tree.next(after: "Series/Vol 1") == "Series/Vol 2")
    }

    @Test("A book's own subfolders are not looked into: what the library did not find is not offered")
    func bookIsNotReadInto() {
        let tree = Tree(["Series/Vol 1*", "Series/Vol 1/Hidden*", "Series/Vol 2*"])
        let next = NextBookRule.book(
            after: ["Series", "Vol 1"], isShelf: false, listing: tree.listing, book: tree.book)
        #expect(next == "Series/Vol 2")
    }

    @Test("The last book of a folder that only groups has none: a category's last manga does not leave it")
    func groupingFolderEndsTheReading() {
        let tree = Tree(["_컬러/컬러 만화 1*", "_컬러/컬러 만화 2*", "Other*"])
        #expect(tree.next(after: "_컬러/컬러 만화 1") == "_컬러/컬러 만화 2")
        #expect(tree.next(after: "_컬러/컬러 만화 2") == nil)
    }

    @Test("A shelf with no pages of its own is passed over, not read into")
    func pagelessShelfIsPassedOver() {
        let tree = Tree(["Series/Vol 1*", "Series/Extras", "Series/Extras/Art*", "Series/Extras/Sketch*", "Series/Vol 2*"])
        #expect(tree.next(after: "Series/Vol 1") == "Series/Vol 2")
        // Inside it the reading goes on, and ends with it.
        #expect(tree.next(after: "Series/Extras/Art") == "Series/Extras/Sketch")
        #expect(tree.next(after: "Series/Extras/Sketch") == nil)
    }

    @Test("Reading climbs as many levels as there are volumes with pages, and stops at the first that only groups")
    func climbsLevels() {
        let tree = Tree(["A/B*", "A/B/C*", "A/B/C/D*", "A/E*", "F*"])
        #expect(tree.next(after: "A/B") == "A/B/C")
        #expect(tree.next(after: "A/B/C") == "A/B/C/D")
        // Out of C and B, both with pages, to E beside B.
        #expect(tree.next(after: "A/B/C/D") == "A/E")
        // A only groups, so F beside it is not reached.
        #expect(tree.next(after: "A/E") == nil)
    }

    @Test("Directly in Documents: on to the next book there, passing over a shelf; Documents is never climbed out of")
    func topLevel() {
        let tree = Tree(["*", "A*", "B", "B/Vol 1*", "C*", "D*", "D/Colour*"])
        #expect(tree.next(after: "A") == "C")
        #expect(tree.next(after: "C") == "D")
        #expect(tree.next(after: "D") == "D/Colour")
        // D has pages, but its folder is Documents, which has loose pages and is still not left.
        #expect(tree.next(after: "D/Colour") == nil)
        // Out of a top-level volume's extras to the next top-level book.
        #expect(Tree(["D*", "D/Colour*", "E*"]).next(after: "D/Colour") == "E")
    }

    @Test("The pages loose at the top of Documents have no next book")
    func loosePages() {
        #expect(Tree(["*", "A*"]).next(after: "") == nil)
    }

    @Test("Each level tries at most twenty folders, and a level given up on still climbs")
    func boundPerLevel() {
        let empties = { (parent: String, count: Int) in (1...count).map { String(format: "\(parent)/Empty %02d", $0) } }
        let tree = Tree(
            ["Series/Vol 1*", "Series/Vol 1/Part A*"] + empties("Series/Vol 1", 20) + ["Series/Vol 1/Part Z*"]
                + empties("Series", 19) + ["Series/Vol 2*"])
        var tried: [String] = []
        let counting = { (path: [String]) -> String? in
            tried.append(path.joined(separator: "/"))
            return tree.book(path)
        }
        // Part Z, 21st after Part A, is out of reach; Vol 1 has pages, so the next level is tried,
        // where Vol 2 is the 20th folder after Vol 1.
        #expect(tree.next(after: "Series/Vol 1/Part A", book: counting) == "Series/Vol 2")
        #expect(tried.count == 40)
        #expect(!tried.contains("Series/Vol 1/Part Z"))

        let far = Tree(["Far/Vol 1*"] + empties("Far", 20) + ["Far/Vol 2*"])
        #expect(far.next(after: "Far/Vol 1") == nil)
    }

    @Test("A book that is gone, or no longer listed where it was, has none")
    func goneHasNone() {
        let tree = Tree(["Series/Vol 1*", "Series/Vol 2*"])
        #expect(tree.next(after: "Series/Gone") == nil)
        let renamed = { (path: [String]) -> NextBookRule.Listing? in
            path == ["Series"] ? NextBookRule.Listing(subfolders: ["Vol 2"], hasOwnPages: false) : tree.listing(path)
        }
        #expect(NextBookRule.book(after: ["Series", "Vol 1"], isShelf: false, listing: renamed, book: tree.book) == nil)
    }

    @Test("Names are compared as Swift compares them: composed and decomposed spellings are one name")
    func unicodeSpellings() {
        let tree = Tree(["Series/Vol \u{e9}*", "Series/Vol 2*"])
        #expect(tree.next(after: "Series/Vol e\u{301}") == "Series/Vol 2")
    }

    @Test("A list of candidates is tried in order, at most twenty of them")
    func firstBookAmong() {
        let book = { (name: String) in name.hasPrefix("Vol") ? name : nil }
        #expect(NextBookRule.firstBook(among: ["Extras", "Vol 1", "Vol 2"], book: book) == "Vol 1")
        #expect(NextBookRule.firstBook(among: [String](), book: book) == nil)
        #expect(NextBookRule.firstBook(among: (1...20).map { "Extras \($0)" } + ["Vol 1"], book: book) == nil)
        #expect(NextBookRule.searchLimit == 20)
    }
}

@Suite("Next book: locked books")
struct NextLockedBookTests {
    // Items in the vault's order (title order), each item's books in natural directory order.
    private let series = UUID()
    private let single = UUID()
    private let shelfItem = UUID()
    private let grouping = UUID()
    private let other = UUID()

    private func key(_ item: UUID, _ directory: String) -> LockedBookKey {
        LockedBookKey(itemID: item, directory: directory)
    }

    private func walk(from first: LockedBookKey, among books: [LockedBookKey]) -> [LockedBookKey] {
        var walked = [first]
        while let next = NextBookRule.lockedBook(after: walked.last!, among: books), walked.count <= books.count {
            walked.append(next)
        }
        return walked
    }

    @Test("Inside an item that only groups, chapters follow in order, and the last has none")
    func chaptersInAGroupingItem() {
        let books = [key(series, "Ch 1"), key(series, "Ch 2"), key(series, "Ch 10"), key(other, "")]
        #expect(walk(from: books[0], among: books) == Array(books.prefix(3)))
    }

    @Test("A volume with extras is offered, its pages continue into it, and reading carries on beside it")
    func volumeWithExtras() {
        let books = [
            key(series, "Vol 1"), key(series, "Vol 2"), key(series, "Vol 2/_컬러"), key(series, "Vol 3"), key(other, ""),
        ]
        #expect(walk(from: books[0], among: books) == Array(books.prefix(4)))
    }

    @Test("An item's own top-level pages continue to the first book directly inside it")
    func topLevelPagesContinueInside() {
        let books = [key(series, ""), key(series, "Ch 1"), key(series, "Ch 2")]
        #expect(NextBookRule.lockedBook(after: books[0], among: books) == books[1])
    }

    @Test("The last book inside an item with top-level pages carries on to the next item with a top-level book")
    func outOfAnItemWithPages() {
        let books = [
            key(series, ""), key(series, "Ch 1"), key(series, "Ch 2"),
            key(grouping, "Ch 1"),  // No top-level pages: passed over.
            key(other, ""),
        ]
        #expect(NextBookRule.lockedBook(after: books[2], among: books) == books[4])
        #expect(NextBookRule.lockedBook(after: books[3], among: books) == nil)
    }

    @Test("An item's top-level book continues to the next item that has one, whether or not it has books inside")
    func itemToItem() {
        let books = [
            key(single, ""),
            key(shelfItem, ""), key(shelfItem, "Extras"),
            key(grouping, "Ch 1"),
            key(other, ""),
        ]
        #expect(walk(from: books[0], among: books) == [books[0], books[1], books[2], books[4]])
    }

    @Test("A directory without pages only groups: it is passed over, and the reading ends inside it")
    func pagelessDirectory() {
        let books = [
            key(series, "Ch 1"), key(series, "Ch 2"),
            key(series, "Extras/Art"), key(series, "Extras/Sketch"),
            key(series, "Zz Ch 3"),
        ]
        #expect(NextBookRule.lockedBook(after: books[1], among: books) == books[4])
        #expect(NextBookRule.lockedBook(after: books[2], among: books) == books[3])
        #expect(NextBookRule.lockedBook(after: books[3], among: books) == nil)
    }

    @Test("An item with top-level pages whose other books lie only deeper, below a directory without pages")
    func topLevelPagesWithOnlyDeeperBooks() {
        let x = UUID()
        let y = UUID()
        let books = [key(x, ""), key(x, "A/B"), key(y, "")]
        #expect(NextBookRule.lockedBook(after: books[0], among: books) == books[2])
        // A only groups, so the reading ends inside it.
        #expect(NextBookRule.lockedBook(after: books[1], among: books) == nil)
    }

    @Test("Reading climbs out of two volumes with pages inside an item")
    func climbsTwoLevels() {
        let books = [key(series, "B"), key(series, "B/C"), key(series, "B/C/D"), key(series, "E")]
        #expect(walk(from: books[0], among: books) == books)
    }

    @Test("A book the vault no longer lists has none")
    func unlistedHasNone() {
        #expect(NextBookRule.lockedBook(after: key(series, "Ch 1"), among: [key(series, "Ch 2")]) == nil)
        #expect(NextBookRule.lockedBook(after: key(series, ""), among: []) == nil)
    }
}

@Suite("Next book: visible books on disk")
struct NextVisibleBookTests {
    let scanner = LibraryScanner()

    private func next(after path: String, in root: URL) -> String? {
        relativePath(scanner.nextBook(afterBookAt: path, in: root)?.url, in: root)
    }

    @Test("A chapter in a shelf continues to the next chapter in natural name order; the last has none")
    func chaptersInAShelf() throws {
        try withTemporaryDirectory { root in
            try makeTree(["Series/Vol 1/1.png", "Series/Vol 2/1.png", "Series/Vol 10/1.png"], in: root)
            #expect(next(after: "Series/Vol 1", in: root) == "Series/Vol 2")
            #expect(next(after: "Series/Vol 2", in: root) == "Series/Vol 10")
            #expect(next(after: "Series/Vol 10", in: root) == nil)
            let entry = scanner.nextBook(afterBookAt: "Series/Vol 1", in: root)
            #expect(entry?.name == "Vol 2")
            #expect(entry?.kind == .book(pageCount: 1))
            #expect(relativePath(entry?.coverURL, in: root) == "Series/Vol 2/1.png")
        }
    }

    @Test("A volume with a colour folder inside is offered by its own pages, read into, and read out of")
    func volumeWithExtras() throws {
        try withTemporaryDirectory { root in
            try makeTree([
                "Series/Vol 1/1.png",
                "Series/Vol 2/1.png", "Series/Vol 2/2.png", "Series/Vol 2/_컬러/1.png",
                "Series/Vol 3/1.png",
            ], in: root)
            let volume = scanner.nextBook(afterBookAt: "Series/Vol 1", in: root)
            #expect(relativePath(volume?.url, in: root) == "Series/Vol 2")
            #expect(volume?.isOwnPages == true)
            #expect(volume?.kind == .book(pageCount: 2))
            #expect(next(after: "Series/Vol 2", in: root) == "Series/Vol 2/_컬러")
            #expect(next(after: "Series/Vol 2/_컬러", in: root) == "Series/Vol 3")
            #expect(next(after: "Series/Vol 3", in: root) == nil)
        }
    }

    @Test("Reading climbs two volumes with pages to the folder beside them")
    func climbsTwoLevels() throws {
        try withTemporaryDirectory { root in
            try makeTree([
                "Series/Vol 1/1.png", "Series/Vol 1/Part/1.png", "Series/Vol 1/Part/Colour/1.png",
                "Series/Vol 2/1.png",
            ], in: root)
            #expect(next(after: "Series/Vol 1/Part/Colour", in: root) == "Series/Vol 2")
        }
    }

    @Test("Folders that are not books are passed over: empty folders, notes, a shelf with no pages")
    func passesOverNonBooks() throws {
        try withTemporaryDirectory { root in
            try makeTree([
                "Series/Vol 1/1.png",
                "Series/Vol 2 Empty/",
                "Series/Vol 3 Notes/readme.txt",
                "Series/Vol 4 Shelf/Part 1/1.png",
                "Series/Vol 5/1.png",
            ], in: root)
            #expect(next(after: "Series/Vol 1", in: root) == "Series/Vol 5")
        }
    }

    @Test("A folder that cannot be listed is passed over")
    func passesOverUnreadable() throws {
        try withTemporaryDirectory { root in
            try makeTree(["Series/Vol 1/1.png", "Series/Vol 2/", "Series/Vol 3/1.png"], in: root)
            let locked = root.appendingPathComponent("Series/Vol 2")
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
            #expect(next(after: "Series/Vol 1", in: root) == "Series/Vol 3")
        }
    }

    @Test("A folder the library shows as a book is not read into, even where its bounded look missed a book inside")
    func bookWithHiddenSubfolder() throws {
        try withTemporaryDirectory { root in
            // The library's look into Vol 1 lists at most 24 folders: "a" and its 23 empty ones use
            // them up, so Vol 1 shows as a book and "b" is never shown.
            let empties = (1...23).map { String(format: "Series/Vol 1/a/%02d/", $0) }
            try makeTree(["Series/Vol 1/1.png"] + empties + ["Series/Vol 1/b/1.png", "Series/Vol 2/1.png"], in: root)
            #expect(scanner.entry(forFolder: root.appendingPathComponent("Series/Vol 1"))?.kind == .book(pageCount: 1))
            #expect(next(after: "Series/Vol 1", in: root) == "Series/Vol 2")
        }
    }

    @Test("A book whose subfolders hold nothing to read continues beside it")
    func bookWithEmptySubfolders() throws {
        try withTemporaryDirectory { root in
            try makeTree(["Series/Vol 1/1.png", "Series/Vol 1/Notes/readme.txt", "Series/Vol 2/1.png"], in: root)
            #expect(next(after: "Series/Vol 1", in: root) == "Series/Vol 2")
        }
    }

    @Test("A shelf's own pages continue to the first book among its subfolders")
    func shelfOwnPages() throws {
        try withTemporaryDirectory { root in
            try makeTree([
                "Series/1.png",
                "Series/Art/Sketches/1.png",
                "Series/Vol 1/1.png", "Series/Vol 2/1.png",
                "Zebra/1.png",
            ], in: root)
            #expect(next(after: "Series", in: root) == "Series/Vol 1")
        }
    }

    @Test("A book directly in Documents continues to the next one there, passing over a shelf between them")
    func topLevel() throws {
        try withTemporaryDirectory { root in
            try makeTree(["1.png", "A Book/1.png", "B Shelf/Vol 1/1.png", "C Book/1.png"], in: root)
            #expect(next(after: "A Book", in: root) == "C Book")
            #expect(next(after: "C Book", in: root) == nil)
        }
    }

    @Test("The pages loose at the top of Documents have no next book")
    func loosePages() throws {
        try withTemporaryDirectory { root in
            try makeTree(["1.png", "A Book/1.png"], in: root)
            #expect(next(after: "", in: root) == nil)
        }
    }

    @Test("Twenty folders are tried on each level; a volume's level given up on still climbs")
    func searchIsBoundedPerLevel() throws {
        try withTemporaryDirectory { root in
            // Empty folders named to sort between the books around them.
            let empties = { (prefix: String, count: Int) in (1...count).map { String(format: "\(prefix) %02d/", $0) } }
            try makeTree(["Far/Vol 00/1.png"] + empties("Far/Vol", 20) + ["Far/Vol 21/1.png"], in: root)
            #expect(next(after: "Far/Vol 00", in: root) == nil)
            try makeTree(["Near/Vol 00/1.png"] + empties("Near/Vol", 19) + ["Near/Vol 20/1.png"], in: root)
            #expect(next(after: "Near/Vol 00", in: root) == "Near/Vol 20")
            try makeTree(
                ["Deep/Vol 1/1.png", "Deep/Vol 1/Part A/1.png"] + empties("Deep/Vol 1/Part B", 20)
                    + ["Deep/Vol 1/Part Z/1.png", "Deep/Vol 2/1.png"], in: root)
            #expect(next(after: "Deep/Vol 1/Part A", in: root) == "Deep/Vol 2")
        }
    }

    @Test("A path spelled in decomposed Unicode finds its composed folder and the one after it")
    func decomposedPath() throws {
        try withTemporaryDirectory { root in
            try makeTree(["시리즈/1권/1.png", "시리즈/2권/1.png"], in: root)
            let decomposed = "시리즈/1권".decomposedStringWithCanonicalMapping
            #expect(decomposed.unicodeScalars.count != "시리즈/1권".unicodeScalars.count)
            let next = scanner.nextBook(afterBookAt: decomposed, in: root)
            #expect(next?.name.precomposedStringWithCanonicalMapping == "2권")
        }
    }

    @Test("A book that is gone has none")
    func goneHasNone() throws {
        try withTemporaryDirectory { root in
            try makeTree(["Series/Vol 1/1.png"], in: root)
            #expect(next(after: "Series/Gone", in: root) == nil)
        }
    }
}
