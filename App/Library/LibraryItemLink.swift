import OrihonCore
import SwiftUI

/// A visible book or shelf in a list, the same in the library, Favorites and Recent: a book opens
/// in the reader, a shelf is browsed on the current tab's stack.
///
/// The item comes from its parent's listing; what it holds is read here, once it has been on
/// screen a moment, and kept in `EntryDetailsCache`. Until then it shows a blank cover. It is the
/// same button before and after, so filling in changes only what the cell draws; a tap before
/// then reads the folder first. An item that carries its entry (`knownEntry`) shows it at once
/// and is never read here.
///
/// While its listing is selecting, a tap selects the item or lets it go instead (`selection`).
struct LibraryItemLink: View {
    let item: LibraryItem
    /// While the listing is selecting, whether the item is selected; a tap then toggles it and
    /// opens nothing. `nil` otherwise.
    var selection: Binding<Bool>?

    @Environment(AppModel.self) private var appModel
    @Environment(\.openShelf) private var openShelf

    var body: some View {
        let details = EntryDetailsCache.shared.details(for: item)
        let entry = item.knownEntry ?? details.entry
        Button {
            if let selection {
                selection.wrappedValue.toggle()
                return
            }
            Task {
                guard let entry = await EntryDetailsCache.shared.entry(for: item) else { return }
                switch entry.kind {
                case .book: appModel.open(entry, title: item.title)
                case .shelf: openShelf(entry)
                }
            }
        } label: {
            cell(entry: entry, isUnavailable: details.isUnavailable)
        }
        .accessibilityAddTraits(selection?.wrappedValue == true ? .isSelected : [])
        .task(id: ReadRequest(bookID: item.bookID, needsReading: details.needsReading)) {
            await EntryDetailsCache.shared.readWhenSettled(item)
        }
    }

    private func cell(entry: LibraryEntry?, isUnavailable: Bool) -> some View {
        LibraryCell(
            item: item,
            entry: entry,
            isUnavailable: isUnavailable,
            settings: entry?.isBook == true ? appModel.savedSettings(forBookID: item.bookID) : nil,
            isFavorite: appModel.favorites.contains(item.bookID),
            selection: selection.map { $0.wrappedValue ? .selected : .unselected }
        )
    }
}

/// Reads again whenever the item's details are marked for reading.
private struct ReadRequest: Equatable {
    let bookID: String
    let needsReading: Bool
}

private extension LibraryEntry {
    var isBook: Bool {
        if case .book = kind { true } else { false }
    }
}

extension View {
    /// The long-press menu of a visible book or shelf (`LibraryItemMenu`) on this cell. `history`
    /// is the listing's reading dates; `offersLock` is false only in Favorites, which has never
    /// offered Lock. `isEnabled` is false while the listing is selecting, whose bar holds what
    /// can be done then.
    func libraryItemMenu(_ item: LibraryItem, history: ReadingHistory, offersLock: Bool = true, isEnabled: Bool = true) -> some View {
        modifier(LibraryItemMenu(item: item, history: history, offersLock: offersLock, isEnabled: isEnabled))
    }
}

/// The long-press menu of a visible book or shelf: favorite, lock, Mark as Unread, then Move… and
/// Delete…, with the cards Mark All as Unread and Delete ask on, which show the item's cover, and
/// the picker Move chooses a destination in.
///
/// The listed folder's own pages are that folder itself, with the folder's ID; locking them
/// would lock everything on screen, and a favorite of them would be the folder's, so both are
/// done one level up, as are moving and deleting them. Marked unread, they are a book like any
/// other.
private struct LibraryItemMenu: ViewModifier {
    let item: LibraryItem
    /// Tells without reading any settings whether anything at or below a shelf was opened.
    let history: ReadingHistory
    let offersLock: Bool
    let isEnabled: Bool

    @Environment(AppModel.self) private var appModel
    /// Set while Mark All as Unread asks first.
    @State private var markAllRequest: MarkAllRequest?
    /// Set while the destination of Move is chosen, and while Delete asks first.
    @State private var moveRequest: FolderRequest?
    @State private var deleteRequest: FolderRequest?

    /// How many books Mark All as Unread would change, counted when it was chosen.
    private struct MarkAllRequest: Identifiable {
        let bookCount: Int
        var id: Int { bookCount }
    }

    func body(content: Content) -> some View {
        content
            .contextMenu { menu }
            .confirmationCard(item: $markAllRequest) { request in
                Self.confirmation(bookCount: request.bookCount, shelfTitle: item.title)
            } onConfirm: { _ in
                appModel.markAllUnread(atOrBelow: item.relativePath)
            } artwork: { _ in
                BookCover(
                    style: .shelf, cover: shownEntry?.coverURL.map(CoverImage.file),
                    coversBehind: shownEntry?.coversBehind.map(CoverImage.file) ?? []
                ).cardArtwork()
            }
            .moveFoldersSheet($moveRequest)
            .deleteFoldersCard($deleteRequest)
    }

    /// What the folder holds, once its cell has read it.
    private var shownEntry: LibraryEntry? {
        item.knownEntry ?? EntryDetailsCache.shared.details(for: item).entry
    }

    @ViewBuilder
    private var menu: some View {
        if isEnabled {
            itemActions
            if !item.isOwnPages && !item.isLibraryItself {
                Section {
                    Button("Move…", systemImage: "folder") {
                        moveRequest = FolderRequest(items: [item])
                    }
                    // Last, and asked about on a card first.
                    Button("Delete…", systemImage: "trash", role: .destructive) {
                        deleteRequest = FolderRequest(items: [item])
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var itemActions: some View {
        let details = EntryDetailsCache.shared.details(for: item)
        if !item.isOwnPages {
            FavoriteToggle(bookID: item.bookID)
            // A folder that cannot be read cannot be locked either, and the library itself is
            // never locked whole.
            if offersLock && !details.isUnavailable && !item.isLibraryItself {
                lockButton
            }
        }
        // Nothing until the folder has been read: a book and a shelf are marked differently.
        switch shownEntry?.kind {
        case .book?:
            MarkUnreadButton(bookID: item.bookID)
        case .shelf? where history.lastRead(atOrBelow: item.relativePath) != nil:
            Button(
                String(localized: "Mark All as Unread", comment: "Menu item of a folder: forgets where every book read in it was left."),
                systemImage: "bookmark.slash"
            ) {
                Task {
                    let count = await appModel.openedBookCount(atOrBelow: item.relativePath)
                    if count > 0 { markAllRequest = MarkAllRequest(bookCount: count) }
                }
            }
        case .shelf?, nil:
            EmptyView()
        }
    }

    private var lockButton: some View {
        Button(
            String(localized: "Lock", comment: "Menu item: encrypts the folder and hides it from Files, Finder and search (a verb)."),
            systemImage: "lock"
        ) {
            Task {
                // Read now if the item has not been yet; locking needs only its folder.
                if let entry = await EntryDetailsCache.shared.entry(for: item) {
                    appModel.requestLock(of: entry)
                }
            }
        }
    }

    private static func confirmation(bookCount: Int, shelfTitle: String) -> Confirmation {
        Confirmation(
            title: String(
                localized: "Mark \(bookCount) Books as Unread?",
                comment: "Confirmation card title. The placeholder is how many books in the folder were read, 1 or more."),
            message: bookCount == 1
                ? String(
                    localized: "The book read in “\(shelfTitle)” starts again from its first page. Its reading direction and layout are kept.",
                    comment: "Confirmation card message, for one book. The placeholder is the folder's name.")
                : String(
                    localized: "The books read in “\(shelfTitle)” start again from their first page. Their reading direction and layout are kept.",
                    comment: "Confirmation card message, for several books. The placeholder is the folder's name."),
            confirmTitle: MarkUnreadButton.title)
    }
}

/// Mark as Unread for one book, visible or locked, shown only while it has reading to clear.
/// It asks nothing: only where the book was left and when it was opened are forgotten.
struct MarkUnreadButton: View {
    let bookID: String

    @Environment(AppModel.self) private var appModel

    var body: some View {
        if appModel.hasReading(bookID: bookID) {
            Button(Self.title, systemImage: "bookmark.slash") {
                appModel.markUnread(bookID: bookID)
            }
        }
    }

    /// The menu item's words, also the confirming button of Mark All as Unread's card.
    static var title: String {
        String(localized: "Mark as Unread", comment: "Menu item and button: forgets where a book was left, so it starts again from page 1.")
    }
}

/// The menu item that adds a book or shelf to Favorites, or removes it.
struct FavoriteToggle: View {
    let bookID: String

    @Environment(AppModel.self) private var appModel

    var body: some View {
        if appModel.favorites.contains(bookID) {
            Button("Remove from Favorites", systemImage: "star.slash") {
                appModel.favorites.toggle(bookID)
            }
        } else {
            Button("Add to Favorites", systemImage: "star") {
                appModel.favorites.toggle(bookID)
            }
        }
    }
}
