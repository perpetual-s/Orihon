import Foundation
import Testing
@testable import OrihonCore

@Suite("Locked folders: what a listing of one shows")
struct LockedFolderListingTests {
    private let series = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    private let single = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    private let comics = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!

    private func key(_ item: UUID, _ directory: String) -> LockedBookKey {
        LockedBookKey(itemID: item, directory: directory)
    }

    /// A locked shelf whose first volume keeps its colour pages in a folder inside it, a second
    /// volume, a book locked on its own, and a shelf with an author's folder in it.
    private var folders: LockedFolders {
        LockedFolders(asLocked: LockedBookPlace.asLocked([
            (key(series, "1권"), "별빛"), (key(series, "1권/_컬러"), "별빛"), (key(series, "2권"), "별빛"),
            (key(single, ""), "단행본"),
            (key(comics, "_작가/김하늘/바다"), "Comic"), (key(comics, "Loose"), "Comic"),
        ]))
    }

    private func lines(_ entries: [LockedListingEntry]) -> [String] {
        entries.map { entry in
            switch entry {
            case .folder(let path, _): "folder " + path
            case .book(_, let title): "book " + title
            }
        }
    }

    private func listing(
        _ arrangement: LockedArrangement, of folder: String, query: String = "", order: LibraryOrder = .libraryDefault,
        date: [LockedBookKey: Date] = [:], lastRead: [LockedBookKey: Date] = [:]
    ) -> [String] {
        lines(arrangement.listing(of: folder, matching: query, order: order, date: { date[$0] }, lastRead: { lastRead[$0] }))
    }

    @Test("Folders and books of the folder together in name order, own pages first, each by its own name")
    func byName() throws {
        var state = LockedContentState()
        try folders.createFolder(named: "가 빈 폴더", in: "", state: &state)
        let arrangement = folders.arrangement(of: state)
        #expect(listing(arrangement, of: "") == ["folder Comic", "folder 가 빈 폴더", "book 단행본", "folder 별빛"])
        #expect(listing(arrangement, of: "", order: LibraryOrder(key: .name, ascending: false))
            == ["folder 별빛", "book 단행본", "folder 가 빈 폴더", "folder Comic"])
        #expect(listing(arrangement, of: "별빛") == ["folder 별빛/1권", "book 2권"])
        // The volume's own pages lead its folder, under the folder's name, in either direction.
        #expect(listing(arrangement, of: "별빛/1권") == ["book 1권", "book _컬러"])
        #expect(listing(arrangement, of: "별빛/1권", order: LibraryOrder(key: .name, ascending: false)) == ["book 1권", "book _컬러"])
        #expect(listing(arrangement, of: "Comic/_작가") == ["folder Comic/_작가/김하늘"])
        #expect(listing(arrangement, of: "가 빈 폴더").isEmpty)
        #expect(listing(arrangement, of: "No Such").isEmpty)
    }

    @Test("A move's picker lists a folder's folders in natural name order")
    func folderNames() throws {
        var state = LockedContentState()
        for name in ["Vol 10", "Vol 2", "vol 1"] { try folders.createFolder(named: name, in: "", state: &state) }
        #expect(folders.arrangement(of: state).folderNamesByName(in: "") == ["Comic", "vol 1", "Vol 2", "Vol 10", "별빛"])
        #expect(folders.arrangement(of: state).folderNamesByName(in: "Comic/_작가/김하늘").isEmpty)
    }

    @Test("A folder is dated and read by the newest book at or below it; one with none sorts last")
    func byDate() throws {
        var state = LockedContentState()
        try folders.createFolder(named: "빈", in: "", state: &state)
        let arrangement = folders.arrangement(of: state)
        let day = { (n: Double) in Date(timeIntervalSinceReferenceDate: n * 86_400) }
        let dates = [key(series, "1권"): day(1), key(series, "1권/_컬러"): day(1), key(series, "2권"): day(1),
                     key(single, ""): day(2), key(comics, "_작가/김하늘/바다"): day(3), key(comics, "Loose"): day(3)]
        #expect(listing(arrangement, of: "", order: LibraryOrder(key: .date), date: dates)
            == ["folder Comic", "book 단행본", "folder 별빛", "folder 빈"])
        #expect(listing(arrangement, of: "", order: LibraryOrder(key: .date, ascending: true), date: dates)
            == ["folder 별빛", "book 단행본", "folder Comic", "folder 빈"])

        // Read: the first volume's colour pages most recently, then the book; nothing in Comic.
        let read = [key(series, "1권/_컬러"): day(5), key(single, ""): day(4)]
        #expect(listing(arrangement, of: "", order: LibraryOrder(key: .lastRead), lastRead: read)
            == ["folder 별빛", "book 단행본", "folder Comic", "folder 빈"])
        #expect(listing(arrangement, of: "별빛", order: LibraryOrder(key: .lastRead), lastRead: read)
            == ["folder 별빛/1권", "book 2권"])
    }

    @Test("A search finds every book below the folder by its title there, and the folders in it by name")
    func search() throws {
        var state = LockedContentState()
        try folders.createFolder(named: "작가", in: "", state: &state)
        try folders.move(books: [key(single, "")], folders: ["별빛"], into: "작가", state: &state)
        let arrangement = folders.arrangement(of: state)

        // At the top: a book wherever it lies, by its whole title.
        #expect(listing(arrangement, of: "", query: "1권") == ["book 작가 › 별빛 › 1권", "book 작가 › 별빛 › 1권 › _컬러"])
        #expect(listing(arrangement, of: "", query: "작가")
            == ["book Comic › _작가 › 김하늘 › 바다", "folder 작가", "book 작가 › 단행본", "book 작가 › 별빛 › 1권",
                "book 작가 › 별빛 › 1권 › _컬러", "book 작가 › 별빛 › 2권"])
        // Inside a folder its own name matches nothing, and titles start below it.
        #expect(listing(arrangement, of: "작가", query: "작가").isEmpty)
        #expect(listing(arrangement, of: "작가", query: "별빛")
            == ["folder 작가/별빛", "book 별빛 › 1권", "book 별빛 › 1권 › _컬러", "book 별빛 › 2권"])
        // A volume's own pages are found by the volume's name, beside the volume's folder, and
        // lead that folder's own results.
        #expect(listing(arrangement, of: "작가/별빛", query: "권") == ["folder 작가/별빛/1권", "book 1권", "book 1권 › _컬러", "book 2권"])
        #expect(listing(arrangement, of: "작가/별빛/1권", query: "1") == ["book 1권"])
        #expect(listing(arrangement, of: "작가/별빛/1권", query: "컬러") == ["book _컬러"])
        // Either spelling finds it.
        #expect(listing(arrangement, of: "", query: "단행본".decomposedStringWithCanonicalMapping) == ["book 작가 › 단행본"])
        #expect(listing(arrangement, of: "", query: "없는").isEmpty)
    }

    @Test("A folder's cover is its own pages when it has them, then the books below it")
    func covers() {
        let arrangement = folders.arrangement(of: LockedContentState())
        #expect(arrangement.coverBooks(of: "별빛", limit: 3).map(\.key) == [key(series, "1권"), key(series, "1권/_컬러"), key(series, "2권")])
        #expect(arrangement.coverBooks(of: "별빛/1권", limit: 1).map(\.key) == [key(series, "1권")])
        #expect(arrangement.coverBooks(of: "Comic", limit: 5).map(\.key) == [key(comics, "_작가/김하늘/바다"), key(comics, "Loose")])
        #expect(arrangement.coverBooks(of: "No Such", limit: 3).isEmpty)
    }
}
