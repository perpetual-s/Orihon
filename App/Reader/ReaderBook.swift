import Foundation
import OrihonCore

/// Everything the reader needs to open a book. Nothing here assumes the pages are a
/// folder, so books from any store open the same way.
struct ReaderBook: Identifiable, Sendable {
    /// Stable across launches; per-book settings are stored under it.
    let id: String
    let title: String
    let source: any PageSource
    /// Whether the pages come from the vault, so the reader must close and forget them when
    /// the vault locks.
    let isLocked: Bool
}

/// The reader's full-screen cover and the book in it.
struct OpenReader: Identifiable {
    /// The cover's identity, not the book's: going on to the next book changes `book` and keeps
    /// the cover, so the reader does not close to the library and open again.
    let id = UUID()
    var book: ReaderBook
}
