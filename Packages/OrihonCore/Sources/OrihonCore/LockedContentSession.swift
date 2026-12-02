import Foundation

/// The record of locked content for one unlocked session: the state in memory, and writing it back
/// to the vault. Safe to use from any thread.
///
/// The app creates one when the vault opens and closes it when the vault locks, after a last
/// `save()`. Saves are serialized and each writes the state as it is when the save starts, so the
/// newest state always lands last, however saves from the reader's page turns and the lock race.
public final class LockedContentSession: @unchecked Sendable {
    /// What kind of change an update made, so the app can decide how soon to write it.
    public enum Change: Sendable, Equatable {
        /// Only where a book was left: one comes with every page turn, so writing can wait a moment.
        case place
        /// Anything else, which should be written at once.
        case other
    }

    // `state`, `revision`, `savedRevision` and `isClosed` are only touched under `stateLock`, which
    // is never held across a write or the making of a record. `saveLock` serializes whole saves.
    private let stateLock = NSLock()
    private let saveLock = NSLock()
    private var current: LockedContentState
    private var revision = 0
    private var savedRevision = 0
    private var isClosed = false
    private let write: @Sendable (Data) throws -> Void
    private let didChange: @Sendable (Change) -> Void

    /// `state` is what the record holds now. `write` stores a record in the vault; `didChange` is
    /// called after every update that changed something, on the updating thread, outside any lock.
    public init(
        state: LockedContentState,
        write: @escaping @Sendable (Data) throws -> Void,
        didChange: @escaping @Sendable (Change) -> Void
    ) {
        current = state
        self.write = write
        self.didChange = didChange
    }

    /// The state now; empty once closed.
    public var state: LockedContentState {
        stateLock.withLock { current }
    }

    /// Whether something changed since the last successful save.
    public var hasUnsavedChanges: Bool {
        stateLock.withLock { revision != savedRevision }
    }

    /// Changes the state. Returns what `body` returns, or `nil` once the session is closed, when
    /// nothing is changed.
    @discardableResult
    public func update<Result>(_ change: Change = .other, _ body: (inout LockedContentState) -> Result) -> Result? {
        let outcome: (result: Result, changed: Bool)? = stateLock.withLock {
            guard !isClosed else { return nil }
            var updated = current
            let result = body(&updated)
            guard updated != current else { return (result, false) }
            current = updated
            revision += 1
            return (result, true)
        }
        if outcome?.changed == true { didChange(change) }
        return outcome?.result
    }

    /// Thrown by `save()` once the session is closed: nothing was written, so nothing may be
    /// treated as saved.
    public struct Closed: Error {}

    /// Writes the state if it changed since the last save; returns at once if it did not. A failed
    /// write leaves it unsaved, to be tried again by the next save. Throws `Closed` once closed.
    /// Blocks while another save is writing, and takes the state only then, so the newest state
    /// lands last.
    public func save() throws {
        try saveLock.withLock {
            let pending: (state: LockedContentState, revision: Int)? = try stateLock.withLock {
                guard !isClosed else { throw Closed() }
                guard revision != savedRevision else { return nil }
                return (current, revision)
            }
            guard let pending else { return }
            // Made into a record outside the state's lock, from the copy taken under it: with
            // thousands of books arranged the record takes long enough to make that a page turn,
            // or a cell reading a book's settings, would otherwise wait on it.
            try write(try pending.state.record())
            stateLock.withLock { savedRevision = pending.revision }
        }
    }

    /// Ends the session: the state is dropped from memory and nothing more is read, changed or
    /// written. Save first; a change not yet saved is lost.
    public func close() {
        // Waits for a save in progress, so none writes after the vault was told to lock.
        saveLock.withLock {
            stateLock.withLock {
                isClosed = true
                current = LockedContentState()
            }
        }
    }

    /// Ends the session at once, without waiting for a save that is writing: that write may still
    /// land, but no save waiting behind it writes anything, and the state is dropped from memory.
    /// For a session given up on while a write is stuck; otherwise `close()`, which waits.
    public func abandon() {
        stateLock.withLock {
            isClosed = true
            current = LockedContentState()
        }
    }
}

/// Where `BookSettingsStore` sends the settings of locked books: the open session's record, and
/// nowhere while the vault is locked.
///
/// The reader keeps its own `BookSettingsStore` and saves through it on every page turn without
/// knowing whether the book is locked. This route is how those saves reach the vault's record,
/// and why a locked book's settings can never be written to UserDefaults by any store.
public final class LockedBookSettingsRoute: @unchecked Sendable {
    /// The app's route; the app connects its session here while the vault is open.
    public static let shared = LockedBookSettingsRoute()

    // `session` is only touched under `lock`.
    private let lock = NSLock()
    private var session: LockedContentSession?

    public init() {}

    public func connect(_ session: LockedContentSession) {
        lock.withLock { self.session = session }
    }

    public func disconnect() {
        lock.withLock { session = nil }
    }

    private var connected: LockedContentSession? {
        lock.withLock { session }
    }

    /// `nil` while the vault is locked, and for an ID that names no locked book.
    func savedSettings(forBookID bookID: String) -> BookSettings? {
        guard let key = BookID.lockedKey(of: bookID) else { return nil }
        return connected?.state.settings(for: key)
    }

    /// Dropped while the vault is locked, and for an ID that names no locked book.
    func save(_ settings: BookSettings, forBookID bookID: String) {
        guard let key = BookID.lockedKey(of: bookID), let session = connected else { return }
        session.update(Self.change(from: session.state.settings(for: key), to: settings)) { state in
            state.save(settings, for: key)
        }
    }

    /// A page turn changes only `lastPage`; anything else, a first entry included, is `.other`.
    static func change(from old: BookSettings?, to new: BookSettings) -> LockedContentSession.Change {
        guard var old else { return .other }
        old.lastPage = new.lastPage
        return old == new ? .place : .other
    }
}
