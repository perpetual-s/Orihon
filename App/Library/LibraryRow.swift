import SwiftUI

/// A book or shelf as one row of a list, for scrolling through many quickly: a small cover, the
/// title, and under it the same line the grid shows. A favorite's star and a locked book's lock
/// sit at the end of the row, where they stay legible at this size; a book in progress keeps
/// its ribbon on the small cover.
struct LibraryRow: View {
    let title: String
    /// `nil` while the item is not read yet.
    let detail: String?
    let coverStyle: BookCover.Style
    let cover: CoverImage?
    var coversBehind: [CoverImage] = []
    let isFavorite: Bool
    let isLocked: Bool
    /// While the listing is selecting, whether this item is selected; `nil` otherwise. The mark
    /// leads the row, where Mail and Files put it.
    var selection: SelectionMark?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.displayScale) private var displayScale
    @ScaledMetric(relativeTo: .body) private var coverWidth: CGFloat = 36
    /// The selection mark's column, as wide as the mark at the largest size it is drawn.
    @ScaledMetric(relativeTo: .title2) private var markWidth: CGFloat = 28

    private static let spacing: CGFloat = 14

    var body: some View {
        HStack(spacing: Self.spacing) {
            if let selection {
                SelectionCheck(mark: selection, isOnCover: false)
                    .frame(width: shownMarkWidth)
            }
            BookCover(style: coverStyle, cover: cover, coversBehind: coversBehind, isCompact: true)
                // Grows with the text, but stays a preview.
                .frame(width: min(coverWidth, 60))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    // Keeps the end, as the grid does (`LibraryCell`).
                    .truncationMode(.middle)
                Text(detail ?? LibraryCell.placeholderDetail)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondaryText)
                    .opacity(detail == nil ? 0 : 1)
                    .accessibilityHidden(detail == nil)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            marks
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) {
            // Under the text only, as system lists draw it.
            Rectangle()
                .fill(Color(uiColor: .separator))
                .frame(height: 1 / displayScale)
                .padding(.leading, (selection == nil ? 0 : shownMarkWidth + Self.spacing) + min(coverWidth, 60) + Self.spacing)
        }
        .accessibilityElement(children: .combine)
    }

    /// The mark stops growing at its largest size (`SelectionCheck`), and so does its column.
    private var shownMarkWidth: CGFloat {
        min(markWidth, 36)
    }

    @ViewBuilder
    private var marks: some View {
        if isFavorite || isLocked {
            HStack(spacing: 6) {
                if isLocked {
                    Image(systemName: "lock.fill").accessibilityLabel(BookCover.lockedLabel)
                }
                if isFavorite {
                    Image(systemName: "star.fill").accessibilityLabel(BookCover.favoriteLabel)
                }
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.ink)
            // Legible at every size without crowding a wrapped title, like the cover badges.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
    }
}
