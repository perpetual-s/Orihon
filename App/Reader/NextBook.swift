import Foundation
import OrihonCore
import OrihonVault

/// The book the reader offers to go on to at the end of the open one (`NextBookRule`), with what
/// the card asking shows of it.
struct NextBookOffer: Identifiable {
    enum Source {
        case folder(LibraryEntry)
        /// Held in memory only, while the vault is open, as every locked book is. `session` is the
        /// vault session it was found in (`AppModel.sessionEpoch`): a locked book found before the
        /// vault locked is never offered or opened after it.
        case locked(LockedBook, Vault, session: Int)
    }

    /// The book's ID, under which its saved place is read.
    let id: String
    /// The book's own folder name, without the shelves above it: the card is asked inside them.
    let name: String
    let cover: CoverImage?
    let pageCount: Int
    /// Its saved settings when it was found, `nil` if never opened: the card shows where it opens
    /// from them, and keeps showing that while it closes, after Open has recorded the opening.
    let settings: BookSettings?
    let source: Source

    var isLocked: Bool {
        if case .locked = source { true } else { false }
    }

    init(folder entry: LibraryEntry, id: String, pageCount: Int, settings: BookSettings?) {
        self.id = id
        name = entry.name
        cover = entry.coverURL.map(CoverImage.file)
        self.pageCount = pageCount
        self.settings = settings
        source = .folder(entry)
    }

    init(locked book: LockedBook, in vault: Vault, settings: BookSettings?, session: Int) {
        id = book.id
        name = PathNames.of(book.book.relativeDirectory).last { !$0.isEmpty } ?? book.item.title
        cover = book.cover(in: vault)
        pageCount = book.book.pages.count
        self.settings = settings
        source = .locked(book, vault, session: session)
    }
}

/// A search for the book that follows the open one, which a forward turn on the last screen
/// waits for if it has not ended yet.
struct NextBookSearch {
    let bookID: String
    /// The vault session it was made in, which matters only for a locked book.
    let session: Int
    let result: Task<NextBookOffer?, Never>
}

/// Going on to the next book at the end of the open one (docs/design.md, "Continuing to the next
/// book"): looked up while the reader shows the last screen, asked on a card when a forward turn
/// is asked there, and opened in place of the open book, inside the same reader.
extension AppModel {
    /// The reader shows its book's last screen: looks up the book that follows, so the card can be
    /// shown at once when it is asked for. Each arrival at the last screen looks again, so a
    /// volume copied in from Finder meanwhile is found.
    func readerShowsLastScreen(ofBookID bookID: String) {
        guard let book = openBook, book.id == bookID else { return }
        let session = sessionEpoch
        nextBookSearch = NextBookSearch(
            bookID: bookID, session: session, result: Task { await self.lookUpNextBook(after: book, session: session) })
    }

    /// A forward turn was asked on the last screen: offers the book that follows on a card, once
    /// it is found; nothing happens when there is none.
    func readerAskedPastLastScreen(ofBookID bookID: String) {
        guard nextBookOffer == nil, openBook?.id == bookID else { return }
        if !(nextBookSearch.map(isCurrent) ?? false) { readerShowsLastScreen(ofBookID: bookID) }
        guard let search = nextBookSearch else { return }
        Task {
            guard let offer = await search.result.value, nextBookOffer == nil, isCurrent(search) else { return }
            nextBookOffer = offer
        }
    }

    /// Opens the offered book in the reader in place of the open one, inside the same cover. Its
    /// opening is recorded as any opening is, and it starts at its saved place; the open book's
    /// place was saved when its last screen settled.
    func openNextBook(_ offer: NextBookOffer) {
        guard let current = openBook else { return }
        switch offer.source {
        case .locked(let book, let vault, let session):
            guard current.isLocked, session == sessionEpoch, isLockedContentShown, vault === self.vault,
                  lockedBooks.contains(where: { $0.key == book.key }) else { return }
            settingsStore.recordOpening(ofBookID: book.id)
            reader?.book = book.readerBook(in: vault)
        case .folder(let entry):
            guard !current.isLocked else { return }
            let documents = documents
            Task {
                let result = await Task.detached(priority: .userInitiated) {
                    Result { try ReaderBook.folder(at: entry.url, title: entry.name, documents: documents) }
                }.value
                // The reader may have closed meanwhile.
                guard openBook?.id == current.id else { return }
                switch result {
                case .success(let book):
                    settingsStore.recordOpening(ofBookID: book.id)
                    reader?.book = book
                case .failure:
                    // The next forward turn looks again rather than offering the same folder.
                    nextBookSearch = nil
                    nextBookFailure = AppNotice.cannotOpen(title: entry.name)
                }
            }
        }
    }

    /// Drops the search, the card and any failure to open; called whenever the reader closes or
    /// changes book.
    func forgetNextBook() {
        nextBookSearch = nil
        nextBookOffer = nil
        nextBookFailure = nil
    }

    /// A visible book continues to a visible one found on disk; a locked one to a locked one the
    /// vault lists now, only while it is open.
    private func lookUpNextBook(after book: ReaderBook, session: Int) async -> NextBookOffer? {
        if book.isLocked {
            guard isLockedContentShown, let vault, let key = BookID.lockedKey(of: book.id),
                  let nextKey = NextBookRule.lockedBook(after: key, among: lockedBooks.map(\.key)),
                  let next = lockedBooks.first(where: { $0.key == nextKey }) else { return nil }
            return NextBookOffer(locked: next, in: vault, settings: settingsStore.savedSettings(forBookID: next.id), session: session)
        }
        guard let path = BookID.folderPath(of: book.id) else { return nil }
        let documents = documents
        let found = await Task.detached(priority: .userInitiated) { () -> (entry: LibraryEntry, id: String, pageCount: Int)? in
            guard let entry = LibraryScanner().nextBook(afterBookAt: path, in: documents),
                  case .book(let pageCount) = entry.kind else { return nil }
            return (entry, BookID.folder(relativePath: BookID.relativePath(of: entry.url, in: documents)), pageCount)
        }.value
        guard let found else { return nil }
        return NextBookOffer(
            folder: found.entry, id: found.id, pageCount: found.pageCount,
            settings: settingsStore.savedSettings(forBookID: found.id))
    }

    /// Whether a search's result may still be offered: the reader shows the book it was made for
    /// and, for a locked book, the vault is open, not about to lock, and has not locked since. A
    /// visible book's search outlives the vault locking as the app leaves the foreground.
    private func isCurrent(_ search: NextBookSearch) -> Bool {
        guard openBook?.id == search.bookID else { return false }
        return !BookID.isLocked(search.bookID) || (search.session == sessionEpoch && isLockedContentShown)
    }

    /// Locked content may be shown: the vault is open and does not present as locked.
    private var isLockedContentShown: Bool {
        vaultState == .unlocked && !lockIsDeferred
    }
}
