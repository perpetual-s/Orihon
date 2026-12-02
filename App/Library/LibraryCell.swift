import OrihonCore
import SwiftUI

/// A book or shelf in a library list: its cover, its title, and one line saying how far the
/// book has been read, how many pages it has, or how many items the shelf holds. A grid shows it
/// as a cover with the title under it, a list as one compact row (`LibraryRow`).
struct LibraryCell: View {
    enum Kind: Equatable {
        /// `progress` is `nil` for a book never opened.
        case book(pageCount: Int, progress: ReadingProgress?, binding: ReadingDirection)
        case shelf(itemCount: Int)
        /// Not read yet: a blank cover and an empty line, the same size as the rest.
        case pending
        /// The folder could not be read.
        case unavailable
    }

    let title: String
    let kind: Kind
    let cover: CoverImage?
    /// For a shelf, the covers of the next few books in it, shown stacked behind `cover`.
    var coversBehind: [CoverImage] = []
    var isFavorite = false
    var isLocked = false
    /// While the listing is selecting, whether this item is selected; `nil` otherwise.
    var selection: SelectionMark?

    @Environment(\.libraryLayout) private var layout
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        switch layout {
        case .grid:
            tile
        case .list:
            LibraryRow(
                title: title, detail: detail, coverStyle: coverStyle, cover: cover, coversBehind: coversBehind,
                isFavorite: isFavorite, isLocked: isLocked, selection: selection)
        }
    }

    private var tile: some View {
        VStack(alignment: .leading, spacing: 6) {
            BookCover(
                style: coverStyle, cover: cover, coversBehind: coversBehind, isFavorite: isFavorite, isLocked: isLocked,
                selection: selection
            )
            .padding(.bottom, 2)
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                // At accessibility sizes two lines hold only a word or two; the whole title wraps.
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                // A title too long for two lines keeps its end: the folder's own name after a
                // path ("Series › Vol 3"), or a volume's number after a long series name.
                .truncationMode(.middle)
            // An item not read yet keeps the line's height, so nothing shifts when it is.
            Text(detail ?? Self.placeholderDetail)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondaryText)
                .opacity(detail == nil ? 0 : 1)
                .accessibilityHidden(detail == nil)
        }
        .accessibilityElement(children: .combine)
    }

    private var coverStyle: BookCover.Style {
        switch kind {
        case .book(_, let progress, let binding): .book(binding: binding, isInProgress: progress != nil)
        case .shelf: .shelf
        case .pending, .unavailable: .pending
        }
    }

    /// `nil` while the item is not read yet.
    private var detail: String? {
        switch kind {
        case .book(_, let progress?, _):
            // Its own key, apart from the reader's spoken "Page 5 of 12": under a cover in a grid
            // of five on the open screen, a whole sentence in Korean, Japanese or Chinese ran to
            // two lines, so those languages write it short ("5/12페이지").
            String(
                localized: "cell.pageOf",
                defaultValue: "Page \(progress.page) of \(progress.pageCount)",
                comment: "Under a book's cover, as short as this language allows: where the reader left off. The first placeholder is the page, the second how many pages the book has.")
        case .book(let pageCount, nil, _):
            Self.pageCount(pageCount)
        case .shelf(let itemCount):
            String(
                localized: "\(itemCount) items",
                comment: "Under a folder's cover: how many books and folders are in it. The placeholder is a count, 1 or more.")
        case .pending:
            nil
        case .unavailable:
            String(localized: "Can’t be read", comment: "Under a cover whose folder can't be read or holds nothing that can be shown as pages.")
        }
    }

    private static func pageCount(_ count: Int) -> String {
        String(localized: "\(count) pages", comment: "Under the cover of a book never opened: how many pages it has. The placeholder is a count, 1 or more.")
    }

    /// Takes the detail line's place, invisibly, until the item is read: a line of this
    /// language's text, so the height is the same as the line that replaces it.
    static var placeholderDetail: String { pageCount(1) }
}

extension LibraryCell {
    /// A visible book or shelf. `entry` is `nil` until it is read; `settings` are the book's
    /// saved settings, `nil` if never opened.
    init(
        item: LibraryItem, entry: LibraryEntry?, isUnavailable: Bool, settings: BookSettings?, isFavorite: Bool,
        selection: SelectionMark? = nil
    ) {
        let kind: Kind = switch entry?.kind {
        case .book(let pageCount)?:
            .book(
                pageCount: pageCount,
                progress: ReadingProgress(settings: settings, pageCount: pageCount),
                binding: settings?.direction ?? .rightToLeft)
        case .shelf(let itemCount)?:
            .shelf(itemCount: itemCount)
        case nil:
            isUnavailable ? .unavailable : .pending
        }
        self.init(
            title: item.title, kind: kind, cover: entry?.coverURL.map(CoverImage.file),
            coversBehind: entry?.coversBehind.map(CoverImage.file) ?? [], isFavorite: isFavorite, selection: selection)
    }
}
