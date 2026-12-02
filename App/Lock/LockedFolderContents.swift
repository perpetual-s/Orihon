import OrihonCore
import OrihonVault
import SwiftUI

/// What is selected in a listing of locked books and folders: books by where they are in the
/// vault, folders by path. Both name locked things, so it is kept in the listing's view state only,
/// and let go when the listing leaves the screen, the vault locks or a move starts.
struct LockedSelection {
    var books: Set<LockedBookKey> = []
    var folders: Set<String> = []

    func contains(_ entry: LockedListingEntry) -> Bool {
        switch entry {
        case .folder(let path, _): folders.contains(path)
        case .book(let book, _): books.contains(book.key)
        }
    }

    mutating func set(_ entry: LockedListingEntry, selected: Bool) {
        switch entry {
        case .folder(let path, _):
            if selected { folders.insert(path) } else { folders.remove(path) }
        case .book(let book, _):
            if selected { books.insert(book.key) } else { books.remove(book.key) }
        }
    }

    /// What of `entries` is selected, in their order: what the bar counts and a move takes. What is
    /// selected but no longer listed is left out.
    func selected(in entries: [LockedListingEntry]) -> [LockedListingEntry] {
        entries.filter(contains)
    }
}

/// Locked books and folders the owner asked to move: one from its long-press menu, or those
/// selected in a listing. Never a folder's own pages, which go with their folder.
struct LockedMoveRequest: Identifiable {
    let id = UUID()
    let books: [LockedBookPlace]
    let folders: [String]
    /// What the picker says is being moved: a locked name, shown only in the picker, which the
    /// vault locking takes down.
    let subtitle: String

    init(entries: [LockedListingEntry]) {
        books = entries.compactMap { if case .book(let book, _) = $0 { book } else { nil } }
        folders = entries.compactMap { if case .folder(let path, _) = $0 { path } else { nil } }
        subtitle = entries.count == 1
            ? FolderMessages.moving([entries[0].title])
            : String(
                localized: "Moving \(entries.count) Items",
                comment: "Subtitle of the sheet that picks where to move locked books and folders. The placeholder is a count, 2 or more.")
    }
}

/// Locked books and folders the owner asked to delete: one from its long-press menu, or those
/// selected in a listing. A folder stands for every book in it and below it.
struct LockedDeleteRequest: Identifiable {
    let id = UUID()
    let books: [LockedBookKey]
    let folders: [String]
    /// What the card names, in the listing's order: locked names, shown only on the card, which
    /// the vault locking takes down.
    let titles: [String]

    init(entries: [LockedListingEntry]) {
        books = entries.compactMap { if case .book(let book, _) = $0 { book.key } else { nil } }
        folders = entries.compactMap { if case .folder(let path, _) = $0 { path } else { nil } }
        titles = entries.map(\.title)
    }
}

extension LockedListingEntry {
    /// Tells entries apart in a listing, in memory only.
    enum Identity: Hashable {
        case folder(String)
        case book(LockedBookKey)
    }

    var identity: Identity {
        switch self {
        case .folder(let path, _): .folder(path)
        case .book(let book, _): .book(book.key)
        }
    }

    /// A folder's own pages, which are the folder: moved with it, one level up, and never on
    /// their own from inside it.
    func isOwnPages(of folder: String) -> Bool {
        // Wherever it is listed: a search shows the own pages of folders further down, which
        // move with their folder just the same.
        if case .book(let book, _) = self { book.isOwnPages } else { false }
    }
}

/// The folders and books of one locked folder, or a search's results there, as a grid or a list:
/// what the Locked section shows at the top of the library and a locked folder's page shows
/// further down. A folder opens its page on the Library tab's stack; a book opens in the reader.
///
/// While the listing is selecting (`selection`), taps select instead, the long-press menus are off,
/// and the folder's own pages are dimmed and take no touch, as they move only with their folder.
/// `trailing` follows in the same grid: the Locked section's folders that hold no book.
struct LockedFolderContents<Trailing: View>: View {
    /// The folder listed, `""` for the top.
    let folder: String
    let entries: [LockedListingEntry]
    let vault: Vault
    let selection: Binding<LockedSelection>?
    /// Move… in a long-press menu.
    let move: (LockedMoveRequest) -> Void
    /// Delete… in a long-press menu.
    let delete: (LockedDeleteRequest) -> Void
    @ViewBuilder let trailing: Trailing

    var body: some View {
        LibraryCollection {
            ForEach(entries, id: \.identity) { entry in
                cell(entry)
                    .modifier(Unselectable(isOn: selection != nil && entry.isOwnPages(of: folder)))
            }
            trailing
        }
    }

    @ViewBuilder
    private func cell(_ entry: LockedListingEntry) -> some View {
        let selected = selectionBinding(for: entry)
        switch entry {
        case .folder(let path, let name):
            LockedFolderCell(
                path: path, name: name, vault: vault, selection: selected,
                move: { move(LockedMoveRequest(entries: [entry])) },
                delete: { delete(LockedDeleteRequest(entries: [entry])) })
        case .book(let place, let title):
            LockedBookCell(
                key: place.key, title: title, vault: vault, selection: selected,
                move: entry.isOwnPages(of: folder) ? nil : { move(LockedMoveRequest(entries: [entry])) },
                // A card for the folder's own pages would name the folder and delete less than
                // it: the folder is deleted from its own menu, one level up.
                delete: entry.isOwnPages(of: folder) ? nil : { delete(LockedDeleteRequest(entries: [entry])) },
                isMenuEnabled: selection == nil)
        }
    }

    private func selectionBinding(for entry: LockedListingEntry) -> Binding<Bool>? {
        guard let selection, !entry.isOwnPages(of: folder) else { return nil }
        return Binding(
            get: { selection.wrappedValue.contains(entry) },
            set: { selection.wrappedValue.set(entry, selected: $0) })
    }
}

/// A folder of the locked books' arrangement: drawn as a shelf with the lock mark, its cover the
/// first book at or below it and a few more behind, counting what lies directly in it. A tap opens
/// its page; its long-press menu has Move… and then, for a folder with no book anywhere inside,
/// Remove Folder, which asks nothing since no book goes with it, and for any other Delete…, which
/// asks on a card, since every book in it goes. No Remove Lock and no favorite: such a folder can
/// hold books of several locked folders, and is not a folder of the vault.
private struct LockedFolderCell: View {
    let path: String
    let name: String
    let vault: Vault
    let selection: Binding<Bool>?
    let move: () -> Void
    let delete: () -> Void

    @Environment(AppModel.self) private var appModel

    var body: some View {
        let arrangement = appModel.lockedArrangement
        let covers = arrangement.coverBooks(of: path, limit: 1 + LibraryScanner.coversBehindLimit)
            .compactMap { appModel.lockedBooksByKey[$0.key]?.cover(in: vault) }
        Button {
            if let selection {
                selection.wrappedValue.toggle()
            } else {
                appModel.openLockedFolder(path)
            }
        } label: {
            LibraryCell(
                title: name, kind: .shelf(itemCount: arrangement.itemCount(in: path)),
                cover: covers.first, coversBehind: Array(covers.dropFirst()), isLocked: true,
                selection: selection.map { $0.wrappedValue ? .selected : .unselected })
        }
        .accessibilityAddTraits(selection?.wrappedValue == true ? .isSelected : [])
        .contextMenu {
            if selection == nil {
                Button("Move…", systemImage: "folder", action: move)
                if arrangement.bookCount(atOrBelow: path) == 0 {
                    Button(
                        String(localized: "Remove Folder", comment: "Menu item of an empty folder among the locked books: removes the folder, which holds no book."),
                        systemImage: "folder.badge.minus", role: .destructive
                    ) {
                        appModel.removeLockedFolder(at: path)
                    }
                } else {
                    Button("Delete…", systemImage: "trash", role: .destructive, action: delete)
                }
            }
        }
    }
}

/// A locked book in a listing of the folder it lies in, by `title`, with its long-press menu:
/// favorite, Mark as Unread and Remove Lock as it always had, then Move… (`move`, `nil` for a
/// folder's own pages, which move with the folder) and Delete… (`delete`, `nil` for those pages
/// too), which deletes this book alone and leaves the lock on the rest of its locked folder.
private struct LockedBookCell: View {
    let key: LockedBookKey
    let title: String
    let vault: Vault
    let selection: Binding<Bool>?
    let move: (() -> Void)?
    let delete: (() -> Void)?
    let isMenuEnabled: Bool

    @Environment(AppModel.self) private var appModel

    var body: some View {
        if let book = appModel.lockedBooksByKey[key] {
            LockedBookLink(book: book, vault: vault, title: title, selection: selection)
                .contextMenu {
                    if isMenuEnabled {
                        FavoriteToggle(bookID: book.id)
                        MarkUnreadButton(bookID: book.id)
                        Button("Remove Lock", systemImage: "lock.open") {
                            appModel.requestRemoveLock(of: book)
                        }
                        if move != nil || delete != nil {
                            Section {
                                if let move {
                                    Button("Move…", systemImage: "folder", action: move)
                                }
                                if let delete {
                                    Button("Delete…", systemImage: "trash", role: .destructive, action: delete)
                                }
                            }
                        }
                    }
                }
        }
    }
}

extension View {
    /// The card that asks before removing the lock of a locked book whose locked folder holds other
    /// books too (`AppModel.bookAwaitingRemoveLock`), since all of them come back. Presented from
    /// one place, the Library tab's stack: the Locked section and a locked folder's page can show
    /// the same book at once, one under the other, and a card on each cell would be asked for twice.
    func removeLockOfLockedBookCard() -> some View {
        modifier(RemoveLockOfLockedBookCard())
    }
}

private struct RemoveLockOfLockedBookCard: ViewModifier {
    @Environment(AppModel.self) private var appModel

    func body(content: Content) -> some View {
        @Bindable var appModel = appModel
        content.confirmationCard(item: $appModel.bookAwaitingRemoveLock) { book in
            Confirmation(
                title: Confirmation.removeLockTitle,
                message: String(
                    localized: "The whole folder “\(book.item.title)” moves back to the library unlocked, with all \(book.itemBookCount) books in it.",
                    comment: "Confirmation card message. The first placeholder is the locked folder's name, the second how many books it holds (2 or more)."),
                confirmTitle: Confirmation.removeLockConfirmTitle)
        } onConfirm: { book in
            Task { await appModel.removeLock(book.item) }
        } artwork: { book in
            if let vault = appModel.vault {
                BookCover(
                    style: .shelf, cover: book.cover(in: vault), coversBehind: otherCovers(inItemOf: book, in: vault),
                    isLocked: true
                ).cardArtwork()
            }
        }
    }

    /// The covers of a few other books in the folder `book` was locked with.
    private func otherCovers(inItemOf book: LockedBook, in vault: Vault) -> [CoverImage] {
        appModel.lockedBooks.lazy
            .filter { $0.item.id == book.item.id && $0.key != book.key }
            .prefix(LibraryScanner.coversBehindLimit)
            .compactMap { $0.cover(in: vault) }
    }
}
