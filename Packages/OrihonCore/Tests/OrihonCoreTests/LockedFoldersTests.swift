import Foundation
import Testing
@testable import OrihonCore

@Suite("Locked folders: arranging locked books without removing a lock")
struct LockedFoldersTests {
    private let series = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    private let single = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
    private let comics = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!

    private func key(_ item: UUID, _ directory: String) -> LockedBookKey {
        LockedBookKey(itemID: item, directory: directory)
    }

    /// A locked shelf of two volumes, a locked book on its own, and a locked shelf with a folder
    /// of an author inside it.
    private var folders: LockedFolders {
        LockedFolders(asLocked: [
            .asLocked(key(series, "1권"), itemTitle: "별빛"),
            .asLocked(key(series, "2권"), itemTitle: "별빛"),
            .asLocked(key(single, ""), itemTitle: "단행본"),
            .asLocked(key(comics, "_작가/김하늘/바다"), itemTitle: "Comic"),
            .asLocked(key(comics, "Loose"), itemTitle: "Comic"),
        ])
    }

    /// Every book as "folder/name", with the folders that hold nothing as "folder/".
    private func shown(_ state: LockedContentState) -> Set<String> {
        let arrangement = folders.arrangement(of: state)
        var lines = arrangement.books.map { LockedFolders.path(of: $0.name, in: $0.folder) }
        var pending = [""]
        while let folder = pending.popLast() {
            for name in arrangement.folders(in: folder) {
                let child = LockedFolders.path(of: name, in: folder)
                if arrangement.bookCount(atOrBelow: child) == 0, arrangement.folders(in: child).isEmpty { lines.append(child + "/") }
                pending.append(child)
            }
        }
        #expect(Set(lines).count == lines.count)
        return Set(lines)
    }

    private func failure(_ work: () throws -> Void) -> LockedFolders.Failure? {
        do {
            try work()
            return nil
        } catch {
            return error as? LockedFolders.Failure
        }
    }

    @Test("A book lies where it was locked until it is moved: its locked folder's name, then its directories")
    func asLocked() {
        #expect(LockedBookPlace.asLocked(key(series, "1권"), itemTitle: "별빛") == LockedBookPlace(key: key(series, "1권"), folder: "별빛", name: "1권"))
        #expect(LockedBookPlace.asLocked(key(single, ""), itemTitle: "단행본") == LockedBookPlace(key: key(single, ""), folder: "", name: "단행본"))
        let deep = LockedBookPlace.asLocked(key(comics, "_작가/김하늘/바다"), itemTitle: "Comic")
        #expect(deep.folder == "Comic/_작가/김하늘")
        #expect(deep.pathNames == ["Comic", "_작가", "김하늘", "바다"])

        let arrangement = folders.arrangement(of: LockedContentState())
        #expect(arrangement.folders(in: "").sorted() == ["Comic", "별빛"])
        #expect(arrangement.books(in: "").map(\.name) == ["단행본"])
        #expect(arrangement.folders(in: "Comic") == ["_작가"])
        #expect(arrangement.books(in: "Comic").map(\.name) == ["Loose"])
        #expect(arrangement.books(atOrBelow: "Comic").map(\.name) == ["바다", "Loose"])
        #expect(arrangement.itemCount(in: "Comic") == 2)
        #expect(arrangement.itemCount(in: "") == 3)
        #expect(arrangement.bookCount(atOrBelow: "") == 5)
        #expect(arrangement.hasFolder("") && arrangement.hasFolder("Comic/_작가/김하늘") && !arrangement.hasFolder("Comic/Loose"))
        // A name spelled the other way is the same folder.
        #expect(arrangement.hasFolder("별빛".decomposedStringWithCanonicalMapping))
        #expect(arrangement.books(in: "별빛".decomposedStringWithCanonicalMapping).count == 2)
    }

    @Test("A volume with a folder of extras is one folder with its own pages in it, not a book beside a folder")
    func ownPages() throws {
        let volume = UUID(uuidString: "00000000-0000-0000-0000-000000000004")!
        let asLocked = LockedBookPlace.asLocked([
            (key(series, "1권"), "별빛"), (key(series, "1권/_컬러"), "별빛"), (key(series, "2권"), "별빛"),
            // Locked on its own: the item's top folder has pages and a folder of extras.
            (key(volume, ""), "혼합"), (key(volume, "_컬러/앞"), "혼합"),
            (key(single, ""), "단행본"),
        ])
        #expect(asLocked.map(\.folder) == ["별빛/1권", "별빛/1권", "별빛", "혼합", "혼합/_컬러", ""])
        #expect(asLocked.map(\.name) == ["1권", "_컬러", "2권", "혼합", "앞", "단행본"])
        #expect(asLocked.map(\.isOwnPages) == [true, false, false, true, false, false])
        // Titles are what they were when the list was flat.
        #expect(asLocked.map { $0.pathNames.joined(separator: " › ") }
            == ["별빛 › 1권", "별빛 › 1권 › _컬러", "별빛 › 2권", "혼합", "혼합 › _컬러 › 앞", "단행본"])

        let folders = LockedFolders(asLocked: asLocked)
        var state = LockedContentState()
        var arrangement = folders.arrangement(of: state)
        #expect(arrangement.folders(in: "별빛") == ["1권"])
        #expect(arrangement.books(in: "별빛").map(\.name) == ["2권"])
        #expect(arrangement.books(in: "별빛/1권").map(\.name) == ["1권", "_컬러"])
        #expect(arrangement.folders(in: "") .sorted() == ["별빛", "혼합"])

        // The folder moves with its own pages.
        try folders.createFolder(named: "작가", in: "", state: &state)
        try folders.move(books: [], folders: ["별빛/1권"], into: "작가", state: &state)
        arrangement = folders.arrangement(of: state)
        #expect(arrangement.books(in: "작가/1권").map(\.name) == ["1권", "_컬러"])
        #expect(arrangement.place(of: key(series, "1권"))?.isOwnPages == true)
        #expect(arrangement.place(of: key(series, "1권"))?.pathNames == ["작가", "1권"])

        // Moved out on its own, it is a book like any other, under its name.
        try folders.move(books: [key(series, "1권")], folders: [], into: "", state: &state)
        let alone = try #require(folders.arrangement(of: state).place(of: key(series, "1권")))
        #expect(!alone.isOwnPages)
        #expect(alone.pathNames == ["1권"])
        // And back where it was locked, the record forgets it again.
        try folders.move(books: [], folders: ["작가/1권"], into: "별빛", state: &state)
        try folders.move(books: [key(series, "1권")], folders: [], into: "별빛/1권", state: &state)
        #expect(state.places.isEmpty)
    }

    @Test("Makes a folder that holds nothing, and refuses a bad name, a taken one and a place that is not there")
    func createsAFolder() throws {
        var state = LockedContentState()
        #expect(try folders.createFolder(named: " 작가 ", in: "", state: &state) == "작가")
        #expect(try folders.createFolder(named: "김하늘", in: "작가", state: &state) == "작가/김하늘")
        #expect(shown(state).contains("작가/김하늘/"))
        #expect(state.madeFolders == ["작가", "작가/김하늘"])

        let before = state
        #expect(failure { try folders.createFolder(named: "별빛", in: "", state: &state) } == .nameTaken)
        #expect(failure { try folders.createFolder(named: "작가".decomposedStringWithCanonicalMapping, in: "", state: &state) } == .nameTaken)
        #expect(failure { try folders.createFolder(named: "a/b", in: "", state: &state) } == .invalidName)
        #expect(failure { try folders.createFolder(named: ".hidden", in: "", state: &state) } == .invalidName)
        #expect(failure { try folders.createFolder(named: "X", in: "No Such", state: &state) } == .destinationNotAFolder)
        #expect(failure { try folders.createFolder(named: "X", in: "Comic/Loose", state: &state) } == .destinationNotAFolder)
        #expect(state == before)
        // A book of that name beside it is no reason to refuse: they are different things.
        #expect(try folders.createFolder(named: "단행본", in: "", state: &state) == "단행본")
    }

    @Test("Moves books into a folder, back out, and between folders locked separately")
    func movesBooks() throws {
        var state = LockedContentState()
        try folders.createFolder(named: "작가", in: "", state: &state)

        // A book locked on its own and one from inside a locked shelf, into the new folder.
        #expect(try folders.move(books: [key(single, ""), key(series, "2권")], folders: [], into: "작가", state: &state).isEmpty)
        #expect(shown(state) == ["Comic/Loose", "Comic/_작가/김하늘/바다", "별빛/1권", "작가/2권", "작가/단행본"])
        #expect(state.places == [key(single, ""): "작가", key(series, "2권"): "작가"])

        // Into a folder that is another locked shelf.
        try folders.move(books: [key(single, "")], folders: [], into: "Comic/_작가/김하늘", state: &state)
        #expect(folders.arrangement(of: state).books(in: "Comic/_작가/김하늘").map(\.name) == ["단행본", "바다"])

        // Back to where it was locked: the record forgets it.
        try folders.move(books: [key(single, ""), key(series, "2권")], folders: [], into: "", state: &state)
        #expect(state.places == [key(series, "2권"): ""])
        try folders.move(books: [key(series, "2권")], folders: [], into: "별빛", state: &state)
        #expect(state.places.isEmpty)
        #expect(shown(state) == ["Comic/Loose", "Comic/_작가/김하늘/바다", "별빛/1권", "별빛/2권", "단행본", "작가/"])

        // Nothing to do, and nowhere to go.
        let before = state
        try folders.move(books: [key(series, "1권")], folders: [], into: "별빛", state: &state)
        try folders.move(books: [key(UUID(), "ghost")], folders: [], into: "작가", state: &state)
        #expect(failure { try folders.move(books: [key(series, "1권")], folders: [], into: "No Such", state: &state) } == .destinationNotAFolder)
        #expect(state == before)
    }

    @Test("Moves a folder with everything in it, folders the owner made included")
    func movesAFolder() throws {
        var state = LockedContentState()
        try folders.createFolder(named: "작가", in: "", state: &state)
        try folders.createFolder(named: "빈 폴더", in: "Comic/_작가", state: &state)

        #expect(try folders.move(books: [], folders: ["Comic/_작가"], into: "작가", state: &state).isEmpty)
        #expect(shown(state) == ["Comic/Loose", "별빛/1권", "별빛/2권", "단행본", "작가/_작가/김하늘/바다", "작가/_작가/빈 폴더/"])
        #expect(state.madeFolders == ["작가", "작가/_작가/빈 폴더"])

        // A whole locked shelf, by the other spelling of its name, and a book with it.
        try folders.move(books: [key(single, "")], folders: ["별빛".decomposedStringWithCanonicalMapping], into: "작가", state: &state)
        #expect(shown(state) == ["Comic/Loose", "작가/_작가/김하늘/바다", "작가/_작가/빈 폴더/", "작가/단행본", "작가/별빛/1권", "작가/별빛/2권"])

        // And everything back to the top.
        try folders.move(books: [key(single, "")], folders: ["작가/별빛", "작가/_작가"], into: "", state: &state)
        #expect(shown(state) == ["Comic/Loose", "_작가/김하늘/바다", "_작가/빈 폴더/", "별빛/1권", "별빛/2권", "단행본", "작가/"])
        #expect(state.places == [key(comics, "_작가/김하늘/바다"): "_작가/김하늘"])
    }

    @Test("A folder is not moved into itself or onto a folder of its name, and the rest of the move still happens")
    func folderMoveRefusals() throws {
        var state = LockedContentState()
        try folders.createFolder(named: "별빛", in: "Comic", state: &state)
        let refusals = try folders.move(
            books: [key(single, "")], folders: ["Comic", "별빛", "No Such", "Comic/_작가"], into: "Comic", state: &state)
        // "Comic/_작가" lies inside "Comic", which was chosen too: it is not acted on by itself.
        #expect(refusals == [
            LockedFolders.Refusal(name: "Comic", failure: .intoItself),
            LockedFolders.Refusal(name: "별빛", failure: .nameTaken),
            LockedFolders.Refusal(name: "No Such", failure: .notAFolder),
        ])
        #expect(shown(state) == ["Comic/Loose", "Comic/_작가/김하늘/바다", "Comic/단행본", "Comic/별빛/", "별빛/1권", "별빛/2권"])

        #expect(try folders.move(books: [], folders: ["Comic"], into: "Comic/_작가/김하늘", state: &state)
            == [LockedFolders.Refusal(name: "Comic", failure: .intoItself)])
        // Already there: nothing happens and nothing is refused.
        let before = state
        #expect(try folders.move(books: [], folders: ["Comic/_작가"], into: "Comic", state: &state).isEmpty)
        #expect(state == before)
    }

    @Test("Two folders of one name moved together: the first arrives, the second finds the name taken")
    func twoFoldersOfOneNameInOneMove() throws {
        var state = LockedContentState()
        try folders.createFolder(named: "작가", in: "", state: &state)
        try folders.createFolder(named: "별빛", in: "Comic", state: &state)
        let refusals = try folders.move(books: [], folders: ["별빛", "Comic/별빛"], into: "작가", state: &state)
        #expect(refusals == [LockedFolders.Refusal(name: "별빛", failure: .nameTaken)])
        #expect(shown(state) == ["Comic/Loose", "Comic/_작가/김하늘/바다", "Comic/별빛/", "단행본", "작가/별빛/1권", "작가/별빛/2권"])
    }

    @Test("Many folders moved at once land as they would one by one")
    func manyFoldersAtOnce() throws {
        let item = UUID(uuidString: "00000000-0000-0000-0000-000000000009")!
        let books = (1...40).flatMap { shelf in (1...3).map { (key: key(item, "시리즈 \(shelf)/\($0)권"), itemTitle: "Comic") } }
        let folders = LockedFolders(asLocked: LockedBookPlace.asLocked(books))
        let chosen = (1...40).map { "Comic/시리즈 \($0)" }

        var together = LockedContentState()
        try folders.createFolder(named: "작가", in: "", state: &together)
        try folders.createFolder(named: "메모", in: "Comic/시리즈 7", state: &together)
        var oneByOne = together
        #expect(try folders.move(books: [], folders: chosen, into: "작가", state: &together).isEmpty)
        for folder in chosen { try folders.move(books: [], folders: [folder], into: "작가", state: &oneByOne) }

        #expect(together == oneByOne)
        let arrangement = folders.arrangement(of: together)
        #expect(arrangement.folders(in: "작가").count == 40)
        #expect(arrangement.bookCount(atOrBelow: "작가") == 120)
        #expect(arrangement.hasFolder("작가/시리즈 7/메모") && !arrangement.hasFolder("Comic"))
    }

    @Test("A place or a made folder with an empty name in it is passed over: the book lies where it was locked")
    func oddRecordsHideNothing() throws {
        let record = """
        {"formatVersion":1,"books":[],"favorites":[],
         "places":[{"item":"\(series.uuidString)","directory":"1권","folder":"/"},
                   {"item":"\(series.uuidString)","directory":"2권","folder":"X//Y"},
                   {"item":"\(single.uuidString)","directory":"","folder":"작가/"},
                   {"item":"\(comics.uuidString)","directory":"Loose","folder":"새 곳/안"}],
         "folders":["/","A//B","/C","D/","좋은 폴더"]}
        """
        let state = try LockedContentState(record: Data(record.utf8))
        let arrangement = folders.arrangement(of: state)
        // Every book exactly once, each in a folder that can be browsed to from the top.
        #expect(shown(state) == ["Comic/_작가/김하늘/바다", "별빛/1권", "별빛/2권", "단행본", "새 곳/안/Loose", "좋은 폴더/"])
        #expect(arrangement.folders(in: "").sorted() == ["Comic", "별빛", "새 곳", "좋은 폴더"])
        #expect(arrangement.books(atOrBelow: "").count == 5)
    }

    @Test("A book chosen with the folder it lies in goes with the folder, not out of it")
    func aBookGoesWithItsFolder() throws {
        var state = LockedContentState()
        try folders.createFolder(named: "작가", in: "", state: &state)
        try folders.move(books: [key(series, "1권")], folders: ["별빛"], into: "작가", state: &state)
        #expect(shown(state) == ["Comic/Loose", "Comic/_작가/김하늘/바다", "단행본", "작가/별빛/1권", "작가/별빛/2권"])
    }

    @Test("Removes a folder that holds no book, and never one that does")
    func removesAnEmptyFolder() throws {
        var state = LockedContentState()
        try folders.createFolder(named: "작가", in: "", state: &state)
        try folders.createFolder(named: "김하늘", in: "작가", state: &state)
        #expect(failure { try folders.removeFolder(at: "별빛", state: &state) } == .notEmpty)
        #expect(failure { try folders.removeFolder(at: "Comic/_작가", state: &state) } == .notEmpty)
        #expect(failure { try folders.removeFolder(at: "", state: &state) } == .notAFolder)
        #expect(failure { try folders.removeFolder(at: "No Such", state: &state) } == .notAFolder)

        try folders.move(books: [key(single, "")], folders: [], into: "작가/김하늘", state: &state)
        #expect(failure { try folders.removeFolder(at: "작가", state: &state) } == .notEmpty)
        try folders.move(books: [key(single, "")], folders: [], into: "", state: &state)
        // With the folder made inside it.
        try folders.removeFolder(at: "작가", state: &state)
        #expect(state == LockedContentState())
    }

    @Test("A folder all of whose books were moved out is gone, unless the owner made it or one inside it")
    func emptiedFolders() throws {
        var state = LockedContentState()
        try folders.createFolder(named: "작가", in: "", state: &state)
        try folders.createFolder(named: "새 폴더", in: "별빛", state: &state)
        try folders.move(books: [key(series, "1권"), key(series, "2권"), key(comics, "Loose"), key(comics, "_작가/김하늘/바다")], folders: [], into: "작가", state: &state)
        // "Comic" held only books and is gone; "별빛" stays for the folder made inside it.
        #expect(shown(state) == ["단행본", "별빛/새 폴더/", "작가/1권", "작가/2권", "작가/Loose", "작가/바다"])
        #expect(!folders.arrangement(of: state).hasFolder("Comic"))
    }

    @Test("The arrangement is kept in the record, and a record without one reads as before")
    func record() throws {
        var state = LockedContentState()
        let plain = try state.record()
        #expect(!String(decoding: plain, as: UTF8.self).contains("places"))
        #expect(!String(decoding: plain, as: UTF8.self).contains("folders"))

        try folders.createFolder(named: "작가", in: "", state: &state)
        try folders.move(books: [key(series, "2권")], folders: [], into: "작가", state: &state)
        let read = try LockedContentState(record: try state.record())
        #expect(read == state)
        #expect(read.places == [key(series, "2권"): "작가"])
        #expect(read.madeFolders == ["작가"])
        #expect(try read.record() == state.record())
    }

    @Test("When a lock is removed its books' places are forgotten; a folder the owner made stays")
    func removingItems() throws {
        var state = LockedContentState()
        try folders.createFolder(named: "작가", in: "", state: &state)
        try folders.move(books: [key(series, "2권"), key(single, "")], folders: [], into: "작가", state: &state)
        #expect(state.itemIDs == [series, single])

        state.removeItems([series])
        #expect(state.places == [key(single, ""): "작가"])
        state.removeItems(notIn: [])
        #expect(state.places.isEmpty)
        #expect(state.madeFolders == ["작가"])
    }
}
