import OrihonCore
import SwiftUI

extension View {
    /// The card that names a new folder and makes it in `parent`, a folder of the library: from a
    /// listing's ··· menu, and in the picker a move chooses its destination in. `onCreated` is
    /// given the folder made, as the card closes.
    func newFolderCard(isPresented: Binding<Bool>, in parent: URL, onCreated: @escaping (URL) -> Void = { _ in }) -> some View {
        modifier(NewFolderCardPresenter(isPresented: isPresented) { appModel, name in
            appModel.createFolder(named: name, in: parent)
        } onCreated: { name in
            // Where `LibraryFolders.createFolder` makes it: the trimmed name in `parent`.
            onCreated(parent.appendingPathComponent(name, isDirectory: true))
        })
    }

    /// The same card for a folder of the locked books' arrangement, made in `folder` (`""` for the
    /// top) in the vault's record (`AppModel.createLockedFolder`). `onCreated` is given the new
    /// folder's path. The name is a locked title from the moment it is typed: the field keeps it
    /// from the keyboard, as every name field does, and the screen showing the card takes it down
    /// when the vault locks.
    func newLockedFolderCard(isPresented: Binding<Bool>, in folder: String, onCreated: @escaping (String) -> Void = { _ in }) -> some View {
        modifier(NewFolderCardPresenter(isPresented: isPresented, closesWhenVaultLocks: true) { appModel, name in
            appModel.createLockedFolder(named: name, in: folder)
        } onCreated: { name in
            // Where `LockedFolders.createFolder` makes it: the trimmed name in `folder`.
            onCreated(LockedFolders.path(of: name, in: folder))
        })
    }
}

private struct NewFolderCardPresenter: ViewModifier {
    @Binding var isPresented: Bool
    /// For a locked folder's name: the card, and the name typed into it, go the moment the vault
    /// locks, without animation.
    var closesWhenVaultLocks = false
    /// Makes the folder; `nil` when it was made, or what to say about the name.
    let create: @MainActor (AppModel, String) -> String?
    /// Given the trimmed name, once the folder is made.
    let onCreated: (String) -> Void

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $isPresented) {
                NewFolderCard(create: create, close: { isPresented = false }, onCreated: onCreated)
            }
            .onReceive(NotificationCenter.default.publisher(for: .vaultDidLock)) { _ in
                guard closesWhenVaultLocks else { return }
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { isPresented = false }
            }
    }
}

/// One field for the name, and Create, which stays off until the name is one a folder can have
/// (`LibraryFolders.validName`, which a locked folder's name follows too); once something is
/// typed that cannot be, the card says why. A name that cannot be used for another reason, one
/// already taken there say, is said the same way after Create, and the card stays for the name to
/// be typed again.
///
/// The field keeps the keyboard from learning the name, as the search field does: a folder named
/// here may be locked later, and a locked folder's name is a locked title from the start
/// (`LearnsNothingTextField`).
private struct NewFolderCard: View {
    let create: @MainActor (AppModel, String) -> String?
    let close: () -> Void
    let onCreated: (String) -> Void

    @Environment(AppModel.self) private var appModel
    @State private var name = ""
    /// Why the last Create made nothing, until the name is changed.
    @State private var failure: String?
    /// The card takes a moment to leave; a second press meanwhile must not try the name again.
    @State private var hasCreated = false

    var body: some View {
        let validName = LibraryFolders.validName(name)
        ActionCard(
            title: String(localized: "New Folder", comment: "Title of the card that names a new folder."),
            confirmTitle: String(localized: "Create", comment: "Button of the card that names a new folder: makes it."),
            isWorking: false, canConfirm: validName != nil && !hasCreated,
            onCancel: close, onConfirm: createFolder
        ) {
            VStack(alignment: .leading, spacing: 6) {
                LearnsNothingTextField(
                    placeholder: String(localized: "Name", comment: "Placeholder of the new folder's name field."),
                    text: $name, onSubmit: createFolder)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                if let message = failure ?? (validName == nil && !name.isEmpty ? Self.invalidNameMessage : nil) {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.warningText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .onChange(of: name) { failure = nil }
    }

    /// The same words a refused name gets everywhere (`FolderMessages`).
    private static var invalidNameMessage: String { FolderMessages.reason(LibraryFolders.Failure.invalidName) }

    private func createFolder() {
        guard !hasCreated, let validName = LibraryFolders.validName(name) else { return }
        if let reason = create(appModel, name) {
            failure = reason
            return
        }
        hasCreated = true
        close()
        onCreated(validName)
    }
}
