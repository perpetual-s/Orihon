import OrihonCore
import SwiftUI

/// The folders below a listing that match its search, under one heading after the listing's own
/// matches, in the library's cells and with its long-press menu. A small spinner by the heading
/// says the folders below are still being read.
struct FoldersBelowSection: View {
    let shown: FoldersBelowSearch.Shown
    /// The listing's reading dates, for a shelf's menu.
    let history: ReadingHistory

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Text("In Folders Below", comment: "Heading of search results found in folders inside the folder on screen.")
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                if shown.isReading {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(Text("Searching folders below", comment: "Accessibility label of the spinner by the In Folders Below heading."))
                }
            }
            if !shown.items.isEmpty {
                LibraryCollection {
                    ForEach(shown.items) { item in
                        LibraryItemLink(item: item)
                            .libraryItemMenu(item, history: history)
                    }
                }
            }
            if shown.isCapped {
                note(String(
                    localized: "Showing the first \(FoldersBelowSearch.resultLimit). Type more to narrow the search.",
                    comment: "Under search results in folders below, when there are more. The placeholder is how many are shown (200)."))
            }
            if shown.isCut {
                note(Self.cutNote)
            }
        }
    }

    /// Said whenever a bound of the walk left folders out, here or with No Results.
    static var cutNote: String {
        String(
            localized: "Only the first \(FolderIndex.folderLimit) folders below, up to \(FolderIndex.depthLimit) levels down, were searched.",
            comment: "Under search results. The first placeholder is a number of folders (20,000), the second a number of folder levels (8).")
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondaryText)
    }
}
