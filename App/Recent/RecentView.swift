import OrihonCore
import OrihonVault
import SwiftUI

/// The Recent tab: the books opened most recently, wherever they are in the library, newest
/// first and at most `RecentBooks.limit`, in the library's cells. It has no sort choice; grid or
/// list is the library's choice.
///
/// Locked books that were opened are merged in by date only while the vault is open, from its
/// listing and record, as Favorites shows locked favorites. While it is locked, or presents as
/// locked with its lock deferred, they leave no trace here, not even a gap, a different empty
/// state or a search result. Nothing of them is kept: they are worked out at each redraw from
/// what the vault shows now, which is nothing then.
struct RecentView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = RecentModel()
    @State private var query = ""
    @State private var isSearchPresented = false
    @AppStorage(DisplayPreferenceKey.layout) private var layout = LibraryLayout.grid

    var body: some View {
        ScrollView {
            content
        }
        .environment(\.libraryLayout, layout)
        .paperBackground()
        .navigationTitle(Text("Recently Read", comment: "Title of the Recent tab: the books read most recently, newest first."))
        .searchOnDemand(text: $query, isPresented: $isSearchPresented, prompt: "Search Recent")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                SearchButton(text: query, isPresented: $isSearchPresented)
            }
            ToolbarItem(placement: .topBarTrailing) {
                DisplayOptionsMenu(layout: $layout)
            }
        }
        .refreshable { await refresh() }
        .task { await refresh() }
        // The reader closed, or a book was marked unread.
        .onChange(of: appModel.readingRevision) {
            Task { await refresh() }
        }
        // Folders added, locked, or given back by a removed lock.
        .onChange(of: appModel.libraryRevision) {
            Task { await refresh() }
        }
        // Folders may have been removed in Finder while the app was away.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refresh() } }
        }
    }

    private func refresh() async {
        await model.refresh(documents: appModel.documents)
    }

    @ViewBuilder
    private var content: some View {
        let listed = listedBooks()
        let search = LibrarySearch(query)
        let shown = listed.filter { search.matches($0.title) }
        if !model.hasScanned {
            ProgressView()
                .containerRelativeFrame([.horizontal, .vertical])
        } else if listed.isEmpty {
            EmptyState(
                systemImage: "clock",
                title: String(localized: "Nothing read yet", comment: "Empty state of the Recent tab."),
                message: String(localized: "Books you open appear here.", comment: "Empty state of the Recent tab."))
                .containerRelativeFrame([.horizontal, .vertical])
        } else if shown.isEmpty {
            EmptyState(
                systemImage: "magnifyingglass", title: EmptyState.noResultsTitle,
                message: String(
                    localized: "No book here matches “\(query)”.",
                    comment: "Empty state of a search in the Recent tab. The placeholder is what was typed."))
                .containerRelativeFrame([.horizontal, .vertical])
        } else {
            LibraryCollection {
                ForEach(shown) { book in
                    cell(for: book)
                }
            }
            .padding(16)
        }
    }

    @ViewBuilder
    private func cell(for book: ListedBook) -> some View {
        switch book.content {
        case .visible(let item):
            LibraryItemLink(item: item)
                // Books only: the dates are for a shelf's menu, and no shelf is listed here.
                .libraryItemMenu(item, history: ReadingHistory())
        case .locked(let locked, let vault):
            LockedBookLink(book: locked, vault: vault)
                .contextMenu {
                    FavoriteToggle(bookID: locked.id)
                    MarkUnreadButton(bookID: locked.id)
                }
        }
    }

    /// Every book the tab lists, newest first: the visible ones found on disk and, only while the
    /// vault is open and listed, the locked ones that were opened.
    private func listedBooks() -> [ListedBook] {
        let visible = model.books
        var dates = Dictionary(visible.map { ($0.item.bookID, $0.lastOpened) }, uniquingKeysWith: { first, _ in first })
        let itemsByID = Dictionary(visible.map { ($0.item.bookID, $0.item) }, uniquingKeysWith: { first, _ in first })
        var lockedByID: [String: LockedBook] = [:]
        let vault = appModel.vault
        if case .listed = appModel.lockedBookListing, vault != nil {
            let lockedDates = RecentBooks.lockedDates(of: appModel.lockedBooks.map(\.key), in: appModel.lockedContent.state)
            lockedByID = Dictionary(
                appModel.lockedBooks.filter { lockedDates[$0.id] != nil }.map { ($0.id, $0) },
                uniquingKeysWith: { first, _ in first })
            dates.merge(lockedDates) { first, _ in first }
        }
        return RecentBooks.mostRecent(dates).compactMap { id in
            if let item = itemsByID[id] {
                return ListedBook(id: id, content: .visible(item), title: item.title)
            }
            if let book = lockedByID[id], let vault {
                return ListedBook(id: id, content: .locked(book, vault), title: book.title)
            }
            return nil
        }
    }
}

/// A book ready to show: its cell's content and the title search matches.
private struct ListedBook: Identifiable {
    enum Content {
        case visible(LibraryItem)
        case locked(LockedBook, Vault)
    }

    let id: String
    let content: Content
    let title: String
}
