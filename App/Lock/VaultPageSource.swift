import CoreGraphics
import Foundation
import OrihonCore
import OrihonVault

/// The pages of a locked book, decrypted from the vault one at a time, in memory only.
///
/// Page sizes come from the item's manifest, so measuring pages (which the reader does for every
/// page when a book opens) decrypts nothing. Reads fail once the vault locks.
struct VaultPageSource: PageSource {
    let vault: Vault
    let itemID: UUID
    let pages: [VaultFileInfo]

    var pageCount: Int { pages.count }

    func data(forPage index: Int) throws -> Data {
        guard pages.indices.contains(index) else {
            throw PageSourceError.pageOutOfRange(index: index, pageCount: pageCount)
        }
        return try vault.data(forFile: pages[index].index, inItem: itemID)
    }

    func pixelSize(ofPage index: Int) -> CGSize? {
        guard pages.indices.contains(index),
              let width = pages[index].pixelWidth, let height = pages[index].pixelHeight,
              width > 0, height > 0 else { return nil }
        return CGSize(width: width, height: height)
    }
}

/// One book inside a locked item, as the library lists it.
struct LockedBook: Identifiable {
    let item: VaultItemInfo
    let book: VaultBookInfo
    /// How many books the item holds; removing the lock unlocks all of them. Stored because
    /// `VaultItemInfo.books` regroups every file each time it is read.
    let itemBookCount: Int
    /// The locked folder the owner sees the book in, and what it is called there: where it was
    /// locked, or where they moved it since (`LockedFolders`).
    let place: LockedBookPlace

    /// Where the book is in the vault: what its settings and favorite are kept under in the record.
    var key: LockedBookKey {
        LockedBookKey(itemID: item.id, directory: book.relativeDirectory)
    }

    /// The book's ID while the vault is open, for the reader and the settings store, which send
    /// it to the vault's record. It holds the directory's name, so it is never written anywhere.
    var id: String {
        BookID.locked(key)
    }

    /// The names of the locked folders the book lies in, then its own, so two chapters of one
    /// series never share a title: what a list shows that does not show the folders themselves
    /// (Favorites, Recent, a search), and the reader.
    var title: String {
        place.pathNames.joined(separator: " › ")
    }

    /// The book's own name, for a listing of the folder it lies in.
    var name: String { place.name }

    /// The same book, shown at `place`; unchanged for `nil`.
    func shown(at place: LockedBookPlace?) -> LockedBook {
        guard let place, place != self.place else { return self }
        return LockedBook(item: item, book: book, itemBookCount: itemBookCount, place: place)
    }

    /// The item title, followed by the sub-folder path, for a shelf inside a locked folder as it
    /// was locked (`LockedShelf`, a favorite kept by its directory in the vault).
    static func title(ofItem item: VaultItemInfo, directory: String) -> String {
        guard !directory.isEmpty else { return item.title }
        return ([item.title] + PathNames.of(directory)).joined(separator: " › ")
    }

    func pageSource(in vault: Vault) -> VaultPageSource {
        VaultPageSource(vault: vault, itemID: item.id, pages: book.pages)
    }

    /// The book for the reader, which closes it and forgets its pages when the vault locks.
    func readerBook(in vault: Vault) -> ReaderBook {
        ReaderBook(id: id, title: title, source: pageSource(in: vault), isLocked: true)
    }

    /// The first page, cached only under the item's ID and the file's index.
    func cover(in vault: Vault) -> CoverImage? {
        guard let first = book.pages.first else { return nil }
        return CoverImage(
            cacheKey: CoverKey.lockedFile(itemID: item.id, fileIndex: first.index),
            source: VaultPageSource(vault: vault, itemID: item.id, pages: [first])
        )
    }

    /// Every book of every item, items in the vault's order and books in natural folder order,
    /// each shown where `arrangement` has it. `grouped` is each item with its books, grouped by
    /// the caller once.
    static func all(in grouped: [(item: VaultItemInfo, books: [VaultBookInfo])], arrangement: LockedArrangement) -> [LockedBook] {
        grouped.flatMap { item, books in
            books.map { book in
                let key = LockedBookKey(itemID: item.id, directory: book.relativeDirectory)
                return LockedBook(
                    item: item, book: book, itemBookCount: books.count,
                    place: arrangement.place(of: key) ?? .asLocked(key, itemTitle: item.title))
            }
        }
    }
}
