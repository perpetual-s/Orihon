import OrihonCore
import SwiftUI

/// Where a move puts its folders: the library's folders, browsed from the top of the library on a
/// stack of the sheet's own, one row per subfolder in natural name order. "Move Here" moves into
/// the folder on screen, and is off where every folder being moved already is; the folders being
/// moved are shown dimmed and cannot be browsed into, since nothing can be moved into itself
/// (`MoveDestinations`). "New Folder…" makes one where the picker is and goes into it.
///
/// It must stay quick over a folder of thousands, so each folder shown costs one listing of its
/// names, off the main thread (`LibraryScanner.folderListing`), and nothing inside its subfolders
/// is read: no covers, counts or kinds. Only visible folders are ever listed; locked ones are
/// not in the library. Nothing is kept once the sheet closes, not even where it last was.
struct MoveDestinationPicker: View {
    let items: [LibraryItem]
    let close: () -> Void
    /// Runs as the move starts, once the picker is closing.
    let onMove: () -> Void

    @Environment(AppModel.self) private var appModel
    @State private var path: [Destination] = []

    var body: some View {
        let browsing = Browsing(
            destinations: MoveDestinations(movingFoldersAt: items.map(\.relativePath)),
            subtitle: FolderMessages.moving(items.map(\.title)),
            close: close,
            moveHere: moveHere,
            goInto: { path.append($0) })
        NavigationStack(path: $path) {
            DestinationList(
                folder: Destination(
                    url: appModel.documents,
                    name: String(localized: "Library", comment: "The top of the library: a tab's name, and the first level of the sheet that picks where to move."),
                    relativePath: ""),
                browsing: browsing)
                .navigationDestination(for: Destination.self) { folder in
                    DestinationList(folder: folder, browsing: browsing)
                }
        }
    }

    private func moveHere(_ destination: URL) {
        let folders = items.map(\.url)
        close()
        onMove()
        Task { await appModel.moveFolders(folders, into: destination) }
    }

    /// The confirming button of this picker and of the locked books' one.
    static var moveHereTitle: String {
        String(localized: "Move Here", comment: "Button of the sheet that picks where to move: moves into the folder on screen.")
    }
}

/// A folder the picker can show.
private struct Destination: Hashable {
    let url: URL
    let name: String
    /// Below the library, `""` for the library itself, built from the names listed on the way.
    let relativePath: String

    func subfolder(named name: String, at url: URL) -> Destination {
        Destination(url: url, name: name, relativePath: BookID.childPath(of: relativePath, named: name))
    }
}

/// What every level of the picker shares.
private struct Browsing {
    let destinations: MoveDestinations
    let subtitle: String
    let close: () -> Void
    let moveHere: (URL) -> Void
    let goInto: (Destination) -> Void
}

/// One folder's subfolders, listed when it is shown and again whenever the library changes (a new
/// folder made here, say).
private struct DestinationList: View {
    let folder: Destination
    let browsing: Browsing

    @Environment(AppModel.self) private var appModel
    /// `nil` while being listed.
    @State private var subfolders: [ListedFolder]?
    @State private var isUnavailable = false
    @State private var isNewFolderPresented = false

    var body: some View {
        List {
            if let subfolders {
                ForEach(subfolders, id: \.url) { subfolder in
                    row(folder.subfolder(named: subfolder.name, at: subfolder.url))
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .paperBackground()
        .overlay { emptyState }
        .navigationTitle(folder.name)
        .navigationSubtitle(browsing.subtitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", action: browsing.close)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(MoveDestinationPicker.moveHereTitle) { browsing.moveHere(folder.url) }
                    .disabled(isUnavailable || !browsing.destinations.canMove(into: folder.relativePath))
            }
            ToolbarItem(placement: .bottomBar) {
                // In words: the bar shows a button with a symbol as the symbol alone, which said
                // too little here.
                Button("New Folder…") { isNewFolderPresented = true }
                    .disabled(isUnavailable)
            }
        }
        .newFolderCard(isPresented: $isNewFolderPresented, in: folder.url) { created in
            browsing.goInto(folder.subfolder(named: created.lastPathComponent, at: created))
        }
        .task(id: appModel.libraryRevision) { await list() }
    }

    private func row(_ subfolder: Destination) -> some View {
        NavigationLink(value: subfolder) {
            Label(subfolder.name, systemImage: "folder")
        }
        .listRowBackground(Color.clear)
        .disabled(!browsing.destinations.canHold(subfolder.relativePath))
    }

    @ViewBuilder
    private var emptyState: some View {
        if isUnavailable {
            EmptyState.folderUnavailable
        } else if subfolders == nil {
            ProgressView()
        } else if subfolders?.isEmpty == true {
            EmptyState.noFolders
        }
    }

    /// Names and dates only, from one listing; what each subfolder holds is never read here.
    private func list() async {
        let url = folder.url
        let listed = await Task.detached(priority: .userInitiated) {
            try? LibraryScanner().folderListing(of: url).subfolders
        }.value
        // The library changed again meanwhile, or the folder left the screen: a newer listing
        // has begun, and this older one must not replace it if it ends later.
        guard !Task.isCancelled else { return }
        subfolders = listed ?? []
        isUnavailable = listed == nil
    }
}
