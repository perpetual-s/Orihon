import Foundation
import Testing
@testable import OrihonCore

/// The orders in which a lock, a walk, a match and typing can meet. In every one, a folder that
/// was locked is in neither the index nor the results afterwards, and nothing of it is kept for
/// work that no longer runs.
@Suite("Folder search session")
struct FolderSearchSessionTests {
    /// A shelf two levels below `Comic`, holding "Vol 2", "Vol 2/_컬러" and "Vol 10".
    static let series = "Comic/_작가/김하늘/Series"
    static let volumes = ["_작가/김하늘/Series/Vol 2", "_작가/김하늘/Series/Vol 10"]

    /// The index of `Comic` as a walk finds it while every folder is still there.
    private func walkedComic(_ library: [String] = FolderIndexTests.library) throws -> FolderIndex {
        try withTemporaryDirectory { root in
            try makeTree(library, in: root)
            return try FolderIndex.walk(root.appendingPathComponent("Comic"), rootPath: "Comic")
        }
    }

    /// Runs a match as the app does, off to one side, so a test decides when its result arrives.
    private func run(_ match: FolderSearchSession.Match) throws -> FolderIndex.Matches {
        try match.index.matches(LibrarySearch(match.query), limit: 200)
    }

    private func shown(_ session: FolderSearchSession, _ query: String) -> [String] {
        session.shown(for: query)?.folders.map(\.path) ?? []
    }

    private func holdsSeries(_ index: FolderIndex?) -> Bool {
        index?.folders.contains { $0.path.hasPrefix("_작가/김하늘/Series") } ?? false
    }

    /// A session whose folders are read and whose results for `query` are on screen.
    private func settled(on query: String, over index: FolderIndex) throws -> FolderSearchSession {
        var session = FolderSearchSession(rootPath: "Comic")
        _ = session.searchOpened()
        _ = session.walkFinished(index, generation: 1)
        let step1 = session.queryChanged(to: query)
        let match = try #require(step1.match)
        session.matchFinished(try run(match), of: match)
        return session
    }

    @Test("A search reads the folders below once it opens, then matches what is typed")
    func opensWalksAndMatches() throws {
        let comic = try walkedComic()
        var session = FolderSearchSession(rootPath: "Comic")
        #expect(session.shown(for: "") == nil)
        #expect(session.shown(for: "  ") == nil)

        let step2 = session.searchOpened()
        #expect(step2.walk == 1)
        #expect(session.isWalking)
        // Opening again while it runs starts nothing.
        let step3 = session.searchOpened()
        #expect(step3.walk == nil)

        // Typed before the folders are read: nothing to match yet, and it says it is reading.
        let typed = session.queryChanged(to: "vol")
        #expect(typed.walk == nil)
        #expect(typed.match == nil)
        #expect(session.shown(for: "vol")?.isReading == true)
        #expect(session.shown(for: "vol")?.hasResults == true)

        let step4 = session.walkFinished(comic, generation: 1)
        let walked = try #require(step4)
        let match = try #require(walked.match)
        #expect(!session.isWalking)
        #expect(session.shown(for: "vol")?.isReading == true)
        session.matchFinished(try run(match), of: match)
        #expect(shown(session, "vol") == Self.volumes)
        #expect(session.shown(for: "vol")?.isReading == false)
        #expect(session.shown(for: "vol").map { $0.folders.map(session.relativePath(of:)) } == Self.volumes.map { "Comic/" + $0 })

        // Read already: typing more starts a match and no walk.
        let more = session.queryChanged(to: "vol 1")
        #expect(more.walk == nil)
        #expect(more.match?.query == "vol 1")
    }

    @Test("A folder locked while the walk runs is in neither the index nor the results")
    func lockDuringAWalk() throws {
        // Read before the lock, as the running walk did: it holds the folder.
        let comic = try walkedComic()
        #expect(holdsSeries(comic))
        var session = FolderSearchSession(rootPath: "Comic")
        let step5 = session.queryChanged(to: "vol")
        #expect(step5.walk == 1)

        _ = session.folderWasLocked(atPath: Self.series)
        #expect(session.pathsHeldForRunningWalk == [Self.series])

        // Whether the walk ended just before the lock or after it, its index arrives now.
        let step6 = session.walkFinished(comic, generation: 1)
        let work = try #require(step6)
        #expect(!holdsSeries(session.index))
        #expect(session.index?.folders.isEmpty == false)
        #expect(session.pathsHeldForRunningWalk.isEmpty)
        let match = try #require(work.match)
        #expect(!holdsSeries(match.index))
        session.matchFinished(try run(match), of: match)
        #expect(shown(session, "vol").isEmpty)
        #expect(session.shown(for: "vol")?.hasResults == false)
    }

    @Test("A walk that was replaced cannot bring a locked folder back, and its replacement is cleared of it")
    func lockAfterAWalkWasReplaced() throws {
        let comic = try walkedComic()
        var session = FolderSearchSession(rootPath: "Comic")
        let step7 = session.queryChanged(to: "vol")
        #expect(step7.walk == 1)
        // Results are wanted, so a change to the library walks again at once.
        let again = session.libraryMayHaveChanged()
        #expect(again.cancelsWalk)
        #expect(again.walk == 2)

        _ = session.folderWasLocked(atPath: Self.series)

        // The first walk's index arrives late and is dropped.
        let late = session.walkFinished(comic, generation: 1)
        #expect(late == nil)
        #expect(session.index == nil)
        #expect(session.isWalking)

        // The second began before the lock, so it found the folder too.
        let step8 = session.walkFinished(comic, generation: 2)
        let work = try #require(step8)
        #expect(!holdsSeries(session.index))
        let match = try #require(work.match)
        session.matchFinished(try run(match), of: match)
        #expect(shown(session, "vol").isEmpty)
        #expect(session.pathsHeldForRunningWalk.isEmpty)
    }

    @Test("A lock after the query was cleared during a walk still clears the walk's index")
    func lockAfterTheQueryWasClearedDuringAWalk() throws {
        let comic = try walkedComic()
        var session = FolderSearchSession(rootPath: "Comic")
        let step9 = session.queryChanged(to: "vol")
        #expect(step9.walk == 1)
        // As the vault locking clears every search.
        let cleared = session.queryChanged(to: "")
        #expect(cleared.cancelsMatch)
        #expect(cleared.walk == nil)

        _ = session.folderWasLocked(atPath: Self.series)

        let step10 = session.walkFinished(comic, generation: 1)
        let work = try #require(step10)
        #expect(work.match == nil)
        #expect(!holdsSeries(session.index))

        let typed = session.queryChanged(to: "vol")
        #expect(typed.walk == nil)
        let match = try #require(typed.match)
        session.matchFinished(try run(match), of: match)
        #expect(shown(session, "vol").isEmpty)
    }

    @Test("A library change with nothing typed stops the walk and keeps nothing of a lock for it")
    func libraryChangeWithNothingTypedStopsTheWalk() throws {
        let comic = try walkedComic()
        var session = FolderSearchSession(rootPath: "Comic")
        let step11 = session.searchOpened()
        #expect(step11.walk == 1)
        _ = session.folderWasLocked(atPath: Self.series)
        #expect(session.pathsHeldForRunningWalk == [Self.series])

        // The lock's own change to the library reaches the listing next.
        let change = session.libraryMayHaveChanged()
        #expect(change.cancelsWalk)
        #expect(change.walk == nil)
        #expect(!session.isWalking)
        #expect(session.pathsHeldForRunningWalk.isEmpty)

        // The stopped walk's index arrives all the same and is dropped.
        let late = session.walkFinished(comic, generation: 1)
        #expect(late == nil)
        #expect(session.index == nil)

        // The next use of the search reads the folders again, as a new walk.
        let step12 = session.searchOpened()
        #expect(step12.walk == 3)
        // A lock with no walk running is not held for one.
        var idle = FolderSearchSession(rootPath: "Comic")
        let work = idle.folderWasLocked(atPath: Self.series)
        #expect(work.walk == nil)
        #expect(work.match == nil)
        #expect(idle.pathsHeldForRunningWalk.isEmpty)
        #expect(idle.index == nil)
    }

    @Test("A match that began before a lock is dropped when it ends")
    func matchStartedBeforeALock() throws {
        let comic = try walkedComic()
        var session = FolderSearchSession(rootPath: "Comic")
        _ = session.searchOpened()
        _ = session.walkFinished(comic, generation: 1)
        let step13 = session.queryChanged(to: "vol")
        let before = try #require(step13.match)

        let locked = session.folderWasLocked(atPath: Self.series)
        #expect(locked.cancelsMatch)
        let after = try #require(locked.match)

        // The older match ran over the index as it was and found the folder.
        #expect(try run(before).folders.map(\.path) == Self.volumes)
        session.matchFinished(try run(before), of: before)
        #expect(shown(session, "vol").isEmpty)
        #expect(session.shown(for: "vol")?.isReading == true)

        session.matchFinished(try run(after), of: after)
        #expect(shown(session, "vol").isEmpty)
        #expect(session.shown(for: "vol")?.isReading == false)
    }

    @Test("A locked folder leaves the results on screen at once, with what is inside it and nothing else")
    func lockTakesResultsOffTheScreenAtOnce() throws {
        let comic = try walkedComic()
        var session = try settled(on: "vol", over: comic)
        #expect(shown(session, "vol") == Self.volumes)

        // "Vol 1" is not "Vol 10", and a folder elsewhere changes nothing.
        _ = session.folderWasLocked(atPath: Self.series + "/Vol 1")
        _ = session.folderWasLocked(atPath: "Elsewhere")
        #expect(shown(session, "vol") == Self.volumes)

        // One result, in the other spelling of its parent's name. The match the lock started has
        // not ended, and need not: what is shown is this query's results already, without it.
        let decomposed = (Self.series + "/Vol 2").decomposedStringWithCanonicalMapping
        _ = session.folderWasLocked(atPath: decomposed)
        #expect(shown(session, "vol") == ["_작가/김하늘/Series/Vol 10"])
        #expect(session.shown(for: "vol")?.isReading == false)

        // The shelf holding the rest, and then the walked folder's own parent.
        _ = session.folderWasLocked(atPath: Self.series)
        #expect(shown(session, "vol").isEmpty)
        var other = try settled(on: "garden", over: comic)
        #expect(shown(other, "garden") == ["_작가/Abe/Garden"])
        _ = other.folderWasLocked(atPath: "Comic")
        #expect(shown(other, "garden").isEmpty)
        #expect(other.index?.folders.isEmpty == true)
    }

    @Test("Only the latest match is kept, and the last results stay while the next are found")
    func onlyTheLatestMatchIsKept() throws {
        let comic = try walkedComic()
        var session = FolderSearchSession(rootPath: "Comic")
        _ = session.searchOpened()
        _ = session.walkFinished(comic, generation: 1)
        let step14 = session.queryChanged(to: "night")
        let first = try #require(step14.match)
        let step15 = session.queryChanged(to: "vol")
        let second = try #require(step15.match)

        session.matchFinished(try run(second), of: second)
        session.matchFinished(try run(first), of: first)
        #expect(shown(session, "vol") == Self.volumes)

        // The next query's match runs: the last results stay, marked as not yet this query's.
        let step16 = session.queryChanged(to: "garden")
        let third = try #require(step16.match)
        #expect(shown(session, "garden") == Self.volumes)
        #expect(session.shown(for: "garden")?.isReading == true)
        session.matchFinished(try run(third), of: third)
        #expect(shown(session, "garden") == ["_작가/Abe/Garden"])
        #expect(session.shown(for: "garden")?.isReading == false)

        // Clearing the query drops the results and the match that was running.
        let step17 = session.queryChanged(to: "vol")
        let fourth = try #require(step17.match)
        let cleared = session.queryChanged(to: "")
        #expect(cleared.cancelsMatch)
        session.matchFinished(try run(fourth), of: fourth)
        #expect(session.shown(for: "") == nil)
        #expect(shown(session, "vol").isEmpty)
    }

    @Test("A library change while results show walks again at once and keeps them until it ends")
    func libraryChangeWithResultsShown() throws {
        let comic = try walkedComic()
        var session = try settled(on: "vol", over: comic)

        let change = session.libraryMayHaveChanged()
        #expect(change.walk == 2)
        #expect(shown(session, "vol") == Self.volumes)
        #expect(session.shown(for: "vol")?.isReading == true)

        // "Vol 10" was removed in Finder meanwhile.
        let without = try walkedComic(FolderIndexTests.library.filter { !$0.contains("Vol 10") })
        let step18 = session.walkFinished(without, generation: 2)
        let work = try #require(step18)
        let match = try #require(work.match)
        session.matchFinished(try run(match), of: match)
        #expect(shown(session, "vol") == ["_작가/김하늘/Series/Vol 2"])
        #expect(session.shown(for: "vol")?.isReading == false)

        // Before anything was read there is nothing to read again.
        var unused = FolderSearchSession(rootPath: "Comic")
        let nothing = unused.libraryMayHaveChanged()
        #expect(nothing.walk == nil)
        #expect(!nothing.cancelsWalk)
    }

    @Test("A lock while the folders are read again takes the folder off the screen and out of the new index")
    func lockDuringAWalkAgainWithResultsShown() throws {
        let comic = try walkedComic()
        let vol2 = "_작가/김하늘/Series/Vol 2", vol10 = "_작가/김하늘/Series/Vol 10"
        var session = try settled(on: "vol", over: comic)
        let change = session.libraryMayHaveChanged()
        #expect(change.walk == 2)

        // Off the screen at once, while the walk and the match the lock started still run.
        let locked = session.folderWasLocked(atPath: "Comic/" + vol2)
        #expect(shown(session, "vol") == [vol10])
        let during = try #require(locked.match)
        session.matchFinished(try run(during), of: during)
        #expect(shown(session, "vol") == [vol10])

        // The walk began before the lock, so its index holds the folder and what is inside it.
        let walked = session.walkFinished(comic, generation: 2)
        let match = try #require(walked?.match)
        #expect(session.index?.folders.contains { $0.path.hasPrefix(vol2) } == false)
        session.matchFinished(try run(match), of: match)
        #expect(shown(session, "vol") == [vol10])
        #expect(session.pathsHeldForRunningWalk.isEmpty)
    }

    @Test("Two folders locked during one walk are both out of its index")
    func twoLocksDuringOneWalk() throws {
        let comic = try walkedComic()
        var session = FolderSearchSession(rootPath: "Comic")
        let typed = session.queryChanged(to: "vol")
        #expect(typed.walk == 1)
        _ = session.folderWasLocked(atPath: Self.series + "/Vol 2")
        _ = session.folderWasLocked(atPath: "Comic/_작가/Abe")
        #expect(session.pathsHeldForRunningWalk.count == 2)

        let walked = session.walkFinished(comic, generation: 1)
        let match = try #require(walked?.match)
        let left = session.index?.folders.map(\.path) ?? []
        #expect(!left.contains { $0.hasPrefix("_작가/김하늘/Series/Vol 2") || $0.hasPrefix("_작가/Abe") })
        #expect(left.contains("_작가/김하늘/Series/Vol 10"))
        session.matchFinished(try run(match), of: match)
        #expect(shown(session, "vol") == ["_작가/김하늘/Series/Vol 10"])
        let garden = session.queryChanged(to: "garden")
        let gardenMatch = try #require(garden.match)
        session.matchFinished(try run(gardenMatch), of: gardenMatch)
        #expect(shown(session, "garden").isEmpty)
    }

    @Test("A lock of the walked folder, or of one holding it, during a walk leaves nothing")
    func lockOfTheWalkedFolderDuringAWalk() throws {
        for lockedPath in ["Comic", "Comic/_작가"] {
            let rootPath = lockedPath == "Comic" ? "Comic" : "Comic/_작가/김하늘"
            let index = try withTemporaryDirectory { root in
                try makeTree(FolderIndexTests.library, in: root)
                return try FolderIndex.walk(root.appendingPathComponent(rootPath), rootPath: rootPath)
            }
            #expect(!index.folders.isEmpty)
            var session = FolderSearchSession(rootPath: rootPath)
            let typed = session.queryChanged(to: "vol")
            #expect(typed.walk == 1)
            _ = session.folderWasLocked(atPath: lockedPath)
            let walked = session.walkFinished(index, generation: 1)
            let match = try #require(walked?.match)
            #expect(session.index?.folders.isEmpty == true)
            session.matchFinished(try run(match), of: match)
            #expect(shown(session, "vol").isEmpty)
        }
    }

    @Test("A walk that failed leaves the search able to read again")
    func walkThatFailed() throws {
        var session = FolderSearchSession(rootPath: "Comic")
        let step19 = session.queryChanged(to: "vol")
        #expect(step19.walk == 1)
        _ = session.folderWasLocked(atPath: Self.series)
        let failed = session.walkFinished(nil, generation: 1)
        #expect(failed == nil)
        #expect(!session.isWalking)
        #expect(session.pathsHeldForRunningWalk.isEmpty)
        let step20 = session.searchOpened()
        #expect(step20.walk == 2)
    }
}
