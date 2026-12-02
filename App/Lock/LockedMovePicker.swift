import OrihonCore
import SwiftUI

extension View {
    /// The picker a move of locked books and folders chooses its destination in
    /// (`LockedMovePicker`), for `request`. `onMove` runs once a destination is chosen, as the
    /// picker closes and the move is made. The vault locking takes the picker down at once, and
    /// with it any new folder's card open over it.
    func lockedMoveSheet(_ request: Binding<LockedMoveRequest?>, onMove: @escaping () -> Void = {}) -> some View {
        sheet(item: request) { asked in
            LockedMovePicker(request: asked, close: { request.wrappedValue = nil }, onMove: onMove)
        }
        .onReceive(NotificationCenter.default.publisher(for: .vaultDidLock)) { _ in
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { request.wrappedValue = nil }
        }
    }
}

/// Where a move of locked books and folders puts them: the folders of the locked books'
/// arrangement, browsed from the top ("Locked") on a stack of the sheet's own, one row per folder
/// in natural name order, as the library's picker browses its folders (`MoveDestinationPicker`).
/// "Move Here" moves into the folder on screen, and is off where nothing would change: every
/// book chosen already lies directly there and every folder chosen is already directly there.
/// The folders being moved are dimmed and cannot be browsed into (`MoveDestinations`). "New
/// Folder…" makes one where the picker is, in the vault's record, and goes into it.
///
/// Everything it shows is the arrangement in memory, so it reads nothing from the vault, and it
/// shows nothing once the vault locks. Nothing is kept once the sheet closes, not even where it
/// last was.
struct LockedMovePicker: View {
    let request: LockedMoveRequest
    let close: () -> Void
    /// Runs as the move starts, once the picker is closing.
    let onMove: () -> Void

    @Environment(AppModel.self) private var appModel
    /// The locked folders browsed into, by path: locked names, in this view's state only.
    @State private var path: [String] = []

    var body: some View {
        let browsing = LockedBrowsing(
            destinations: MoveDestinations(movingFoldersAt: request.folders, booksIn: request.books.map(\.folder)),
            subtitle: request.subtitle,
            close: close,
            moveHere: moveHere,
            goInto: { path.append($0) })
        NavigationStack(path: $path) {
            LockedDestinationList(folder: "", browsing: browsing)
                .navigationDestination(for: String.self) { folder in
                    LockedDestinationList(folder: folder, browsing: browsing)
                }
        }
    }

    private func moveHere(_ destination: String) {
        let books = request.books.map(\.key), folders = request.folders
        close()
        onMove()
        appModel.moveLocked(books: books, folders: folders, into: destination)
    }
}

/// What every level of the picker shares.
private struct LockedBrowsing {
    let destinations: MoveDestinations
    let subtitle: String
    let close: () -> Void
    let moveHere: (String) -> Void
    let goInto: (String) -> Void
}

/// The folders directly in one locked folder, as the arrangement has them now: a folder made here
/// shows at once.
private struct LockedDestinationList: View {
    /// `""` for the top.
    let folder: String
    let browsing: LockedBrowsing

    @Environment(AppModel.self) private var appModel
    @State private var isNewFolderPresented = false

    var body: some View {
        let isShown = appModel.vaultState == .unlocked && appModel.lockedArrangement.hasFolder(folder)
        let names = isShown ? appModel.lockedArrangement.folderNamesByName(in: folder) : []
        List {
            ForEach(names, id: \.self) { name in
                row(LockedFolders.path(of: name, in: folder), name: name)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .paperBackground()
        .overlay {
            if isShown && names.isEmpty {
                EmptyState.noFolders
            }
        }
        .navigationTitle(isShown ? (folder.isEmpty ? LockedSection.title : PathNames.of(folder).last ?? folder) : "")
        .navigationSubtitle(isShown ? browsing.subtitle : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", action: browsing.close)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(MoveDestinationPicker.moveHereTitle) { browsing.moveHere(folder) }
                    .disabled(!isShown || !browsing.destinations.canMove(into: folder))
            }
            ToolbarItem(placement: .bottomBar) {
                // In words, as in the library's picker.
                Button("New Folder…") { isNewFolderPresented = true }
                    .disabled(!isShown)
            }
        }
        .newLockedFolderCard(isPresented: $isNewFolderPresented, in: folder) { created in
            browsing.goInto(created)
        }
    }

    private func row(_ path: String, name: String) -> some View {
        NavigationLink(value: path) {
            Label(name, systemImage: "folder")
        }
        .listRowBackground(Color.clear)
        .disabled(!browsing.destinations.canHold(path))
    }
}
