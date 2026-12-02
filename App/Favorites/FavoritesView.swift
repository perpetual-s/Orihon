import OrihonCore
import OrihonVault
import SwiftUI

/// The Favorites tab: favorites in the library's cells, by default in the order they were
/// added, with the same view, sort and search choices as the library.
///
/// While the vault is locked, a locked favorite leaves no trace here, not even a gap, a
/// different empty state or a search result; `FavoritesResolution` decides what is shown.
struct FavoritesView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = FavoritesModel()
    @State private var query = ""
    @State private var isSearchPresented = false
    @AppStorage(DisplayPreferenceKey.layout) private var layout = LibraryLayout.grid
    @AppStorage(DisplayPreferenceKey.favoritesOrder) private var order = LibraryOrder.favoritesDefault

    var body: some View {
        @Bindable var appModel = appModel
        ScrollView {
            content
        }
        .environment(\.libraryLayout, layout)
        .paperBackground()
        .navigationTitle("Favorites")
        .searchOnDemand(text: $query, isPresented: $isSearchPresented, prompt: "Search Favorites")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                SearchButton(text: query, isPresented: $isSearchPresented)
            }
            ToolbarItem(placement: .topBarTrailing) {
                DisplayOptionsMenu(layout: $layout, order: $order, keys: [.added, .name, .date, .lastRead])
            }
        }
        // A favorited locked shelf lists its books here; the vault locking closes it.
        .navigationDestination(item: $appModel.lockedShelfInFavorites) { key in
            LockedShelfView(key: key)
        }
        .refreshable { await model.refresh(appModel) }
        // Again whenever a favorite is added, removed or moved by a lock.
        .task(id: appModel.favorites.visible) { await model.refresh(appModel) }
        .onChange(of: appModel.libraryRevision) {
            Task { await model.refresh(appModel) }
        }
        .onChange(of: appModel.readingRevision) {
            Task { await model.reloadHistory() }
        }
        // Folders may have been removed in Finder while the app was away.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.refresh(appModel) } }
        }
    }

    @ViewBuilder
    private var content: some View {
        let favorites = FavoritesResolution.resolve(
            appModel.favorites.bookIDs,
            lockedBooks: appModel.lockedBookListing,
            folderExists: { model.folders[$0] != nil }
        ).shown
        let shown = ordered(favorites)
        if !model.hasScanned {
            ProgressView()
                .containerRelativeFrame([.horizontal, .vertical])
        } else if favorites.isEmpty {
            EmptyState(
                systemImage: "star",
                title: String(localized: "No favorites yet", comment: "Empty state of the Favorites tab."),
                message: FavoritesMessages.howToAdd
            )
            .containerRelativeFrame([.horizontal, .vertical])
        } else if shown.isEmpty {
            EmptyState(
                systemImage: "magnifyingglass", title: EmptyState.noResultsTitle,
                message: String(
                    localized: "No favorite matches “\(query)”.",
                    comment: "Empty state of a search in Favorites. The placeholder is what was typed."))
                .containerRelativeFrame([.horizontal, .vertical])
        } else {
            LibraryCollection {
                ForEach(shown) { favorite in
                    cell(for: favorite)
                }
            }
            .padding(16)
        }
    }

    @ViewBuilder
    private func cell(for favorite: ShownFavorite) -> some View {
        switch favorite.content {
        case .folder(let item):
            LibraryItemLink(item: item)
                .libraryItemMenu(item, history: model.history, offersLock: false)
        case .lockedBook(let book, let vault):
            LockedBookLink(book: book, vault: vault)
                .contextMenu {
                    FavoriteToggle(bookID: book.id)
                    MarkUnreadButton(bookID: book.id)
                }
        case .lockedShelf(let shelf, let vault):
            LockedShelfLink(shelf: shelf, vault: vault)
                .contextMenu { FavoriteToggle(bookID: shelf.id) }
        }
    }

    /// The favorites to show, each with what its cell needs, filtered by the search and put in
    /// the chosen order. `favorites` is in the order they were added.
    private func ordered(_ favorites: [Favorite]) -> [ShownFavorite] {
        let search = LibrarySearch(query)
        let locked = LockedLookup(books: appModel.lockedBooks, state: appModel.lockedContent.state, vault: appModel.vault)
        let resolved = favorites.compactMap { resolve($0, locked: locked) }.filter { search.matches($0.title) }
        let nameRanks = LibraryOrder.nameRanks(of: resolved.map(\.title))
        return order.sorted(Array(resolved.enumerated())) { indexed in
            LibrarySortKeys(
                nameRank: nameRanks[indexed.offset], addedRank: indexed.offset,
                date: indexed.element.date, lastRead: indexed.element.lastRead)
        }.map(\.element)
    }

    private func resolve(_ favorite: Favorite, locked: LockedLookup) -> ShownFavorite? {
        switch favorite {
        case .folder(let path):
            guard let item = model.folders[path] else { return nil }
            return ShownFavorite(
                id: item.bookID, content: .folder(item), title: item.title,
                date: item.modificationDate, lastRead: model.history.lastRead(atOrBelow: path))
        case .lockedBook(let key):
            guard let vault = locked.vault, let book = locked.booksByKey[key] else { return nil }
            return ShownFavorite(
                id: book.id, content: .lockedBook(book, vault), title: book.title,
                date: book.item.lockedAt, lastRead: locked.state.lastRead(key))
        case .lockedShelf(let key):
            guard let vault = locked.vault, let shelf = LockedShelf(key, among: locked.books) else { return nil }
            // A shelf counts its most recently opened book, as a visible shelf does.
            return ShownFavorite(
                id: shelf.id, content: .lockedShelf(shelf, vault), title: shelf.title,
                date: shelf.item.lockedAt, lastRead: shelf.books.compactMap { locked.state.lastRead($0.key) }.max())
        }
    }
}

/// What the owner is told about adding favorites, from the empty tab and from an export with
/// nothing to write.
enum FavoritesMessages {
    static var howToAdd: String {
        String(
            localized: "Touch and hold a book or shelf in the library and choose Add to Favorites.",
            comment: "Add to Favorites is the menu item of that name; use its translation. A shelf is a folder that holds books.")
    }
}

/// What resolving locked favorites needs, gathered once per redraw.
private struct LockedLookup {
    let books: [LockedBook]
    let booksByKey: [LockedBookKey: LockedBook]
    let state: LockedContentState
    let vault: Vault?

    init(books: [LockedBook], state: LockedContentState, vault: Vault?) {
        self.books = books
        booksByKey = Dictionary(books.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        self.state = state
        self.vault = vault
    }
}

/// A favorite ready to show and sort.
private struct ShownFavorite: Identifiable {
    enum Content {
        case folder(LibraryItem)
        case lockedBook(LockedBook, Vault)
        case lockedShelf(LockedShelf, Vault)
    }

    let id: String
    let content: Content
    let title: String
    let date: Date?
    let lastRead: Date?
}
