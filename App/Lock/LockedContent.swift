import Foundation
import Observation
import OrihonCore
import OrihonVault

/// What the app remembers about locked content (settings, favorites, last openings), read from
/// the vault's sealed record when the vault opens and dropped from memory when it locks. None of
/// it is ever kept anywhere else (docs/design.md, "Lock").
///
/// Changes are written back off the main thread: at once, except where a book was left, which
/// changes on every page turn and is written a couple of seconds after the first turn of a run.
/// `close()` writes whatever is still unsaved before the vault locks, so nothing is lost when the
/// vault locks or the app goes to the background.
@MainActor
@Observable
final class LockedContent {
    /// Bumped by every change but a page turn, and when the record opens or closes, so views
    /// showing locked favorites, badges and progress redraw. A page turn shows when the reader
    /// closes (`AppModel.readingRevision`).
    private(set) var revision = 0

    @ObservationIgnored private var session: LockedContentSession?
    /// False when the record on disk was written by a newer version: it is left as it is, so this
    /// session starts empty, keeps its changes in memory only and writes nothing.
    @ObservationIgnored private var isWritable = false
    /// Set by `hide()`: the vault is about to lock but an operation is finishing its hand-over.
    @ObservationIgnored private var isHidden = false
    /// Bumped by `close()` and `hide()`, so an opening that finishes after the vault locked, or
    /// was about to, is thrown away.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var scheduledSave: Task<Void, Never>?
    /// Saves `saveNow()` stopped waiting for that have not ended yet. While there are any, writing
    /// blocks behind them, so `close()` does not write or wait on the main thread.
    @ObservationIgnored private var overdueSaves = 0
    @ObservationIgnored private let route: LockedBookSettingsRoute

    /// How long a run of page turns waits before it is written.
    private static let placeSaveDelay = Duration.seconds(2)
    /// How long `saveNow()` waits for the record to be written. The record is small, so a write
    /// still going after this is stuck behind the storage, and the caller goes on without it.
    private static let saveWaitLimit = Duration.seconds(5)

    init(route: LockedBookSettingsRoute = .shared) {
        self.route = route
    }

    var isOpen: Bool { session != nil }

    /// Whether a lock or a lock's removal may move state in or out of the record now.
    enum Availability {
        case writable
        /// Not read: the vault is locked, or reading it failed.
        case unavailable
        /// Written by a newer version of the app, so it is not changed.
        case newerVersion
    }

    var availability: Availability {
        guard session != nil, !isHidden else { return .unavailable }
        return isWritable ? .writable : .newerVersion
    }

    /// The state now; empty while the vault is locked or about to lock.
    var state: LockedContentState {
        _ = revision
        guard !isHidden else { return LockedContentState() }
        return session?.state ?? LockedContentState()
    }

    /// Reads the record from the unlocked vault and starts saving to it; true once open.
    ///
    /// A damaged record starts again empty: nobody can read it, and it is replaced at the first
    /// change. A record from a newer version is left untouched: this session starts empty, keeps
    /// what changes in memory only, and locking or removing a lock is refused meanwhile.
    /// Anything else (a storage error) leaves it closed, to be tried at the next listing.
    func open(_ vault: Vault) async -> Bool {
        if session != nil { return true }
        let generation = generation
        let loaded = await Task.detached(priority: .userInitiated) { Self.load(from: vault) }.value
        guard generation == self.generation else { return false }
        if session != nil { return true }
        guard let loaded else { return false }
        let isWritable = loaded.isWritable
        let session = LockedContentSession(
            state: loaded.state,
            write: { record in
                if isWritable { try vault.setAppData(record) }
            },
            didChange: { [weak self] change in
                Task { @MainActor in self?.sessionDidChange(change) }
            })
        self.session = session
        self.isWritable = isWritable
        isHidden = false
        route.connect(session)
        revision += 1
        return true
    }

    /// Takes the record off screen and away from the reader at once, while keeping the session
    /// for an operation that is still handing its state over (`AppModel.lockVault()`); `close()`
    /// follows when it is done.
    func hide() {
        // An opening still reading is thrown away, so no session appears unhidden and connected to
        // the reader meanwhile; the next unlock opens it again.
        generation += 1
        guard session != nil, !isHidden else { return }
        isHidden = true
        route.disconnect()
        revision += 1
    }

    /// Writes what is unsaved, then forgets everything. Call it before the vault locks: the write
    /// needs the master key. Runs on the main thread, as the vault locks when the app leaves the
    /// foreground and the record is small.
    ///
    /// While a save `saveNow()` gave up on is still writing, it neither writes nor waits: the
    /// session is abandoned at once, so only that write may still land, no save queued behind it
    /// writes anything, and what changed after that write took its copy is lost.
    func close() {
        generation += 1
        scheduledSave?.cancel()
        scheduledSave = nil
        isHidden = false
        guard let session else { return }
        route.disconnect()
        if overdueSaves > 0 {
            session.abandon()
        } else {
            // A failed write loses the changes since the last save; there is nowhere else they may go.
            try? session.save()
            session.close()
        }
        self.session = nil
        revision += 1
    }

    /// Changes the state; `nil` (and no change) once closed. Works while hidden, for the hand-over
    /// of an operation that is finishing.
    @discardableResult
    func update<Result>(_ body: (inout LockedContentState) -> Result) -> Result? {
        session?.update(.other, body)
    }

    /// Writes now and says whether everything is on disk, for a step that must not go on until
    /// it is (deleting what was imported). False when the record cannot be written (closed, or
    /// from a newer version), the write failed, or it had not ended within `saveWaitLimit`; such a
    /// write goes on, and lands or fails on its own.
    func saveNow() async -> Bool {
        guard let session, isWritable else { return false }
        scheduledSave?.cancel()
        scheduledSave = nil
        let save = Task.detached(priority: .userInitiated) { (try? session.save()) != nil }
        if let saved = await BoundedWait.value(of: save, within: Self.saveWaitLimit) {
            return saved
        }
        overdueSaves += 1
        Task { [weak self] in
            _ = await save.value
            self?.overdueSaves -= 1
        }
        return false
    }

    private func sessionDidChange(_ change: LockedContentSession.Change) {
        guard session != nil else { return }
        switch change {
        case .other:
            revision += 1
            saveSoon()
        case .place:
            guard scheduledSave == nil else { return }
            scheduledSave = Task { [weak self] in
                try? await Task.sleep(for: Self.placeSaveDelay)
                guard !Task.isCancelled, let self else { return }
                self.scheduledSave = nil
                self.saveSoon()
            }
        }
    }

    private func saveSoon() {
        guard let session else { return }
        scheduledSave?.cancel()
        scheduledSave = nil
        // A failure stays unsaved and is tried again by the next save, or by `close()`.
        Task.detached(priority: .utility) { try? session.save() }
    }

    nonisolated private static func load(from vault: Vault) -> (state: LockedContentState, isWritable: Bool)? {
        do {
            guard let record = try vault.appData() else { return (LockedContentState(), true) }
            return (try LockedContentState(record: record), true)
        } catch LockedContentState.RecordError.newerFormat {
            return (LockedContentState(), false)
        } catch LockedContentState.RecordError.unreadable, VaultError.corruptedData {
            return (LockedContentState(), true)
        } catch {
            return nil
        }
    }
}
