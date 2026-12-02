import OrihonCore
import SwiftUI

/// The app's tabs, with everything that must show whichever tab is in front presented over
/// them: the reader, the passcode cards, vault progress and notices.
struct RootView: View {
    @Environment(AppModel.self) private var appModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var appModel = appModel
        // The system places the tab bar itself; it differs between the Duo's two screens.
        TabView {
            Tab("Library", systemImage: "books.vertical") {
                LibraryTab()
            }
            Tab(String(localized: "Recent", comment: "Tab of the books read most recently."), systemImage: "clock") {
                // Books only, so nothing is browsed into here and the tab needs no path.
                NavigationStack {
                    RecentView()
                }
            }
            Tab("Favorites", systemImage: "star") {
                FavoritesTab()
            }
            Tab("Settings", systemImage: "gearshape") {
                SettingsView()
            }
        }
        // Over the tab bar too, so nothing can be started while a vault operation runs.
        .overlay {
            if let activity = appModel.activity {
                VaultActivityOverlay(activity: activity, cancel: { appModel.cancelImport() })
            }
        }
        // Presented by the reader, not the book, so going on to the next book swaps the book
        // inside the cover (`AppModel.openNextBook`).
        .fullScreenCover(item: $appModel.reader) { reader in
            let bookID = reader.book.id
            ReaderScreen(
                book: reader.book,
                onClose: { appModel.reader = nil },
                onShowsLastScreen: { appModel.readerShowsLastScreen(ofBookID: bookID) },
                onAsksPastLastScreen: { appModel.readerAskedPastLastScreen(ofBookID: bookID) }
            )
            .nextBookCard()
        }
        .sheet(item: $appModel.passcodePrompt) { prompt in
            switch prompt {
            case .create: CreatePasscodeView()
            case .enter: EnterPasscodeView(message: appModel.passcodeCardMessage)
            }
        }
        .alert(
            appModel.notice?.title ?? "",
            isPresented: Binding(get: { appModel.notice != nil }, set: { if !$0 { appModel.notice = nil } }),
            presenting: appModel.notice
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { notice in
            Text(notice.message)
        }
        .alert(Text("Lock a Folder", comment: "Title of the help shown by the lock button while nothing is locked."), isPresented: $appModel.showsLockingHelp) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(
                "Touch and hold a folder in the library and choose Lock. You’ll create a passcode the first time.",
                comment: "Help shown by the lock button while nothing is locked. Lock is the menu item of that name; use its translation.")
        }
        .task { await appModel.openVault() }
        .task { await appModel.removeLeftovers() }
        .onChange(of: scenePhase) { _, phase in
            appModel.scenePhaseChanged(to: phase)
        }
    }
}

/// The library over the app's Documents folder; shelves, and the folders the locked books are
/// arranged in, push onto its own stack.
private struct LibraryTab: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        @Bindable var appModel = appModel
        NavigationStack(path: $appModel.libraryPath) {
            LibraryView(folder: appModel.documents, documents: appModel.documents, title: "Orihon", isTopLevel: true)
                .navigationDestination(for: LibraryRoute.self) { route in
                    switch route {
                    case .shelf(let entry):
                        ShelfPage(entry: entry)
                    case .lockedFolder(let path):
                        LockedFolderView(path: path)
                    }
                }
        }
        // Remove Lock is offered for locked books only on this tab.
        .removeLockOfLockedBookCard()
        .environment(\.openShelf, OpenShelfAction { appModel.libraryPath.append(.shelf($0.withoutCovers)) })
    }
}

/// The favorites; shelves among them are browsed on this tab's own stack.
private struct FavoritesTab: View {
    @Environment(AppModel.self) private var appModel

    var body: some View {
        @Bindable var appModel = appModel
        NavigationStack(path: $appModel.favoritesPath) {
            FavoritesView()
                .modifier(ShelfDestination())
        }
        .environment(\.openShelf, OpenShelfAction { appModel.favoritesPath.append($0.withoutCovers) })
    }
}

/// Browsing into a shelf on the Favorites tab, whose stack holds only shelves.
private struct ShelfDestination: ViewModifier {
    func body(content: Content) -> some View {
        content.navigationDestination(for: LibraryEntry.self) { entry in
            ShelfPage(entry: entry)
        }
    }
}

/// A shelf browsed into, the same on every tab.
private struct ShelfPage: View {
    let entry: LibraryEntry

    @Environment(AppModel.self) private var appModel

    var body: some View {
        LibraryView(folder: entry.url, documents: appModel.documents, title: entry.name, isTopLevel: false)
    }
}
