import Foundation
import Testing
@testable import OrihonCore

/// The reader saves every book's settings through `BookSettingsStore`; a locked book's must reach
/// the vault's record and never UserDefaults.
@Suite("Settings of locked books")
struct LockedSettingsRouteTests {
    let itemID = UUID()
    var lockedID: String { BookID.locked(LockedBookKey(itemID: itemID, directory: "Chapter 01")) }
    var key: LockedBookKey { LockedBookKey(itemID: itemID, directory: "Chapter 01") }

    func settings(page: Int) -> BookSettings {
        var settings = BookSettings()
        settings.lastPage = page
        return settings
    }

    @Test func withTheVaultLockedTheyAreNeitherReadNorWrittenAnywhere() throws {
        let defaults = try ScratchDefaults()
        let store = BookSettingsStore(defaults: defaults.defaults, lockedBooks: LockedBookSettingsRoute())
        for id in [lockedID, "vault:\(itemID.uuidString):3"] {
            store.save(settings(page: 4), forBookID: id)
            store.recordOpening(ofBookID: id)
            #expect(store.savedSettings(forBookID: id) == nil)
            #expect(store.settings(forBookID: id) == BookSettings())
        }
        #expect(defaults.keys.isEmpty)
    }

    @Test func withTheVaultOpenTheyGoToTheRecord() throws {
        let defaults = try ScratchDefaults()
        let route = LockedBookSettingsRoute()
        let session = RecordingSession()
        route.connect(session.session)
        let store = BookSettingsStore(defaults: defaults.defaults, lockedBooks: route)

        store.save(settings(page: 4), forBookID: lockedID)
        #expect(store.savedSettings(forBookID: lockedID) == settings(page: 4))
        let openedAt = Date(timeIntervalSince1970: 1_800_000_000)
        store.recordOpening(ofBookID: lockedID, at: openedAt)
        var expected = settings(page: 4)
        expected.lastOpened = openedAt
        #expect(session.session.state.settings(for: key) == expected)
        // An ID of the old form names no book in the record.
        store.save(settings(page: 1), forBookID: "vault:\(itemID.uuidString):3")
        #expect(session.session.state.books.count == 1)
        #expect(defaults.keys.isEmpty)
    }

    @Test func visibleBooksStillGoToUserDefaults() throws {
        let defaults = try ScratchDefaults()
        let route = LockedBookSettingsRoute()
        let session = RecordingSession()
        route.connect(session.session)
        let store = BookSettingsStore(defaults: defaults.defaults, lockedBooks: route)
        store.save(settings(page: 2), forBookID: "folder:A")
        #expect(defaults.keys == ["book.folder:A"])
        #expect(session.session.state == LockedContentState())
    }

    /// The reader saves on every page turn; those writes can wait a moment, other changes cannot.
    @Test func aPageTurnIsAChangeOfPlaceAndAnythingElseIsNot() throws {
        let defaults = try ScratchDefaults()
        let route = LockedBookSettingsRoute()
        let session = RecordingSession()
        route.connect(session.session)
        let store = BookSettingsStore(defaults: defaults.defaults, lockedBooks: route)

        store.recordOpening(ofBookID: lockedID)
        var current = store.settings(forBookID: lockedID)
        current.lastPage = 2
        store.save(current, forBookID: lockedID)
        current.lastPage = 4
        store.save(current, forBookID: lockedID)
        store.save(current, forBookID: lockedID)
        current.direction = .leftToRight
        store.save(current, forBookID: lockedID)
        #expect(session.changes.values == [.other, .place, .place, .other])
    }

    /// Marking a locked book unread goes to the record and is written at once, as a change the
    /// screens redraw for, not held back as a page turn.
    @Test func markingALockedBookUnreadIsWrittenAtOnce() throws {
        let defaults = try ScratchDefaults()
        let route = LockedBookSettingsRoute()
        let session = RecordingSession()
        route.connect(session.session)
        let store = BookSettingsStore(defaults: defaults.defaults, lockedBooks: route)

        store.recordOpening(ofBookID: lockedID)
        var current = store.settings(forBookID: lockedID)
        current.lastPage = 3
        current.direction = .leftToRight
        store.save(current, forBookID: lockedID)
        #expect(store.markUnread(bookID: lockedID))
        #expect(session.changes.values == [.other, .other, .other])
        let unread = try #require(session.session.state.settings(for: key))
        #expect(unread.isUnread && unread.lastPage == 0 && unread.lastOpened == nil)
        #expect(unread.direction == .leftToRight)
        #expect(session.session.state.lastRead(key) == nil)
        // Nothing more to clear, so nothing changes.
        #expect(!store.markUnread(bookID: lockedID))
        #expect(session.changes.values.count == 3)
        #expect(defaults.keys.isEmpty)
    }

    /// Even from the first page, or with no date, marking unread changes more than the place.
    @Test func markingUnreadIsNeverAChangeOfPlace() {
        var opened = BookSettings()
        opened.lastOpened = Date(timeIntervalSince1970: 100)
        var undatedWithPlace = BookSettings()
        undatedWithPlace.lastPage = 4
        for old in [opened, undatedWithPlace, BookSettings()] {
            var unread = old
            unread.markUnread()
            #expect(LockedBookSettingsRoute.change(from: old, to: unread) == .other)
        }
    }

    /// With the vault locked, marking unread neither finds a locked book nor writes anywhere.
    @Test func withTheVaultLockedMarkingUnreadDoesNothing() throws {
        let defaults = try ScratchDefaults()
        let store = BookSettingsStore(defaults: defaults.defaults, lockedBooks: LockedBookSettingsRoute())
        #expect(!store.markUnread(bookID: lockedID))
        #expect(defaults.keys.isEmpty)
    }

    @Test func afterDisconnectingNothingIsReadOrWritten() throws {
        let defaults = try ScratchDefaults()
        let route = LockedBookSettingsRoute()
        let session = RecordingSession()
        route.connect(session.session)
        let store = BookSettingsStore(defaults: defaults.defaults, lockedBooks: route)
        store.save(settings(page: 4), forBookID: lockedID)
        route.disconnect()
        #expect(store.savedSettings(forBookID: lockedID) == nil)
        store.save(settings(page: 9), forBookID: lockedID)
        #expect(session.session.state.settings(for: key) == settings(page: 4))
        #expect(defaults.keys.isEmpty)
    }

    /// Entries an earlier build left are imported at the next unlock, not read as history.
    @Test func lastOpenedDatesIgnoreEntriesOfLockedBooks() throws {
        let defaults = try ScratchDefaults()
        let store = BookSettingsStore(defaults: defaults.defaults, lockedBooks: LockedBookSettingsRoute())
        store.recordOpening(ofBookID: "folder:A", at: Date(timeIntervalSince1970: 100))
        var legacy = BookSettings()
        legacy.lastOpened = Date(timeIntervalSince1970: 300)
        defaults.defaults.set(try PropertyListEncoder().encode(legacy), forKey: "book.vault:\(itemID.uuidString):0")
        #expect(store.lastOpenedDates() == ["folder:A": Date(timeIntervalSince1970: 100)])
        #expect(store.legacyLockedSettings() == ["vault:\(itemID.uuidString):0": legacy])
        store.removeLegacyLockedSettings()
        #expect(defaults.keys == ["book.folder:A"])
    }

    @Test func entriesAtOrBelowAFolderAreListedAndRestoredWithoutOverwriting() throws {
        let defaults = try ScratchDefaults()
        let store = BookSettingsStore(defaults: defaults.defaults, lockedBooks: LockedBookSettingsRoute())
        for (id, page) in [("folder:Vol 1", 1), ("folder:Vol 1/Extra", 2), ("folder:Vol 10", 3)] {
            store.save(settings(page: page), forBookID: id)
        }
        #expect(store.settings(atOrBelow: "Vol 1") == ["folder:Vol 1": settings(page: 1), "folder:Vol 1/Extra": settings(page: 2)])
        store.restore(["folder:Vol 10": settings(page: 7), "folder:Vol 2": settings(page: 8), lockedID: settings(page: 9)])
        #expect(store.settings(forBookID: "folder:Vol 10") == settings(page: 3))
        #expect(store.settings(forBookID: "folder:Vol 2") == settings(page: 8))
        #expect(!defaults.keys.contains { $0.contains("vault:") })
    }
}

@Suite("A session of the record")
struct LockedContentSessionTests {
    let key = LockedBookKey(itemID: UUID(), directory: "")

    func settings(page: Int) -> BookSettings {
        var settings = BookSettings()
        settings.lastPage = page
        return settings
    }

    @Test func savingWritesTheNewestStateOnlyWhenItChanged() throws {
        let recording = RecordingSession()
        let session = recording.session
        try session.save()
        #expect(recording.writes.values.isEmpty)

        session.update { $0.save(settings(page: 1), for: key) }
        #expect(session.hasUnsavedChanges)
        try session.save()
        try session.save()
        session.update { $0.save(settings(page: 2), for: key) }
        try session.save()
        #expect(recording.writes.values.count == 2)
        #expect(try LockedContentState(record: #require(recording.writes.values.last)).settings(for: key) == settings(page: 2))
        #expect(!session.hasUnsavedChanges)
    }

    @Test func anUpdateThatChangesNothingIsNotAChange() throws {
        let recording = RecordingSession()
        recording.session.update { $0.removeFavorite(key) }
        #expect(recording.changes.values.isEmpty)
        #expect(!recording.session.hasUnsavedChanges)
    }

    @Test func aFailedWriteIsTriedAgainAtTheNextSave() throws {
        let recording = RecordingSession(failingWrites: 1)
        recording.session.update { $0.addFavorite(key, at: Date(timeIntervalSince1970: 0)) }
        #expect(throws: RecordingSession.WriteFailure.self) { try recording.session.save() }
        #expect(recording.session.hasUnsavedChanges)
        try recording.session.save()
        #expect(recording.writes.values.count == 1)
        #expect(!recording.session.hasUnsavedChanges)
    }

    /// A save after closing writes nothing and says so: a caller that deletes something once it
    /// is "saved" (the one-time import) must not be told it was.
    @Test func aClosedSessionForgetsItsStateAndWritesNothing() throws {
        let recording = RecordingSession()
        let session = recording.session
        session.update { $0.save(settings(page: 3), for: key) }
        session.close()
        #expect(session.state == LockedContentState())
        #expect(session.update { $0.save(settings(page: 4), for: key) } == nil)
        #expect(throws: LockedContentSession.Closed.self) { try session.save() }
        #expect(recording.writes.values.isEmpty)
    }

    /// `close()` waits for a save that is writing, so nothing is written after the vault was told
    /// to lock. The write blocks until either `close()` returns (which it must not do first) or
    /// half a second passes.
    @Test func closingWaitsForASaveThatIsWriting() throws {
        let inWrite = DispatchSemaphore(value: 0)
        let closeReturned = DispatchSemaphore(value: 0)
        let closedDuringWrite = Recorder<Bool>()
        let session = LockedContentSession(
            state: LockedContentState(),
            write: { _ in
                inWrite.signal()
                closedDuringWrite.record(closeReturned.wait(timeout: .now() + 0.5) == .success)
            },
            didChange: { _ in })
        session.update { $0.save(settings(page: 1), for: key) }
        let done = DispatchGroup()
        DispatchQueue.global().async(group: done) { try? session.save() }
        inWrite.wait()
        DispatchQueue.global().async(group: done) {
            session.close()
            closeReturned.signal()
        }
        done.wait()
        #expect(closedDuringWrite.values == [false])
    }

    /// A save takes the state it writes only once no other save is writing, so a change made
    /// while one is writing is in the next write, never a stale copy taken before it.
    @Test func aSaveWaitingForAnotherWritesTheStateAsItIsWhenItsTurnComes() throws {
        let firstWriteHeld = DispatchSemaphore(value: 0)
        let releaseFirstWrite = DispatchSemaphore(value: 0)
        let writes = Recorder<Data>()
        let session = LockedContentSession(
            state: LockedContentState(),
            write: { data in
                if writes.values.isEmpty {
                    firstWriteHeld.signal()
                    releaseFirstWrite.wait()
                }
                writes.record(data)
            },
            didChange: { _ in })
        session.update { $0.save(settings(page: 1), for: key) }
        let done = DispatchGroup()
        DispatchQueue.global().async(group: done) { try? session.save() }
        firstWriteHeld.wait()
        session.update { $0.save(settings(page: 2), for: key) }
        DispatchQueue.global().async(group: done) { try? session.save() }
        // Long enough for the second save to have taken a copy, if it took one before its turn.
        Thread.sleep(forTimeInterval: 0.2)
        session.update { $0.save(settings(page: 3), for: key) }
        releaseFirstWrite.signal()
        done.wait()
        #expect(try LockedContentState(record: #require(writes.values.last)).settings(for: key) == settings(page: 3))
        #expect(!session.hasUnsavedChanges)
    }

    /// A session abandoned while a write is stuck returns at once, and a save queued behind that
    /// write writes nothing when its turn comes, so nothing from the old session can land after the
    /// vault is unlocked again. Only the stuck write itself may still land.
    @Test func anAbandonedSessionWritesNothingQueuedBehindAStuckWrite() throws {
        let firstWriteHeld = DispatchSemaphore(value: 0)
        let releaseFirstWrite = DispatchSemaphore(value: 0)
        let abandonReturned = DispatchSemaphore(value: 0)
        let writes = Recorder<Data>()
        let session = LockedContentSession(
            state: LockedContentState(),
            write: { data in
                if writes.values.isEmpty {
                    firstWriteHeld.signal()
                    releaseFirstWrite.wait()
                }
                writes.record(data)
            },
            didChange: { _ in })
        session.update { $0.save(settings(page: 1), for: key) }
        let done = DispatchGroup()
        DispatchQueue.global().async(group: done) { try? session.save() }
        firstWriteHeld.wait()
        session.update { $0.save(settings(page: 2), for: key) }
        let queuedSave = Recorder<Bool>()
        DispatchQueue.global().async(group: done) { queuedSave.record((try? session.save()) != nil) }
        // Long enough for the second save to be waiting for the first.
        Thread.sleep(forTimeInterval: 0.2)
        DispatchQueue.global().async(group: done) {
            session.abandon()
            abandonReturned.signal()
        }
        let abandonedWithoutWaiting = abandonReturned.wait(timeout: .now() + 0.5) == .success
        releaseFirstWrite.signal()
        done.wait()
        #expect(abandonedWithoutWaiting)
        #expect(writes.values.count == 1)
        #expect(try LockedContentState(record: #require(writes.values.first)).settings(for: key) == settings(page: 1))
        #expect(queuedSave.values == [false])
        #expect(session.state == LockedContentState())
    }

    /// Writes from the reader and the app race with a save at lock time; the newest state lands last.
    @Test func concurrentUpdatesAndSavesEndWithTheNewestStateWritten() throws {
        let recording = RecordingSession()
        let session = recording.session
        DispatchQueue.concurrentPerform(iterations: 64) { page in
            session.update(.place) { state in
                let current = state.settings(for: key)?.lastPage ?? 0
                state.save(settings(page: max(current, page)), for: key)
            }
            try? session.save()
        }
        try session.save()
        let last = try LockedContentState(record: #require(recording.writes.values.last))
        #expect(last == session.state)
        #expect(last.settings(for: key)?.lastPage == 63)
    }
}

/// A session whose writes and change notices are recorded.
final class RecordingSession: Sendable {
    struct WriteFailure: Error {}

    let writes = Recorder<Data>()
    let changes = Recorder<LockedContentSession.Change>()
    let session: LockedContentSession

    init(state: LockedContentState = LockedContentState(), failingWrites: Int = 0) {
        let writes = writes
        let changes = changes
        let failures = Recorder<Bool>()
        session = LockedContentSession(
            state: state,
            write: { data in
                failures.record(true)
                if failures.values.count <= failingWrites { throw WriteFailure() }
                writes.record(data)
            },
            didChange: { changes.record($0) })
    }
}

/// Collects values from `@Sendable` callbacks and concurrent work.
final class Recorder<Value: Sendable>: @unchecked Sendable {
    // `recorded` is only touched under `lock`.
    private let lock = NSLock()
    private var recorded: [Value] = []

    func record(_ value: Value) {
        lock.withLock { recorded.append(value) }
    }

    var values: [Value] {
        lock.withLock { recorded }
    }
}
