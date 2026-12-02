import SwiftUI

/// How a cell shows while its listing is selecting.
enum SelectionMark {
    case selected
    case unselected
}

/// The round mark of a cell while its listing is selecting: filled with a check when the item is
/// selected, an empty ring when it is not. The cell's button says which to VoiceOver.
struct SelectionCheck: View {
    let mark: SelectionMark
    /// On a cover, which can be any colour, rather than on the page.
    let isOnCover: Bool

    var body: some View {
        Group {
            switch mark {
            case .selected:
                Image(systemName: "checkmark.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.appBackground, .ink)
                    // A ring of the theme's background, so the mark reads on a cover of the
                    // ink's own tone.
                    .background(Circle().fill(.appBackground).padding(-1.5))
            case .unselected:
                Image(systemName: "circle")
                    .foregroundStyle(isOnCover ? AnyShapeStyle(.white) : AnyShapeStyle(.secondaryText))
                    .background {
                        if isOnCover { Circle().fill(.black.opacity(0.25)) }
                    }
                    .shadow(color: .black.opacity(isOnCover ? 0.35 : 0), radius: 2)
            }
        }
        .font(.title2)
        // Legible at every size without covering the cover or crowding a row, like the badges.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityHidden(true)
    }
}

/// The bar a listing shows at its foot while selecting: how many are selected, and Move… and
/// Delete…, both off while nothing is. Locked books and their folders have no Delete…: nothing
/// locked is deleted from a listing (`delete` is `nil`), and they are counted as items, since
/// books and folders are selected together.
struct SelectionBar: View {
    let count: Int
    var countsItems = false
    let move: () -> Void
    var delete: (() -> Void)?

    var body: some View {
        // Side by side, or stacked when large text would not fit.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                countLabel
                Spacer(minLength: 8)
                buttons
            }
            VStack(alignment: .leading, spacing: 10) {
                countLabel
                HStack(spacing: 12) { buttons }
            }
            VStack(alignment: .leading, spacing: 10) {
                countLabel
                buttons
            }
        }
        .buttonStyle(.bordered)
        // A bar stops growing where the system's bars do, and its buttons show their labels in
        // the large content viewer instead: at the largest sizes the bar took over half the
        // closed screen, leaving one row of the listing to select from.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private var countLabel: some View {
        Text(countsItems ? itemsLabel : foldersLabel)
            .font(.headline.monospacedDigit())
            .fixedSize(horizontal: false, vertical: true)
    }

    private var foldersLabel: String {
        count == 0
            ? String(localized: "Select Folders", comment: "Selection bar while nothing is selected yet.")
            : String(localized: "\(count) Folders Selected", comment: "Selection bar. The placeholder is a count, 1 or more.")
    }

    /// Locked books and folders together.
    private var itemsLabel: String {
        count == 0
            ? String(localized: "Select Items", comment: "Selection bar of locked books and folders while nothing is selected yet.")
            : String(localized: "\(count) Items Selected", comment: "Selection bar of locked books and folders. The placeholder is a count, 1 or more.")
    }

    @ViewBuilder
    private var buttons: some View {
        Button("Move…", systemImage: "folder", action: move)
            .disabled(count == 0)
            .accessibilityShowsLargeContentViewer()
        if let delete {
            Button("Delete…", systemImage: "trash", role: .destructive, action: delete)
                .disabled(count == 0)
                .accessibilityShowsLargeContentViewer()
        }
    }
}
