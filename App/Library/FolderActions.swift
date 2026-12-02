import OrihonCore
import SwiftUI

/// Visible folders the owner asked to move or delete: one from its long-press menu, or those
/// selected in a listing. Never a locked item and never a shelf's own pages, which are the shelf
/// itself; the screens that make a request leave those out.
struct FolderRequest: Identifiable {
    let id = UUID()
    let items: [LibraryItem]

    var folders: [URL] { items.map(\.url) }
}

extension View {
    /// The picker a move chooses its destination in (`MoveDestinationPicker`), for `request`'s
    /// folders. `onMove` runs once a destination is chosen and the picker is closing, as the move
    /// starts.
    func moveFoldersSheet(_ request: Binding<FolderRequest?>, onMove: @escaping () -> Void = {}) -> some View {
        sheet(item: request) { asked in
            MoveDestinationPicker(
                items: asked.items,
                close: { request.wrappedValue = nil },
                onMove: onMove)
        }
    }

    /// Asks on a card before `request`'s folders are deleted for good, and deletes them from its
    /// confirming button, the only place that may (`AppModel.deleteFolders`). `onConfirm` runs as
    /// the deletion starts; Cancel, a touch outside and a pull down delete nothing.
    func deleteFoldersCard(_ request: Binding<FolderRequest?>, onConfirm: @escaping () -> Void = {}) -> some View {
        modifier(DeleteFoldersCard(request: request, onConfirm: onConfirm))
    }
}

private struct DeleteFoldersCard: ViewModifier {
    @Binding var request: FolderRequest?
    let onConfirm: () -> Void

    @Environment(AppModel.self) private var appModel

    func body(content: Content) -> some View {
        content
            .confirmationCard(item: $request) { asked in
                Self.confirmation(for: asked.items)
            } onConfirm: { asked in
                onConfirm()
                let folders = asked.folders
                Task { await appModel.deleteFolders(folders) }
            } artwork: { asked in
                if asked.items.count == 1, let item = asked.items.first {
                    FolderCover(item: item)
                } else {
                    CardSymbol(systemImage: "trash", isDestructive: true)
                }
            }
    }

    private static func confirmation(for items: [LibraryItem]) -> Confirmation {
        if items.count == 1 {
            return Confirmation(
                title: String(localized: "Delete “\(items[0].title)”?", comment: "Confirmation card title. The placeholder is a folder's name."),
                message: String(
                    localized: "Everything in it is removed from this iPhone. This can’t be undone.",
                    comment: "Confirmation card message before one folder is deleted."),
                confirmTitle: Confirmation.deleteConfirmTitle, isDestructive: true)
        }
        // Every folder by name, one to a line in the listing's order, and not only how many: a
        // deletion cannot be undone, and a count would not show a folder selected by a stray
        // touch (an independent review, 2026-11-27). Each was selected by hand, so the list is
        // as long as the owner made it; the card scrolls when it is taller than the window.
        let names = items.map {
            String(localized: "“\($0.title)”", comment: "A folder's name in quotation marks, in a list with one name to a line.")
        }.joined(separator: "\n")
        return Confirmation(
            title: String(localized: "Delete \(items.count) Folders?", comment: "Confirmation card title. The placeholder is a count, 2 or more."),
            message: String(
                localized: "\(names)\n\nEverything in them is removed from this iPhone. This can’t be undone.",
                comment: "Confirmation card message before several folders are deleted. The placeholder is their names, one to a line; keep the blank line after it."),
            confirmTitle: Confirmation.deleteConfirmTitle, isDestructive: true)
    }
}

/// A visible book or shelf's cover as its cell last read it, at a card's size, for a card about
/// that one folder: a blank board if it has not been read yet.
private struct FolderCover: View {
    let item: LibraryItem

    @Environment(AppModel.self) private var appModel

    var body: some View {
        let entry = item.knownEntry ?? EntryDetailsCache.shared.details(for: item).entry
        let style: BookCover.Style = switch entry?.kind {
        // Bound on the side the library draws it, until the book is opened and given a direction.
        case .book?: .book(binding: appModel.savedSettings(forBookID: item.bookID)?.direction ?? .rightToLeft, isInProgress: false)
        case .shelf?: .shelf
        case nil: .pending
        }
        BookCover(
            style: style, cover: entry?.coverURL.map(CoverImage.file),
            coversBehind: entry?.coversBehind.map(CoverImage.file) ?? []
        ).cardArtwork()
    }
}
