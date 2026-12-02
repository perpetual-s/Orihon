import OrihonCore
import OrihonVault

/// A favorited directory inside a locked folder with books below it. Favorites shows it as one
/// cell, drawn as a shelf with the lock mark, that lists its books; only while the vault is open.
struct LockedShelf: Identifiable {
    let key: LockedBookKey
    let item: VaultItemInfo
    /// Its books, the directory's own pages first, in the vault's order.
    let books: [LockedBook]

    var id: String { BookID.locked(key) }

    var title: String { LockedBook.title(ofItem: item, directory: key.directory) }

    /// The cover of its first book, as a visible shelf shows its first book's.
    func cover(in vault: Vault) -> CoverImage? {
        books.first?.cover(in: vault)
    }

    /// The covers of its next few books, stacked behind the first as a visible shelf's are. Like
    /// every locked cover they are decrypted into memory only and dropped when the vault locks.
    func coversBehind(in vault: Vault) -> [CoverImage] {
        books.dropFirst().prefix(LibraryScanner.coversBehindLimit).compactMap { $0.cover(in: vault) }
    }

    /// The shelf at `key` among the listed books; `nil` when no listed book is in it.
    init?(_ key: LockedBookKey, among books: [LockedBook]) {
        let inside = books.filter { key.contains($0.key) }
        guard let first = inside.first else { return nil }
        self.key = key
        item = first.item
        self.books = inside
    }
}
