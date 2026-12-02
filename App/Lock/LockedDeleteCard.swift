import OrihonCore
import SwiftUI

extension View {
    /// The card that asks before locked books and folders are deleted for good, for `request`.
    /// It names each of them, as the library's does: what is deleted cannot be got back, and a
    /// count would not show one selected by a stray touch. `onConfirm` runs as the deletion
    /// starts. The vault locking takes the card down at once, since it shows locked names.
    func lockedDeleteCard(_ request: Binding<LockedDeleteRequest?>, onConfirm: @escaping () -> Void = {}) -> some View {
        modifier(LockedDeleteCard(request: request, onConfirm: onConfirm))
    }
}

private struct LockedDeleteCard: ViewModifier {
    @Binding var request: LockedDeleteRequest?
    let onConfirm: () -> Void

    @Environment(AppModel.self) private var appModel

    func body(content: Content) -> some View {
        content
            .confirmationCard(item: $request) { asked in
                Self.confirmation(for: asked)
            } onConfirm: { asked in
                onConfirm()
                Task { await appModel.deleteLocked(books: asked.books, folders: asked.folders) }
            } artwork: { _ in
                CardSymbol(systemImage: "trash", isDestructive: true)
            }
            .onReceive(NotificationCenter.default.publisher(for: .vaultDidLock)) { _ in
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { request = nil }
            }
    }

    /// The library's own words for deleting folders, which a locked book or folder is too.
    private static func confirmation(for asked: LockedDeleteRequest) -> Confirmation {
        if asked.titles.count == 1 {
            return Confirmation(
                title: String(localized: "Delete “\(asked.titles[0])”?", comment: "Confirmation card title. The placeholder is a folder's name."),
                message: String(
                    localized: "Everything in it is removed from this iPhone. This can’t be undone.",
                    comment: "Confirmation card message before one folder is deleted."),
                confirmTitle: Confirmation.deleteConfirmTitle, isDestructive: true)
        }
        let names = asked.titles.map {
            String(localized: "“\($0)”", comment: "A folder's name in quotation marks, in a list with one name to a line.")
        }.joined(separator: "\n")
        return Confirmation(
            title: String(
                localized: "Delete \(asked.titles.count) Items?",
                comment: "Confirmation card title before locked books and folders are deleted. The placeholder is a count, 2 or more."),
            message: String(
                localized: "\(names)\n\nEverything in them is removed from this iPhone. This can’t be undone.",
                comment: "Confirmation card message before several folders are deleted. The placeholder is their names, one to a line; keep the blank line after it."),
            confirmTitle: Confirmation.deleteConfirmTitle, isDestructive: true)
    }
}
