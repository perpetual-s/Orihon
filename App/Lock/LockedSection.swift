import OrihonCore
import OrihonVault
import SwiftUI

/// What the Locked section lists: the top of the locked books' arrangement, already ordered (its
/// folders and the books lying at the top), then the locked folders that hold no book. While
/// searching, every locked book whose title matches wherever it lies, the folders at the top
/// whose name matches, and the folders with no book whose title matches.
struct LockedListing {
    let entries: [LockedListingEntry]
    /// In the vault's order, after the rest: there is nothing to sort them by but their names.
    let itemsWithoutBooks: [VaultItemInfo]

    var isEmpty: Bool { entries.isEmpty && itemsWithoutBooks.isEmpty }
}

/// Everything locked, shown at the top of the library only while the vault is unlocked: the top
/// of the arrangement the owner made of the locked books (`LockedFolders`). A folder opens its
/// page on the Library tab's stack (`LockedFolderView`).
///
/// Its heading row holds New Folder… and Select for the locked books, apart from the library's ···
/// menu, whose Select is for visible folders: while this section selects, the visible listing below
/// is dimmed and takes no touch, as this section is while the library selects (`LibraryView`).
struct LockedSection: View {
    let listing: LockedListing
    /// While searching only matches show: no notes about an empty or unreadable vault, and no
    /// New Folder… or Select.
    let isSearching: Bool
    /// While the section is selecting, what is selected; `nil` otherwise.
    let selection: Binding<LockedSelection>?
    let startSelecting: () -> Void
    let endSelecting: () -> Void
    let newFolder: () -> Void
    /// Move… in a long-press menu.
    let move: (LockedMoveRequest) -> Void
    /// Delete… in a long-press menu.
    let delete: (LockedDeleteRequest) -> Void

    @Environment(AppModel.self) private var appModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            heading
            if !isSearching {
                notes
            }
            if let vault = appModel.vault, !listing.isEmpty {
                LockedFolderContents(
                    folder: "", entries: listing.entries, vault: vault, selection: selection, move: move, delete: delete
                ) {
                    ForEach(listing.itemsWithoutBooks) { item in
                        LockedItemWithoutBooksLink(item: item)
                            // Not in the arrangement: it has no book to show anywhere else.
                            .modifier(Unselectable(isOn: selection != nil))
                    }
                }
            }
            if !isSearching && !appModel.damagedItemIDs.isEmpty {
                DamagedItemsRow(count: appModel.damagedItemIDs.count) {
                    appModel.showsDeleteDamagedConfirmation = true
                }
                .modifier(Unselectable(isOn: selection != nil))
                .confirmationCard(
                    isPresented: Bindable(appModel).showsDeleteDamagedConfirmation,
                    Confirmation(
                        title: String(localized: "Delete Damaged Items?", comment: "Confirmation card title. Items are locked folders whose encrypted data is damaged."),
                        message: String(
                            localized: "Damaged locked items can’t be opened or unlocked. Deleting them removes them permanently.",
                            comment: "Confirmation card message."),
                        confirmTitle: Confirmation.deleteConfirmTitle, isDestructive: true)
                ) {
                    Task { await appModel.deleteDamagedItems() }
                } artwork: {
                    CardSymbol(systemImage: "trash", isDestructive: true)
                }
            }
        }
    }

    /// A plain heading: each locked cover carries its own lock badge. New Folder… and Select sit
    /// at its end, small, while there is something to arrange.
    private var heading: some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(Self.title)
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if !isSearching && !listing.entries.isEmpty {
                if selection != nil {
                    Button("Done", action: endSelecting)
                        .fontWeight(.semibold)
                } else {
                    Button(
                        String(localized: "New Locked Folder…", comment: "Accessibility label of the button that makes a folder among the locked books."),
                        systemImage: "folder.badge.plus", action: newFolder
                    )
                    .labelStyle(.iconOnly)
                    Button("Select", action: startSelecting)
                        .accessibilityLabel(Text("Select Locked Items", comment: "Accessibility label of the Select button of the Locked section."))
                }
            }
        }
        .buttonStyle(.borderless)
        .font(.body)
    }

    @ViewBuilder
    private var notes: some View {
        if appModel.lockedListingFailed {
            HStack {
                Text("Locked folders couldn’t be read.", comment: "Note in the Locked section, beside a Try Again button.")
                    .foregroundStyle(.secondaryText)
                Button("Try Again") {
                    Task { await appModel.refreshItems() }
                }
            }
        } else if appModel.lockedItems.isEmpty && appModel.damagedItemIDs.isEmpty {
            Text(
                "Nothing is locked. Touch and hold a folder in the library and choose Lock.",
                comment: "Note in the Locked section. Lock is the menu item of that name; use its translation.")
                .foregroundStyle(.secondaryText)
        }
    }

    /// The section's heading, which is also the name of the top of the locked books' arrangement
    /// in the picker that moves them. Its own key, apart from the "Locked" a lock badge reads out,
    /// which is an adjective about one book.
    static var title: String {
        String(
            localized: "section.locked", defaultValue: "Locked",
            comment: "Heading of the library's section that lists the locked folders and books, and the name of its top level when moving them.")
    }
}

/// A locked folder that holds no book: it has no image, or none whose size could be read when it
/// was locked, so the reader has no page of it to show. It is listed by title all the same,
/// because a locked folder nothing lists could never be got back. A tap, or Remove Lock in its
/// long-press menu, asks on a card that also says why the folder does not open; Delete… there
/// deletes it for good, on a card of its own.
private struct LockedItemWithoutBooksLink: View {
    let item: VaultItemInfo

    @Environment(AppModel.self) private var appModel

    var body: some View {
        Button {
            appModel.requestRemoveLock(ofItemWithoutBooks: item)
        } label: {
            LibraryCell(title: item.title, kind: .unavailable, cover: nil, isLocked: true)
        }
        .contextMenu {
            Button("Remove Lock", systemImage: "lock.open") {
                appModel.requestRemoveLock(ofItemWithoutBooks: item)
            }
            Button("Delete…", systemImage: "trash", role: .destructive) {
                appModel.itemAwaitingDeletion = item
            }
        }
        .confirmationCard(
            isPresented: Binding(
                get: { appModel.itemAwaitingDeletion?.id == item.id },
                set: { if !$0 { appModel.itemAwaitingDeletion = nil } }),
            Confirmation(
                title: String(localized: "Delete “\(item.title)”?", comment: "Confirmation card title. The placeholder is a folder's name."),
                message: String(
                    localized: "Everything in it is removed from this iPhone. This can’t be undone.",
                    comment: "Confirmation card message before one folder is deleted."),
                confirmTitle: Confirmation.deleteConfirmTitle, isDestructive: true)
        ) {
            Task { await appModel.deleteLockedItemWithoutBooks(item) }
        } artwork: {
            CardSymbol(systemImage: "trash", isDestructive: true)
        }
        .confirmationCard(
            isPresented: Binding(
                get: { appModel.itemAwaitingRemoveLock?.id == item.id },
                set: { if !$0 { appModel.itemAwaitingRemoveLock = nil } }),
            Confirmation(
                title: Confirmation.removeLockTitle,
                message: String(
                    localized: "Nothing in “\(item.title)” can be shown as pages, so it can’t be read here. Removing the lock moves the folder back to the library as it was.",
                    comment: "Confirmation card message about a locked folder with no readable images. The placeholder is the folder's name."),
                confirmTitle: Confirmation.removeLockConfirmTitle)
        ) {
            Task { await appModel.removeLock(item) }
        } artwork: {
            BookCover(style: .pending, cover: nil, isLocked: true).cardArtwork()
        }
    }
}

extension LockedBook {
    /// `books` in `order`, keeping those whose title matches `query`. A locked book's date is
    /// when it was locked; its folder's own date is not kept. `lastRead` comes from the vault's
    /// record (`LockedContentState.lastRead`).
    static func ordered(
        _ books: [LockedBook], by order: LibraryOrder, matching query: String, lastRead: (LockedBookKey) -> Date?
    ) -> [LockedBook] {
        let search = LibrarySearch(query)
        let matching = books.filter { search.matches($0.title) }
        let nameRanks = LibraryOrder.nameRanks(of: matching.map(\.title))
        return order.sorted(Array(matching.enumerated())) { indexed in
            LibrarySortKeys(
                nameRank: nameRanks[indexed.offset], addedRank: indexed.offset,
                date: indexed.element.item.lockedAt,
                lastRead: order.key == .lastRead ? lastRead(indexed.element.key) : nil)
        }.map(\.element)
    }
}

/// Reports items whose manifest cannot be opened. Deleting them is behind a confirmation.
private struct DamagedItemsRow: View {
    let count: Int
    let onDelete: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                description
                Spacer()
                deleteButton
            }
            VStack(alignment: .leading, spacing: 12) {
                description
                deleteButton
            }
        }
        .padding()
        .background(.raisedBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var description: some View {
        Label(
            String(
                localized: "\(count) locked items are damaged and can’t be opened.",
                comment: "Row in the Locked section, beside a delete button. The placeholder is a count, 1 or more."),
            systemImage: "exclamationmark.triangle.fill"
        )
        .symbolRenderingMode(.multicolor)
    }

    private var deleteButton: some View {
        Button(
            String(localized: "Delete Damaged Items…", comment: "Button that asks before deleting locked items whose data is damaged."),
            role: .destructive, action: onDelete)
            .buttonStyle(.bordered)
    }
}
