import OrihonCore
import OrihonVault
import SwiftUI

/// A locked book in a grid, the same in the Locked section, a locked folder's page, Favorites and
/// Recent; it opens in the reader. Shown only while the vault is open.
struct LockedBookLink: View {
    let book: LockedBook
    let vault: Vault
    /// What the cell calls the book: its own name in a listing of the folder it lies in, and by
    /// default its title, which names the folders it lies in (Favorites, Recent).
    var title: String?
    /// While the listing is selecting, whether the book is selected; a tap then toggles it and
    /// opens nothing. `nil` otherwise.
    var selection: Binding<Bool>?

    @Environment(AppModel.self) private var appModel

    var body: some View {
        let pageCount = book.book.pages.count
        let settings = appModel.savedSettings(forBookID: book.id)
        Button {
            if let selection {
                selection.wrappedValue.toggle()
                return
            }
            appModel.open(book)
        } label: {
            LibraryCell(
                title: title ?? book.title,
                kind: .book(
                    pageCount: pageCount,
                    progress: ReadingProgress(settings: settings, pageCount: pageCount),
                    binding: settings?.direction ?? .rightToLeft),
                cover: book.cover(in: vault),
                isFavorite: appModel.favorites.contains(book.id),
                isLocked: true,
                selection: selection.map { $0.wrappedValue ? .selected : .unselected }
            )
        }
        .accessibilityAddTraits(selection?.wrappedValue == true ? .isSelected : [])
    }
}
