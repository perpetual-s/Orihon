import OrihonCore
import SwiftUI

/// The page of a folder of the locked books' arrangement, on the Library tab's stack: its folders
/// and books together in the chosen order, as a grid or a list, like a visible shelf's listing,
/// with the same search on demand. A search finds the books at or below it by their title there,
/// and the folders directly in it by name (`LockedArrangement.listing`).
///
/// Its ··· menu offers the view options, then Select and New Folder…; selecting works as the
/// library's, with Move… alone in the bar: nothing locked is deleted from here.
///
/// It shows nothing, not even its title, once the vault locks or presents as locked, or once its
/// folder no longer exists; `AppModel` then pops it (`lockVault()`, `closeGoneLockedFolders()`).
/// The vault locking also takes down the move picker and the new folder's card without animation
/// and lets go of the selection; the search field clears itself (`searchOnDemand`).
struct LockedFolderView: View {
    let path: String

    @Environment(AppModel.self) private var appModel
    @State private var query = ""
    @State private var isSearchPresented = false
    @State private var isNewFolderPresented = false
    @State private var isSelecting = false
    @State private var selection = LockedSelection()
    @State private var moveRequest: LockedMoveRequest?
    @State private var deleteRequest: LockedDeleteRequest?
    @AppStorage(DisplayPreferenceKey.layout) private var layout = LibraryLayout.grid
    @AppStorage(DisplayPreferenceKey.libraryOrder) private var order = LibraryOrder.libraryDefault

    var body: some View {
        let isShown = appModel.vaultState == .unlocked && appModel.lockedArrangement.hasFolder(path) && !path.isEmpty
        let entries = isShown ? appModel.lockedListing(of: path, matching: query, order: order) : []
        let selected = selection.selected(in: entries)
        ScrollView {
            if isShown, let vault = appModel.vault {
                if entries.isEmpty {
                    emptyState
                        .containerRelativeFrame([.horizontal, .vertical])
                } else {
                    LockedFolderContents(
                        folder: path, entries: entries, vault: vault, selection: isSelecting ? $selection : nil,
                        move: { moveRequest = $0 }, delete: { deleteRequest = $0 }
                    ) {
                        EmptyView()
                    }
                    .padding(16)
                }
            }
        }
        .environment(\.libraryLayout, layout)
        .paperBackground()
        .navigationTitle(isShown ? PathNames.of(path).last ?? "" : "")
        .searchOnDemand(text: $query, isPresented: $isSearchPresented, prompt: "Search")
        .toolbar {
            if isShown {
                if isSelecting {
                    ToolbarItem(placement: .topBarTrailing) {
                        // As in the library's selecting (`LibraryView`).
                        Button(role: .confirm, action: endSelecting)
                    }
                } else {
                    ToolbarItem(placement: .topBarTrailing) {
                        SearchButton(text: query, isPresented: $isSearchPresented)
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        DisplayOptionsMenu(layout: $layout, order: $order, keys: [.name, .date, .lastRead], folderActions: folderActions)
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        LockButton()
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if isShown && isSelecting {
                SelectionBar(
                    count: selected.count, countsItems: true,
                    move: { moveRequest = LockedMoveRequest(entries: selected) },
                    delete: { deleteRequest = LockedDeleteRequest(entries: selected) })
            }
        }
        .newLockedFolderCard(isPresented: $isNewFolderPresented, in: path)
        .lockedMoveSheet($moveRequest, onMove: endSelecting)
        .lockedDeleteCard($deleteRequest, onConfirm: endSelecting)
        .onReceive(NotificationCenter.default.publisher(for: .vaultDidLock)) { _ in
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { endSelecting() }
        }
        .onDisappear { endSelecting() }
    }

    @ViewBuilder
    private var emptyState: some View {
        if query.isEmpty {
            EmptyState(
                systemImage: "folder",
                title: String(localized: "This folder is empty", comment: "Empty state of a folder among the locked books."),
                message: String(
                    localized: "Touch and hold a locked book or folder and choose Move… to put it here.",
                    comment: "Empty state of a folder among the locked books. Move… is the menu item of that name; use its translation."))
        } else {
            EmptyState.noResults(matching: query)
        }
    }

    /// Select, while the folder holds anything that can be selected (not only its own pages), and
    /// New Folder….
    private var folderActions: FolderMenuActions {
        let arrangement = appModel.lockedArrangement
        let canSelect = !arrangement.folders(in: path).isEmpty
            || arrangement.books(in: path).contains { !$0.isOwnPages }
        var select: (() -> Void)?
        if canSelect { select = startSelecting }
        return FolderMenuActions(select: select, newFolder: { isNewFolderPresented = true }, importIntoFolder: nil)
    }

    /// The search closes first: its results lie further down and cannot be selected here.
    private func startSelecting() {
        query = ""
        isSearchPresented = false
        selection = LockedSelection()
        isSelecting = true
    }

    /// Also closes a picker still open for the selection, which is gone.
    private func endSelecting() {
        isSelecting = false
        selection = LockedSelection()
        moveRequest = nil
    }
}
