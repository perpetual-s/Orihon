import Foundation
import Observation
import OrihonCore
import OrihonVault
import SwiftUI
import UIKit

extension Notification.Name {
    /// Posted when the vault locks. Anything holding decrypted pages drops them.
    static let vaultDidLock = Notification.Name("app.orihon.reader.vaultDidLock")
}

/// What a passcode sheet is for.
enum PasscodePrompt: String, Identifiable {
    case create
    case enter

    var id: String { rawValue }
}

/// How a passcode sheet's request ended.
enum PasscodeResult {
    case success
    /// The passcode was wrong. `waitSeconds` is how long the vault now makes the next try wait.
    case wrongPasscode(waitSeconds: Int)
    /// Too many wrong passcodes; this one was not checked.
    case tooManyAttempts(waitSeconds: Int)
    /// The app left the foreground while the passcode was checked, so the vault was locked
    /// again; the sheet asks once more.
    case interrupted
    /// The Face ID or Touch ID prompt was dismissed. Nothing to say: the passcode field is there.
    case cancelled
    case failed(String)
}

/// A long operation in progress, shown over the library: a lock, a lock's removal, a deletion of
/// damaged items, or an import of folders.
struct VaultActivity: Equatable {
    var message: String
    var completedFiles = 0
    var totalFiles = 0
    /// Whether the operation hands state over to the vault's record when it ends, so that a lock
    /// of the vault meanwhile must wait for it (`lockVault()`). An import does not: it only
    /// copies visible folders, and the vault locks at once while one runs.
    var usesVault = true
    /// Which operation this is, so progress still arriving from the one before is not shown as
    /// this one's (`AppModel.beginActivity`).
    var serial = 0
    /// Whether the owner can stop it: an import, which leaves nothing behind when stopped.
    var canCancel = false
    /// Asked to stop; it ends once the file being copied is done.
    var isCancelling = false
}

/// The app's one owner of the vault, its session, and the book open in the reader.
///
/// Vault calls are synchronous and can be slow (unlocking derives a key with 600,000 PBKDF2
/// rounds; locking and restoring touch every file), so they run off the main actor while this
/// model, on the main actor, holds what the screens show.
@MainActor
@Observable
final class AppModel {
    /// The reader's cover, while a book is open. Going on to the next book changes only the book
    /// in it (`openNextBook`), so the cover stays up instead of closing to the library and
    /// opening again.
    var reader: OpenReader? {
        didSet {
            if reader == nil { readingRevision += 1 }
            if reader?.book.id != oldValue?.book.id { forgetNextBook() }
        }
    }
    /// The book shown in the reader, if any.
    var openBook: ReaderBook? { reader?.book }
    /// Bumped when the reader closes and when a visible book is marked unread, the only times a
    /// book's saved place or last opening can change while the library is on screen. A reader
    /// that went on to the next book changed both books' places by the time it closes.
    private(set) var readingRevision = 0
    /// The search for the book that follows the open one, made while the reader shows its last
    /// screen (`readerShowsLastScreen`). Like the card, it is forgotten when the reader closes or
    /// changes book, and so when the vault locks under a locked book.
    @ObservationIgnored var nextBookSearch: NextBookSearch?
    /// The card offering the next book, while it is up.
    var nextBookOffer: NextBookOffer?
    /// Why the next book could not be opened, shown over the reader: `notice` is presented from
    /// beneath the reader's cover, and setting it while the cover is up closed the reader and
    /// showed nothing (iOS 27.2 simulator, 2026-11-27).
    var nextBookFailure: AppNotice?

    /// `nil` until opened; see `openVault()`.
    private(set) var vault: Vault?
    private var vaultOpening: Task<Vault?, Never>?
    private(set) var vaultState = VaultState.noPasscode
    /// Readable items, only while unlocked.
    private(set) var lockedItems: [VaultItemInfo] = [] {
        didSet {
            // Grouped once: `VaultItemInfo.books` regroups every file each time it is read.
            let grouped = lockedItems.map { (item: $0, books: $0.books) }
            lockedFolders = LockedFolders(asLocked: LockedBookPlace.asLocked(grouped.flatMap { item, books in
                books.map { (key: LockedBookKey(itemID: item.id, directory: $0.relativeDirectory), itemTitle: item.title) }
            }))
            // The record is open by now (`refreshItems`), so the books show where the owner put them.
            let arrangement = lockedFolders.arrangement(of: lockedContent.state)
            lockedArrangement = arrangement
            lockedBooks = LockedBook.all(in: grouped, arrangement: arrangement)
            let itemsWithBooks = Set(lockedBooks.map(\.item.id))
            lockedItemsWithoutBooks = lockedItems.filter { !itemsWithBooks.contains($0.id) }
            closeGoneLockedFolders()
        }
    }
    private(set) var lockedBooks: [LockedBook] = [] {
        didSet {
            lockedBooksByKey = Dictionary(lockedBooks.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        }
    }
    /// The same books by where they are in the vault, for the listings of the arrangement, which
    /// name books by their key.
    private(set) var lockedBooksByKey: [LockedBookKey: LockedBook] = [:]
    /// Every locked book where it was locked, with the rules for arranging them (`LockedFolders`);
    /// none while the vault is locked.
    private(set) var lockedFolders = LockedFolders(asLocked: [])
    /// The locked books in the folders the owner arranged them into: what the Locked section and
    /// a locked folder's page list. In memory only, and empty while the vault is locked.
    private(set) var lockedArrangement = LockedArrangement(asLocked: [], state: LockedContentState())

    /// Shows the locked books where the record has them now, after the owner made, moved or
    /// removed something (`AppModel+LockedFolders`). Nothing is read from the vault again.
    func rearrangeLockedBooks() {
        let arrangement = lockedFolders.arrangement(of: lockedContent.state)
        lockedArrangement = arrangement
        lockedBooks = lockedBooks.map { $0.shown(at: arrangement.place(of: $0.key)) }
        closeGoneLockedFolders()
    }

    /// Pops the Library tab's page of every locked folder that no longer exists, and every page
    /// above it: its books were moved out, the folder was removed, or its lock was. A page left
    /// on the stack would name a path that is gone. Not while the vault locks or presents as
    /// locked, when the arrangement empties: `lockVault()` pops every locked folder a turn later.
    func closeGoneLockedFolders() {
        guard vaultState == .unlocked, !lockIsDeferred else { return }
        let arrangement = lockedArrangement
        if let index = libraryPath.firstIndex(where: { $0.lockedFolder.map { !arrangement.hasFolder($0) } ?? false }) {
            libraryPath.removeSubrange(index...)
        }
    }

    /// Opens a locked folder's page on the Library tab, only while the vault is open.
    func openLockedFolder(_ path: String) {
        guard vaultState == .unlocked, !lockIsDeferred, lockedArrangement.hasFolder(path), !path.isEmpty else { return }
        libraryPath.append(.lockedFolder(path))
    }
    /// Readable items that hold no book: none of their images could be measured when they were
    /// locked, so the reader has no page to show. They are listed by title all the same, because
    /// an item nothing lists is a folder nobody can get back.
    private(set) var lockedItemsWithoutBooks: [VaultItemInfo] = []
    private(set) var damagedItemIDs: [UUID] = []
    /// The last listing of the unlocked vault failed, so an empty list would be a false
    /// "nothing is locked".
    private(set) var lockedListingFailed = false

    /// The biometrics this device has enrolled; nil hides everything about biometric unlock.
    private(set) var biometry: Biometry?
    /// Whether the vault opens with a face or finger, as stored. Kept up to date ahead of time,
    /// so the passcode card knows at once whether to ask and is laid out right from its first
    /// frame.
    private(set) var isBiometricUnlockOn = false
    /// The position the owner just gave the switch in Settings, while it is applied or while
    /// the passcode it needs first is asked for; nil otherwise.
    private(set) var requestedBiometricUnlock: Bool?
    /// Why the last change to the switch failed, shown under it.
    private(set) var biometricSwitchFailure: String?

    /// The shelves, or the locked folders, the Library tab has browsed into.
    var libraryPath: [LibraryRoute] = []
    /// The shelves the Favorites tab has browsed into.
    var favoritesPath: [LibraryEntry] = []
    /// The favorited locked shelf the Favorites tab shows, if any. Set only while the vault is open,
    /// and cleared a turn after it locks (`lockVault()`).
    var lockedShelfInFavorites: LockedBookKey?
    var passcodePrompt: PasscodePrompt? {
        didSet { if passcodePrompt == nil { passcodeCardMessage = nil } }
    }
    /// What the Enter Passcode card says when it opens: why the face or finger prompt shown
    /// before it did not open the vault. Cleared when the card closes.
    private(set) var passcodeCardMessage: String?
    /// The face or finger prompt is up with no card behind it; a second request waits it out.
    private var isAskingForBiometricsFirst = false
    var notice: AppNotice?
    /// Shown by the lock button before any folder has been locked.
    var showsLockingHelp = false
    /// A locked book whose item holds several books, waiting for the user to confirm that
    /// removing its lock unlocks all of them.
    var bookAwaitingRemoveLock: LockedBook?
    /// The locked folder with no book whose Remove Lock card is up.
    var itemAwaitingRemoveLock: VaultItemInfo?
    /// A locked folder that holds no book, while its card asks whether to delete it.
    var itemAwaitingDeletion: VaultItemInfo?
    var showsDeleteDamagedConfirmation = false
    /// The card asking before an export replaces a favorites file already in Documents.
    var showsReplaceFavoritesFile = false
    private(set) var activity: VaultActivity?
    /// Bumped whenever folders are added to or removed from Documents, so libraries rescan.
    private(set) var libraryRevision = 0

    let settingsStore = BookSettingsStore()
    /// What is remembered about locked content, in the vault's record; empty while it is locked.
    let lockedContent: LockedContent
    let favorites: Favorites
    let documents = DocumentsFolder.url

    private var pendingAction: PendingAction?
    /// Bumped every time the vault locks, so work that started in an earlier session cannot
    /// leave the vault unlocked or show its results afterwards.
    private(set) var sessionEpoch = 0
    /// Bumped whenever a lock, a removed lock or a deletion moves state in or out of the record,
    /// so a listing taken before it does not prune what it moved.
    @ObservationIgnored var lockedStateMoves = 0
    /// The vault was asked to lock while an operation ran; it presents as locked and locks once the
    /// operation's hand-over is saved (`lockVault()`, `finishDeferredLock()`).
    @ObservationIgnored private(set) var lockIsDeferred = false
    /// Counts the long operations begun, to tell one's progress from the next's.
    @ObservationIgnored private var activitySerial = 0
    /// The copy an import is running, so it can be cancelled (`cancelImport()`), and whether it
    /// was: the folders still waiting are then not started.
    @ObservationIgnored var runningImport: Task<ImportedItem, any Error>?
    @ObservationIgnored var importWasCancelled = false

    init() {
        let lockedContent = LockedContent()
        self.lockedContent = lockedContent
        favorites = Favorites(lockedContent: lockedContent)
        // Before anything reads a book's entry.
        settingsStore.adoptOneSpellingForKeys()
    }

    /// Something asked for that needs the vault unlocked first.
    private enum PendingAction {
        case lock(LibraryEntry)
        case turnOnBiometricUnlock
    }

    // MARK: Session

    /// The app's vault, opened on first use; `nil` if it cannot be opened, in which case a
    /// later call tries again. Its initializer cleans up after interrupted runs, so it runs
    /// off the main actor, and concurrent callers share one attempt because two `Vault`s must
    /// never manage the same directory.
    @discardableResult
    func openVault() async -> Vault? {
        if let vault { return vault }
        if let vaultOpening { return await vaultOpening.value }
        let opening = Task.detached(priority: .userInitiated) { try? Self.makeVault() }
        vaultOpening = opening
        let opened = await opening.value
        vaultOpening = nil
        if let opened {
            vault = opened
            vaultState = opened.state
        }
        return opened
    }

    /// The vault for a user action, telling the user when it cannot be opened.
    private func vaultForUserAction() async -> Vault? {
        let opened = await openVault()
        if opened == nil { notice = VaultMessages.vaultUnavailable }
        return opened
    }

    nonisolated private static func makeVault() throws -> Vault {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return try Vault(
            directory: support.appendingPathComponent("Vault", isDirectory: true),
            secretStore: KeychainDeviceSecretStore(service: "app.orihon.reader.vault", account: "device-secret"),
            biometricKeyStore: KeychainBiometricKeyStore(service: "app.orihon.reader.vault", account: "biometric-key")
        )
    }

    /// Only the background locks the vault. The Face ID or Touch ID prompt makes the scene
    /// inactive, so locking on `.inactive` would lock the vault the prompt is opening.
    func scenePhaseChanged(to phase: ScenePhase) {
        switch phase {
        case .background:
            lockVault()
        case .active:
            // Faces and fingers can be enrolled or removed in Settings while the app is away.
            Task { await refreshBiometricUnlock() }
        default:
            break
        }
    }

    /// Locks the vault and forgets everything read from it: items, covers, what is remembered
    /// about locked books, and the reader's pages, closing the reader if it shows a locked book,
    /// a locked shelf open in Favorites and every locked folder's page on the Library tab.
    ///
    /// While a lock, a lock's removal or a deletion is running, all of that leaves the screen at
    /// once and the app presents as locked, but the vault's key and the record stay until the
    /// operation has handed its state over and saved it; `finishDeferredLock()` then locks. The
    /// operation runs with its own copy of the key either way; deferring only lets its hand-over
    /// reach the record instead of being lost.
    func lockVault() {
        sessionEpoch += 1
        if activity?.usesVault == true, vault?.state == .unlocked {
            lockIsDeferred = true
            lockedContent.hide()
        } else {
            lockNow()
        }
        vaultState = presentedVaultState
        lockedItems = []
        damagedItemIDs = []
        lockedListingFailed = false
        ThumbnailCache.shared.purge(.allLocked)
        // Without animation, so nothing locked is still on screen when the app is suspended: the
        // reader, and the cards that ask before a lock is removed or damaged items are deleted,
        // which name or show a locked folder. The card offering the next locked book goes with
        // the reader (`forgetNextBook`).
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            bookAwaitingRemoveLock = nil
            itemAwaitingRemoveLock = nil
            itemAwaitingDeletion = nil
            showsDeleteDamagedConfirmation = false
            if openBook?.isLocked == true { reader = nil }
        }
        NotificationCenter.default.post(name: .vaultDidLock, object: nil)
        // The locked shelf's page shows nothing from here on (`LockedShelfView`). It is closed a
        // turn later, once the notification has closed its search: popped in the same update as
        // an open search, the page left Favorites showing a focused, empty search field. The
        // Library tab's locked folder pages (`LockedFolderView`) show nothing either, and are
        // popped the same turn later for the same reason.
        let shelf = lockedShelfInFavorites
        Task { @MainActor in
            guard vaultState != .unlocked else { return }
            withTransaction(transaction) {
                if shelf != nil, lockedShelfInFavorites == shelf { lockedShelfInFavorites = nil }
                if let index = libraryPath.firstIndex(where: { $0.lockedFolder != nil }) {
                    libraryPath.removeSubrange(index...)
                }
            }
        }
    }

    /// Writes what is remembered about locked books while the master key is still in memory, so
    /// a page turn not yet saved is kept, then drops the key.
    private func lockNow() {
        lockedContent.close()
        vault?.lock()
    }

    /// Locks the vault if a lock was deferred while an operation ran. Called only as the operation
    /// ends (`runLongOperation`), after its hand-over was saved, failed to save or was given up on:
    /// the lock happens either way.
    func finishDeferredLock() {
        guard lockIsDeferred else { return }
        lockIsDeferred = false
        lockNow()
        vaultState = presentedVaultState
        // The vault could still be read meanwhile, so a locked cover may have been decoded since.
        ThumbnailCache.shared.purge(.allLocked)
    }

    /// What the screens are told: locked while a lock is deferred, though the key is still in
    /// memory for the running operation's hand-over.
    private var presentedVaultState: VaultState {
        lockIsDeferred ? .locked : (vault?.state ?? .noPasscode)
    }

    func lockButtonTapped() {
        // The vault is about to lock; nothing may be unlocked into or locked meanwhile.
        guard !lockIsDeferred else { return }
        Task {
            guard let vault = await vaultForUserAction() else { return }
            switch vault.state {
            case .noPasscode:
                showsLockingHelp = true
            case .locked:
                // Unlocking only shows the locked books; a lock asked for earlier is dropped.
                pendingAction = nil
                await askToUnlock()
            case .unlocked:
                lockVault()
            }
        }
    }

    /// Opens the locked vault for whatever is pending. With biometric unlock on, the system's
    /// face or finger prompt shows alone first, and the passcode card appears only if it does
    /// not open the vault: with no message when the owner cancelled it, with the reason when
    /// it failed. If the app leaves the foreground meanwhile, nothing appears and the pending
    /// action is dropped. With biometric unlock off, the card shows straight away.
    private func askToUnlock() async {
        await refreshBiometricUnlock()
        guard isBiometricUnlockOn, biometry != nil else {
            passcodePrompt = .enter
            return
        }
        guard !isAskingForBiometricsFirst else { return }
        isAskingForBiometricsFirst = true
        defer { isAskingForBiometricsFirst = false }
        let epoch = sessionEpoch
        let result = await unlockWithBiometrics()
        if case .success = result { return }  // The pending action ran, as after a passcode.
        // The answer arrives a moment before the scene is active again, or as it goes to the
        // background when the owner left the app with the prompt up; only an app that came
        // back to the foreground in this session shows the card.
        guard await sceneSettlesActive(), epoch == sessionEpoch else {
            pendingAction = nil
            return
        }
        switch result {
        case .failed(let message):
            passcodeCardMessage = message
            passcodePrompt = .enter
        case .cancelled, .wrongPasscode, .tooManyAttempts:
            passcodePrompt = .enter
        case .success, .interrupted:
            pendingAction = nil
        }
    }

    /// Whether the app is active again within a second of the system prompt closing, rather
    /// than in or on its way to the background.
    private func sceneSettlesActive() async -> Bool {
        for _ in 0..<20 {
            switch UIApplication.shared.applicationState {
            case .active: return true
            case .background: return false
            default: try? await Task.sleep(for: .milliseconds(50))
            }
        }
        return UIApplication.shared.applicationState == .active
    }

    // MARK: Passcode

    func createPasscode(_ passcode: String) async -> PasscodeResult {
        await runPasscodeOperation { vault in try vault.setPasscode(passcode) }
    }

    func unlock(passcode: String) async -> PasscodeResult {
        await runPasscodeOperation { vault in try vault.unlock(passcode: passcode) }
    }

    /// Asks the system for the owner's face or finger and unlocks with the key it releases.
    func unlockWithBiometrics() async -> PasscodeResult {
        let result = await runPasscodeOperation(showsSystemPrompt: true) { vault in
            try vault.unlockWithBiometrics(
                reason: String(
                    localized: "Open your locked folders.",
                    comment: "Shown by the system's Face ID or Touch ID prompt, under the app's name: why Orihon asks."))
        }
        guard case .failed = result else { return result }
        if Biometry.enrolled() == nil, let vault {
            // The owner refused Orihon the use of Face ID, or removed every face and finger.
            // Settings hides the switch in that state, so the stored key is removed here.
            try? await perform { try vault.disableBiometricUnlock() }
            await refreshBiometricUnlock()
            return .failed(VaultMessages.biometricsNoLongerAvailable)
        }
        // A key that turned out not to belong, or that the system dropped, was removed.
        await refreshBiometricUnlock()
        return result
    }

    /// How long the vault makes the next passcode try wait; 0 when one can be made now.
    func unlockWaitSeconds() async -> Int {
        guard let vault else { return 0 }
        return (try? await perform { vault.secondsUntilUnlockAllowed }) ?? 0
    }

    func cancelPasscodePrompt() {
        passcodePrompt = nil
        if case .turnOnBiometricUnlock? = pendingAction {
            requestedBiometricUnlock = nil
        }
        pendingAction = nil
    }

    /// Runs a passcode or biometric operation and, on success, shows the unlocked vault.
    ///
    /// `showsSystemPrompt` marks an operation during which the system asks for a face or
    /// finger. That prompt only makes the scene inactive, which neither locks the vault (only
    /// the background does) nor ends the session, so the result is not "interrupted". The
    /// privacy cover holds off meanwhile; see `PrivacyCover`.
    private func runPasscodeOperation(
        showsSystemPrompt: Bool = false,
        _ operation: @escaping @Sendable (Vault) throws -> Void
    ) async -> PasscodeResult {
        let biometryName = biometry?.name
        // While a lock is deferred the vault is still open underneath: an unlock now must neither
        // show it as open with the session that is ending nor stop that lock. Nothing offers one
        // then; this holds even so.
        guard !lockIsDeferred else { return .interrupted }
        guard let vault else {
            return .failed(VaultMessages.passcodeFailure(VaultError.noPasscode, biometryName: biometryName))
        }
        let epoch = sessionEpoch
        // Nothing locked is on screen while the vault is locked, so the cover may wait.
        let holdsCover = showsSystemPrompt && vaultState != .unlocked
        if holdsCover { PrivacyCover.shared.systemPromptWillAppear() }
        var succeeded = false
        do {
            defer { if holdsCover { PrivacyCover.shared.systemPromptDidEnd(unlockedVault: succeeded) } }
            try await perform { try operation(vault) }
            succeeded = true
        } catch VaultError.wrongPasscode {
            return .wrongPasscode(waitSeconds: await unlockWaitSeconds())
        } catch VaultError.tooManyAttempts(let seconds) {
            return .tooManyAttempts(waitSeconds: seconds)
        } catch VaultError.biometricUnlockCancelled {
            return .cancelled
        } catch {
            return .failed(VaultMessages.passcodeFailure(error, biometryName: biometryName))
        }
        guard epoch == sessionEpoch else {
            // The app went to the background meanwhile; it must come back locked. A lock that is
            // deferred for a running operation locks when that operation is done.
            if !lockIsDeferred { vault.lock() }
            vaultState = presentedVaultState
            if passcodePrompt == .create { passcodePrompt = .enter }
            return .interrupted
        }
        passcodePrompt = nil
        if case .turnOnBiometricUnlock? = pendingAction {
            pendingAction = nil
            await applyBiometricUnlock(true, to: vault)
            // The passcode was asked for to change a setting, not to open the folders, so
            // they stay closed; the locked books never appear in the library behind Settings.
            lockVault()
            return .success
        }
        // A first passcode has just cleared any key an earlier install left.
        await refreshBiometricUnlock()
        // Sets the state once the items are listed, so the locked section never shows a
        // momentary "nothing is locked".
        await refreshItems()
        // A lock asked for before the passcode must not start in a session that has ended.
        guard epoch == sessionEpoch else { return .success }
        runPendingAction()
        return .success
    }

    // MARK: Biometric unlock

    /// Re-reads what the device has enrolled and whether the vault has biometric unlock on.
    func refreshBiometricUnlock() async {
        biometry = Biometry.enrolled()
        guard let vault else {
            isBiometricUnlockOn = false
            return
        }
        isBiometricUnlockOn = (try? await perform { vault.isBiometricUnlockEnabled }) ?? false
    }

    /// What the switch in Settings shows: the position just given while it is being applied,
    /// and the stored state otherwise, so a failed or cancelled change shows as not made.
    var biometricSwitchPosition: Bool {
        requestedBiometricUnlock ?? isBiometricUnlockOn
    }

    /// The switch in Settings. Turning it on stores the master key, which is in memory only
    /// while the vault is open, so a locked vault asks for the passcode first. Turning it off
    /// needs nothing.
    func setBiometricUnlock(_ isOn: Bool) {
        guard let vault, !lockIsDeferred, requestedBiometricUnlock == nil, isOn != isBiometricUnlockOn else { return }
        requestedBiometricUnlock = isOn
        biometricSwitchFailure = nil
        if isOn && vault.state == .locked {
            pendingAction = .turnOnBiometricUnlock
            passcodePrompt = .enter
            return
        }
        Task { await applyBiometricUnlock(isOn, to: vault) }
    }

    /// Turns biometric unlock on or off, then shows the state the vault now reports.
    private func applyBiometricUnlock(_ isOn: Bool, to vault: Vault) async {
        do {
            try await perform {
                if isOn { try vault.enableBiometricUnlock() } else { try vault.disableBiometricUnlock() }
            }
        } catch {
            biometricSwitchFailure = VaultMessages.biometricSwitchFailed(turningOn: isOn, biometryName: biometry?.name)
        }
        await refreshBiometricUnlock()
        requestedBiometricUnlock = nil
    }

    // MARK: Library actions

    /// Lock is offered on every library entry; the passcode is created or asked for first.
    func requestLock(of entry: LibraryEntry) {
        // Never the library itself (see `lock`): refused before a passcode is asked for.
        guard !lockIsDeferred, !BookID.relativePath(of: entry.url, in: documents).isEmpty else { return }
        Task {
            guard let vault = await vaultForUserAction() else { return }
            // A request made while the system asks for a face or finger must not replace the
            // one that prompt is for, or a match would lock a different folder than intended.
            guard !isAskingForBiometricsFirst else { return }
            pendingAction = .lock(entry)
            switch vault.state {
            case .noPasscode:
                passcodePrompt = .create
            case .locked:
                await askToUnlock()
            case .unlocked:
                runPendingAction()
            }
        }
    }

    private func runPendingAction() {
        guard let action = pendingAction else { return }
        pendingAction = nil
        switch action {
        case .lock(let entry):
            Task { await lock(entry) }
        case .turnOnBiometricUnlock:
            // Normally handled as the passcode succeeds; here the vault is already open.
            if let vault { Task { await applyBiometricUnlock(true, to: vault) } }
        }
    }

    func open(_ entry: LibraryEntry, title: String) {
        let documents = documents
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                Result { try ReaderBook.folder(at: entry.url, title: title, documents: documents) }
            }.value
            switch result {
            // A second tap while the first book was being listed must not swap the reader.
            case .success(let book) where openBook == nil:
                settingsStore.recordOpening(ofBookID: book.id)
                reader = OpenReader(book: book)
            case .success:
                break
            // A notice set while the reader is up closes it and shows nothing; the reader already
            // open is what the owner sees, so a failed second tap says nothing.
            case .failure where openBook == nil:
                notice = AppNotice.cannotOpen(title: title)
            case .failure:
                break
            }
        }
    }

    func open(_ book: LockedBook) {
        guard let vault, vaultState == .unlocked, openBook == nil else { return }
        // A locked ID: the store sends it to the vault's record, as it does the reader's saves.
        settingsStore.recordOpening(ofBookID: book.id)
        reader = OpenReader(book: book.readerBook(in: vault))
    }

    /// A book's saved place and reading direction, or `nil` if it has no entry. Views that read
    /// it are updated whenever the reader closes or a visible book is marked unread, and for a
    /// locked book whenever the record changes.
    func savedSettings(forBookID bookID: String) -> BookSettings? {
        _ = readingRevision
        if BookID.isLocked(bookID) { _ = lockedContent.revision }
        return settingsStore.savedSettings(forBookID: bookID)
    }

    // MARK: Mark as Unread

    /// Whether the book, visible or locked, has reading that Mark as Unread would clear: it was
    /// opened and not marked unread since.
    func hasReading(bookID: String) -> Bool {
        savedSettings(forBookID: bookID).map { !$0.isUnread } ?? false
    }

    /// Forgets where a book, visible or locked, was left and when it was opened, keeping its
    /// reading options; it then shows and opens as a book never opened. Every cell showing it
    /// redraws: a visible book's through `readingRevision`, which also has every listing re-read
    /// its reading dates, a locked book's through the record's revision, which the change bumps.
    /// A locked book's mark is kept only in the record; while the vault is locked nothing is
    /// changed.
    func markUnread(bookID: String) {
        guard settingsStore.markUnread(bookID: bookID) else { return }
        if !BookID.isLocked(bookID) { readingRevision += 1 }
    }

    /// How many visible books at or below the folder Mark All as Unread would change, for asking
    /// first. Reads every settings entry, so off the main thread.
    func openedBookCount(atOrBelow relativePath: String) async -> Int {
        await Task.detached(priority: .userInitiated) {
            BookSettingsStore().openedBookCount(atOrBelow: relativePath)
        }.value
    }

    /// Mark as Unread for every visible book at or below a shelf, its own pages included; a
    /// locked folder's books are marked one at a time. On the main actor, where every other
    /// settings write is made, so a book opened just after cannot have its new entry overwritten.
    func markAllUnread(atOrBelow relativePath: String) {
        if settingsStore.markUnread(atOrBelow: relativePath) > 0 { readingRevision += 1 }
    }

    // MARK: Vault plumbing

    /// Reloads the readable and damaged items; clears them when the vault is not unlocked, or is
    /// about to lock (`lockIsDeferred`). A failed listing keeps the previous lists and says so,
    /// rather than showing none. A listing that ends after the vault was told to lock is thrown
    /// away (`sessionEpoch`).
    func refreshItems() async {
        guard let vault, vault.state == .unlocked, !lockIsDeferred else {
            lockedItems = []
            damagedItemIDs = []
            lockedListingFailed = false
            vaultState = presentedVaultState
            return
        }
        let epoch = sessionEpoch
        let movesAtListing = lockedStateMoves
        let listing = try? await perform { (try vault.items(), try vault.damagedItemIDs()) }
        guard epoch == sessionEpoch else { return }
        if let listing {
            // Before the books show, so their places and favorites show with them.
            _ = await lockedContent.open(vault)
            guard epoch == sessionEpoch else { return }
            lockedItems = listing.0
            damagedItemIDs = listing.1
        }
        lockedListingFailed = listing == nil
        vaultState = vault.state
        if listing != nil {
            await reconcileLockedContent(listedAfterMove: movesAtListing, inSession: epoch)
        }
    }

    /// What the Favorites tab may know about locked books: nothing unless the vault is open
    /// and listed.
    var lockedBookListing: LockedBookListing {
        guard vaultState == .unlocked, !lockedListingFailed else { return .unavailable }
        return .listed(
            books: Set(lockedBooks.map(\.key)),
            itemsWithNoListedBook: Set(damagedItemIDs).union(lockedItemsWithoutBooks.map(\.id)))
    }

    /// Pops every shelf browsed into, on either tab, at or below a folder just locked, so no
    /// title of it stays on screen, one pushed while the lock ran included. The folder no longer
    /// exists to be resolved on disk, so paths are compared by spelling alone, as
    /// `EntryDetailsCache.purge` compares covers, against every spelling of Documents: the two
    /// tabs build their shelves' URLs differently (`/var` and `/private/var` on a device).
    func closeShelves(atOrBelow folderPath: String) {
        let isInside = { (entry: LibraryEntry) in
            BookID.relativePath(ofPath: entry.url.path, inDocumentsSpelled: DocumentsFolder.spellings)
                .map { BookID.isFolderBook(BookID.folder(relativePath: $0), atOrBelow: folderPath) } ?? false
        }
        // Locked folders' pages name no folder of the library.
        let isShelfInside = { (route: LibraryRoute) in
            if case .shelf(let entry) = route { isInside(entry) } else { false }
        }
        if let index = libraryPath.firstIndex(where: isShelfInside) { libraryPath.removeSubrange(index...) }
        if let index = favoritesPath.firstIndex(where: isInside) { favoritesPath.removeSubrange(index...) }
    }

    /// Starts showing a long operation; `progress` feeds it from the vault's worker thread.
    func beginActivity(_ message: String) -> @Sendable (VaultProgress) -> Void {
        let report = beginActivity(message, usesVault: true)
        return { report($0.completedFiles, $0.totalFiles) }
    }

    /// Starts showing a long operation, one of the vault's or not (`VaultActivity.usesVault`);
    /// the returned closure feeds it from the operation's worker thread.
    func beginActivity(
        _ message: String, usesVault: Bool, canCancel: Bool = false
    ) -> @Sendable (_ completedFiles: Int, _ totalFiles: Int) -> Void {
        activitySerial += 1
        let serial = activitySerial
        activity = VaultActivity(message: message, usesVault: usesVault, serial: serial, canCancel: canCancel)
        return { [weak self] completedFiles, totalFiles in
            Task { @MainActor in self?.record(completedFiles: completedFiles, totalFiles: totalFiles, ofActivity: serial) }
        }
    }

    func endActivity() {
        activity = nil
    }

    /// Marks the running operation as asked to stop, so its Cancel button is not pressed twice.
    func markActivityCancelling() {
        guard var updated = activity, updated.canCancel else { return }
        updated.isCancelling = true
        activity = updated
    }

    func noteLibraryChanged() {
        libraryRevision += 1
    }

    private func record(completedFiles: Int, totalFiles: Int, ofActivity serial: Int) {
        // Copied out and written back whole: reading `activity` while assigning through it
        // is an overlapping access, which Swift stops the app for. Progress hops here one report
        // at a time, so some of an operation's may arrive after the next has begun.
        guard var updated = activity, updated.serial == serial else { return }
        updated.totalFiles = totalFiles
        // Updates hop to the main actor one by one and may arrive out of order.
        updated.completedFiles = max(updated.completedFiles, completedFiles)
        activity = updated
    }

    /// Runs a synchronous vault call off the main actor. It holds a background-task assertion,
    /// so a call running when the app leaves the foreground can finish instead of being suspended
    /// halfway; a lock, a lock's removal or a deletion holds one for its whole run as well, up to
    /// the deferred lock (`runLongOperation`).
    func perform<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        let assertion = BackgroundAssertion(name: "Vault operation")
        defer { assertion.end() }
        return try await Task.detached(priority: .userInitiated) { try work() }.value
    }
}

/// A background-task assertion that is ended exactly once, by its owner or, when the time iOS
/// allows runs out, by expiry, which only ends it: the work it covered goes on once iOS lets the
/// app run again.
@MainActor
final class BackgroundAssertion {
    private var identifier = UIBackgroundTaskIdentifier.invalid

    init(name: String) {
        identifier = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}
