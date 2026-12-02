import OrihonCore
import OrihonVault
import SwiftUI

/// A favorited locked shelf in Favorites. Tapping it lists its books on the Favorites tab's stack.
struct LockedShelfLink: View {
    let shelf: LockedShelf
    let vault: Vault

    @Environment(AppModel.self) private var appModel

    var body: some View {
        Button {
            appModel.lockedShelfInFavorites = shelf.key
        } label: {
            LibraryCell(
                title: shelf.title,
                kind: .shelf(itemCount: shelf.books.count),
                cover: shelf.cover(in: vault),
                coversBehind: shelf.coversBehind(in: vault),
                isFavorite: appModel.favorites.contains(shelf.id),
                isLocked: true
            )
        }
    }
}

/// The books of a favorited locked shelf, listed as any shelf is: as a grid or a list, sorted and
/// searchable. Reachable only from Favorites while the vault is open; locking the vault closes it
/// (`AppModel.lockVault()`) and clears its search, so neither its title nor a query outlives the
/// lock.
struct LockedShelfView: View {
    let key: LockedBookKey

    @Environment(AppModel.self) private var appModel
    @State private var query = ""
    @State private var isSearchPresented = false
    @AppStorage(DisplayPreferenceKey.layout) private var layout = LibraryLayout.grid
    @AppStorage(DisplayPreferenceKey.libraryOrder) private var order = LibraryOrder.libraryDefault

    var body: some View {
        // Nothing once the vault locks or the shelf's lock is removed, before the view is popped.
        let shelf = appModel.vaultState == .unlocked ? LockedShelf(key, among: appModel.lockedBooks) : nil
        let state = appModel.lockedContent.state
        let books = shelf.map { LockedBook.ordered($0.books, by: order, matching: query, lastRead: state.lastRead) } ?? []
        ScrollView {
            if let vault = appModel.vault, !books.isEmpty {
                LibraryCollection {
                    ForEach(books) { book in
                        LockedBookLink(book: book, vault: vault)
                            .contextMenu {
                                FavoriteToggle(bookID: book.id)
                                MarkUnreadButton(bookID: book.id)
                            }
                    }
                }
                .padding(16)
            } else if shelf != nil {
                EmptyState.noResults(matching: query)
                    .containerRelativeFrame([.horizontal, .vertical])
            }
        }
        .environment(\.libraryLayout, layout)
        .paperBackground()
        .navigationTitle(shelf?.title ?? "")
        .searchOnDemand(text: $query, isPresented: $isSearchPresented, prompt: "Search")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                SearchButton(text: query, isPresented: $isSearchPresented)
            }
            ToolbarItem(placement: .topBarTrailing) {
                DisplayOptionsMenu(layout: $layout, order: $order, keys: [.name, .date, .lastRead])
            }
        }
    }
}
