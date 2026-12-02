import OrihonCore
import SwiftUI

/// One library folder as a grid or list of books and shelves, sorted and searchable. Shelves
/// push another `LibraryView`; books open in the reader. The top level also holds the lock
/// button and, while the vault is unlocked, the locked books. A search also finds the folders
/// further down whose names match, after the folder's own matches (`FoldersBelowSearch`).
///
/// Its ··· menu makes a new folder here and starts selecting: taps then select the folder's own
/// books and shelves, and a bar at the foot moves or deletes them. A shelf's own pages, the
/// locked books and search results cannot be selected; the search closes as selecting starts.
/// What is selected is kept by book ID while the listing is on screen and nowhere else, and is
/// let go when the listing leaves, the vault locks, or a move or deletion of it starts.
///
/// The Locked section selects on its own, from its heading row: its folders and books, which a
/// bar at the foot moves, with no Delete…. Meanwhile the visible listing is dimmed and takes no
/// touch. That selection, the move's picker and the new locked folder's card are let go the same
/// way, the vault locking taking them down without animation.
struct LibraryView: View {
    let title: String
    let isTopLevel: Bool

    @State private var model: LibraryModel
    @State private var foldersBelow: FoldersBelowSearch
    @State private var query = ""
    @State private var isSearchPresented = false
    @State private var isImportPickerPresented = false
    @State private var isNewFolderPresented = false
    @State private var isSelecting = false
    /// Book IDs, of the folder's own items only.
    @State private var selection: Set<String> = []
    @State private var moveRequest: FolderRequest?
    @State private var deleteRequest: FolderRequest?
    /// The Locked section's own selecting, of locked books and folders.
    @State private var isSelectingLocked = false
    @State private var lockedSelection = LockedSelection()
    @State private var lockedMoveRequest: LockedMoveRequest?
    @State private var lockedDeleteRequest: LockedDeleteRequest?
    @State private var isNewLockedFolderPresented = false
    @State private var scrollPosition = ScrollPosition(edge: .top)
    @AppStorage(DisplayPreferenceKey.layout) private var layout = LibraryLayout.grid
    @AppStorage(DisplayPreferenceKey.libraryOrder) private var order = LibraryOrder.libraryDefault
    @Environment(AppModel.self) private var appModel
    /// Both read so that a change of either rebuilds the toolbar's wordmark (`WordmarkInk`).
    @Environment(\.appTheme) private var appTheme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    /// About the cap height of a large title, growing with it.
    @ScaledMetric(relativeTo: .largeTitle) private var wordmarkHeight: CGFloat = 30

    init(folder: URL, documents: URL, title: String, isTopLevel: Bool) {
        self.title = title
        self.isTopLevel = isTopLevel
        _model = State(initialValue: LibraryModel(folder: folder, documents: documents, isTopLevel: isTopLevel))
        _foldersBelow = State(initialValue: FoldersBelowSearch(folder: folder, documents: documents))
    }

    var body: some View {
        let shown = model.shownItems(order: order, query: query)
        let below = foldersBelow.shown(for: query)
        let lockedListing = lockedListing
        ScrollView {
            if let lockedListing {
                VStack(alignment: .leading, spacing: 24) {
                    LockedSection(
                        listing: lockedListing, isSearching: !query.isEmpty,
                        selection: isSelectingLocked ? $lockedSelection : nil,
                        startSelecting: startSelectingLocked, endSelecting: endSelectingLocked,
                        newFolder: { isNewLockedFolderPresented = true },
                        move: { lockedMoveRequest = $0 }, delete: { lockedDeleteRequest = $0 })
                        .modifier(Unselectable(isOn: isSelecting))
                    // While searching, only what matches shows; a locked match may stand alone.
                    if query.isEmpty || !shown.isEmpty || below?.hasResults == true {
                        Divider()
                        folderContent(shown, below: below, fillsScreen: false)
                            .modifier(Unselectable(isOn: isSelectingLocked))
                    }
                }
                .padding()
            } else {
                folderContent(shown, below: below, fillsScreen: true)
            }
        }
        .scrollPosition($scrollPosition)
        // A new order or search shows its first results, not whatever sits where the old
        // list was scrolled to.
        .onChange(of: order) { scrollPosition.scrollTo(edge: .top) }
        .onChange(of: query) {
            scrollPosition.scrollTo(edge: .top)
            foldersBelow.queryChanged(to: query)
        }
        // The folders below are read when a search opens, not when the listing appears.
        .onChange(of: isSearchPresented) { _, isPresented in
            if isPresented { foldersBelow.searchOpened() }
        }
        .environment(\.libraryLayout, layout)
        .paperBackground()
        .navigationTitle(title)
        .searchOnDemand(text: $query, isPresented: $isSearchPresented, prompt: "Search")
        .toolbar {
            if isTopLevel {
                // The wordmark in place of the title text; the title stays for the back button.
                ToolbarItem(placement: .largeTitle) {
                    // Made anew when its colour changes, with the theme or, under Automatic,
                    // with the iPhone's appearance: the bar keeps a large title's view as it was
                    // first drawn, so the wordmark kept its old ink and was dark on dark after a
                    // switch to a dark theme, or after the iPhone went dark while the app was
                    // open (found on the simulator, 2026-11-28; everything else followed).
                    Wordmark()
                        .id(WordmarkInk(theme: appTheme, isDark: colorScheme == .dark))
                        .frame(height: wordmarkHeight)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if isSelecting || isSelectingLocked {
                ToolbarItem(placement: .topBarTrailing) {
                    // The system's Done, drawn as a symbol: on the open screen a button in words
                    // went up into the title bar, which hides as the listing scrolls; a symbol
                    // stays in the side bar with Back.
                    Button(role: .confirm) {
                        endSelecting()
                        endSelectingLocked()
                    }
                }
            } else {
                ToolbarItem(placement: .topBarTrailing) {
                    SearchButton(text: query, isPresented: $isSearchPresented)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    DisplayOptionsMenu(layout: $layout, order: $order, keys: [.name, .date, .lastRead], folderActions: folderActions)
                }
                if isTopLevel {
                    ToolbarItem(placement: .topBarTrailing) { LockButton() }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if isSelecting {
                SelectionBar(
                    count: selection.count,
                    move: { moveRequest = FolderRequest(items: selectedItems) },
                    delete: { deleteRequest = FolderRequest(items: selectedItems) })
            } else if isSelectingLocked, let lockedListing {
                let selected = lockedSelection.selected(in: lockedListing.entries)
                SelectionBar(
                    count: selected.count, countsItems: true,
                    move: { lockedMoveRequest = LockedMoveRequest(entries: selected) },
                    delete: { lockedDeleteRequest = LockedDeleteRequest(entries: selected) })
            }
        }
        // What is picked there is imported into the folder this listing shows.
        .importPicker(isPresented: $isImportPickerPresented) { picked in
            let folder = model.folder
            Task { await appModel.importPicked(picked, into: folder) }
        }
        .newFolderCard(isPresented: $isNewFolderPresented, in: model.folder)
        .moveFoldersSheet($moveRequest, onMove: endSelecting)
        .deleteFoldersCard($deleteRequest, onConfirm: endSelecting)
        // The Locked section's: both take themselves down when the vault locks.
        .newLockedFolderCard(isPresented: $isNewLockedFolderPresented, in: "")
        .lockedMoveSheet($lockedMoveRequest, onMove: endSelectingLocked)
        .lockedDeleteCard($lockedDeleteRequest, onConfirm: endSelectingLocked)
        .onChange(of: model.revision) { keepOnlyListedSelection() }
        .onReceive(NotificationCenter.default.publisher(for: .vaultDidLock)) { _ in
            endSelecting()
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { endSelectingLocked() }
        }
        .onDisappear {
            endSelecting()
            endSelectingLocked()
        }
        .refreshable { await libraryMayHaveChanged() }
        .task { await model.refresh() }
        // Folders copied in from Finder show up on return to the app.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await libraryMayHaveChanged() }
            }
        }
        .onChange(of: appModel.libraryRevision) {
            Task { await libraryMayHaveChanged() }
        }
        // "Recently read" changes when the reader closes.
        .onChange(of: appModel.readingRevision) {
            Task { await model.reloadHistory() }
        }
    }

    /// Reads the folder again and, when a search has used them, the folders below it.
    private func libraryMayHaveChanged() async {
        foldersBelow.libraryMayHaveChanged()
        await model.refresh()
    }

    // MARK: Selecting

    /// What the ··· menu offers to do with this folder.
    private var folderActions: FolderMenuActions {
        var select: (() -> Void)?
        if model.items.contains(where: Self.isSelectable) { select = startSelecting }
        var newFolder: (() -> Void)?
        if model.phase != .unavailable { newFolder = { isNewFolderPresented = true } }
        // The top of the library is imported into from Settings; a shelf, from here.
        var importIntoFolder: (() -> Void)?
        if !isTopLevel { importIntoFolder = { isImportPickerPresented = true } }
        return FolderMenuActions(select: select, newFolder: newFolder, importIntoFolder: importIntoFolder)
    }

    /// A shelf's own pages are the folder on screen itself, which is moved or deleted one level
    /// up. Locked books and search results are never `LibraryItem`s of this listing's own.
    private static func isSelectable(_ item: LibraryItem) -> Bool {
        !item.isOwnPages && !item.isLibraryItself
    }

    /// The search closes first: its results cannot be selected, and a filtered listing would
    /// hide what is selected.
    private func startSelecting() {
        query = ""
        isSearchPresented = false
        selection = []
        isSelecting = true
    }

    /// Also closes a picker or card still open for the selection, which is gone.
    private func endSelecting() {
        isSelecting = false
        selection = []
        moveRequest = nil
        deleteRequest = nil
    }

    /// The Locked section's selecting, which closes the search for the same reason: a search's
    /// locked results lie anywhere, not at the top.
    private func startSelectingLocked() {
        query = ""
        isSearchPresented = false
        lockedSelection = LockedSelection()
        isSelectingLocked = true
    }

    private func endSelectingLocked() {
        isSelectingLocked = false
        lockedSelection = LockedSelection()
        lockedMoveRequest = nil
    }

    /// Lets go of what is no longer listed: moved or deleted elsewhere, or locked.
    private func keepOnlyListedSelection() {
        guard !selection.isEmpty else { return }
        selection.formIntersection(model.items.lazy.filter(Self.isSelectable).map(\.bookID))
    }

    /// In the listing's order by name, which is the order they are moved or deleted in.
    private var selectedItems: [LibraryItem] {
        model.items.filter { selection.contains($0.bookID) }
    }

    /// Whether `item` is selected, while selecting and only for an item that can be.
    private func selectionBinding(for item: LibraryItem) -> Binding<Bool>? {
        guard isSelecting, Self.isSelectable(item) else { return nil }
        return Binding(
            get: { selection.contains(item.bookID) },
            set: { isSelected in
                if isSelected {
                    selection.insert(item.bookID)
                } else {
                    selection.remove(item.bookID)
                }
            })
    }

    /// What is locked, to show above the folder: only at the top level and only while the vault
    /// is open, the top of the locked books' arrangement in the listing's order. While searching,
    /// only what matches, every locked book wherever it lies included, and `nil` (no section at
    /// all) when nothing does. With the vault locked this is always `nil`, so a search behaves as
    /// if locked content did not exist.
    private var lockedListing: LockedListing? {
        guard isTopLevel, appModel.vaultState == .unlocked else { return nil }
        let search = LibrarySearch(query)
        let listing = LockedListing(
            entries: appModel.lockedListing(of: "", matching: query, order: order),
            itemsWithoutBooks: appModel.lockedItemsWithoutBooks.filter { search.matches($0.title) })
        return query.isEmpty || !listing.isEmpty ? listing : nil
    }

    /// The folder's own items, `shown`, then while searching the matches further down, `below`.
    @ViewBuilder
    private func folderContent(_ shown: [LibraryItem], below: FoldersBelowSearch.Shown?, fillsScreen: Bool) -> some View {
        switch model.phase {
        case .loading:
            ProgressView()
                .modifier(FillsScreen(isOn: fillsScreen))
        case .listed where model.items.isEmpty:
            EmptyLibraryView(isTopLevel: isTopLevel)
                .modifier(FillsScreen(isOn: fillsScreen))
        case .listed where shown.isEmpty && below?.hasResults != true:
            // Reached only while searching, once the folders below have been read too, and only
            // when no locked book matched either.
            EmptyState(systemImage: "magnifyingglass", title: EmptyState.noResultsTitle, message: noResultsMessage(cut: below?.isCut == true))
                .modifier(FillsScreen(isOn: fillsScreen))
        case .listed:
            VStack(alignment: .leading, spacing: 32) {
                if !shown.isEmpty {
                    LibraryCollection {
                        ForEach(shown) { item in
                            LibraryItemLink(item: item, selection: selectionBinding(for: item))
                                .libraryItemMenu(item, history: model.history, isEnabled: !isSelecting)
                                .modifier(Unselectable(isOn: isSelecting && !Self.isSelectable(item)))
                        }
                    }
                }
                if let below, below.hasResults || below.isCut {
                    FoldersBelowSection(shown: below, history: model.history)
                        .modifier(Unselectable(isOn: isSelecting))
                }
            }
            // As wide as the screen even when it holds only the heading below: narrower content
            // left the scroll view at that width, paper only in a band down the middle, once
            // No Results replaced it (iOS 27.2 simulator).
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(fillsScreen ? 16 : 0)
        case .unavailable:
            EmptyState.folderUnavailable
                .modifier(FillsScreen(isOn: fillsScreen))
        }
    }

    /// Says when a bound kept the search from some folders below, as the results would.
    private func noResultsMessage(cut: Bool) -> String {
        let message = EmptyState.nothingMatches(query)
        return cut ? Sentences.join(message, FoldersBelowSection.cutNote) : message
    }
}

/// Opens the locked folders, or closes them: at the top of the library and on a locked folder's
/// page. The same whether or not anything is locked, so it reveals nothing; it shows only
/// whether locked folders are open right now.
struct LockButton: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        Button {
            appModel.lockButtonTapped()
        } label: {
            if appModel.vaultState == .unlocked {
                Label {
                    Text("Close Locked Folders", comment: "Accessibility label of the open lock button: locks the locked folders again and hides them.")
                } icon: {
                    Image(systemName: "lock.open")
                }
            } else {
                Label {
                    Text("Locked Folders", comment: "Accessibility label of the lock button: asks for the passcode and shows the locked folders.")
                } icon: {
                    Image(systemName: "lock")
                }
            }
        }
    }
}

/// What decides the wordmark's colour: the theme, and under Automatic the appearance.
private struct WordmarkInk: Hashable {
    let theme: AppTheme?
    let isDark: Bool
}

/// Dims what cannot be selected while the listing is selecting, and lets it take no touch, so
/// it neither opens nor shows its long-press menu.
struct Unselectable: ViewModifier {
    let isOn: Bool

    func body(content: Content) -> some View {
        content
            .opacity(isOn ? 0.4 : 1)
            .disabled(isOn)
            .allowsHitTesting(!isOn)
    }
}

/// Centers a message in the visible area when it is the only thing on screen.
private struct FillsScreen: ViewModifier {
    let isOn: Bool

    func body(content: Content) -> some View {
        if isOn {
            content.containerRelativeFrame([.horizontal, .vertical])
        } else {
            content.frame(maxWidth: .infinity)
        }
    }
}
