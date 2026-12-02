/// How far into a book the reader is, for the library: "Page 5 of 12".
public struct ReadingProgress: Equatable, Sendable {
    /// The page the reader was last on, counted from 1.
    public let page: Int
    public let pageCount: Int

    /// `nil` for a book that was never opened (it has no saved settings, or they are marked
    /// unread) or has no pages. A book opened and left on its first page is on page 1. A saved
    /// page past the end, as when pages were removed since, counts as the last page.
    public init?(settings: BookSettings?, pageCount: Int) {
        guard let settings, !settings.isUnread, pageCount > 0 else { return nil }
        page = min(max(settings.lastPage, 0), pageCount - 1) + 1
        self.pageCount = pageCount
    }
}
