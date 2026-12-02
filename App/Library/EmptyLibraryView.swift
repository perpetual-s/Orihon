import SwiftUI

/// What an empty library folder shows. At the top level it says how to add manga.
struct EmptyLibraryView: View {
    let isTopLevel: Bool

    var body: some View {
        if isTopLevel {
            EmptyState(
                systemImage: "books.vertical",
                title: String(localized: "No manga yet", comment: "Empty state of the library."),
                message: String(
                    localized: "Connect this iPhone to your Mac, select it in the Finder sidebar and open Files. Drag folders of page images onto Orihon; each folder is a book. Then pull down to refresh. Or open Settings and choose Import from Files to copy folders or comic files (PDF, CBZ, EPUB) from another app on this iPhone.",
                    comment: "Empty state of the library. Finder and its sidebar are on the Mac; Files is the tab of that name in Finder's window for the iPhone. Settings is this app's tab and Import from Files its button; use their translations.")
            )
        } else {
            EmptyState(
                systemImage: "folder",
                title: String(localized: "Empty folder", comment: "Empty state of a folder in the library."),
                message: String(localized: "There is nothing to read in this folder.", comment: "Empty state of a folder in the library."))
        }
    }
}

/// What a screen shows when it has nothing to list: a symbol, a short title and one line on
/// what to do. Every empty screen uses it, so they look alike. Both texts are already localized.
struct EmptyState: View {
    let systemImage: String
    let title: String
    let message: String

    @ScaledMetric(relativeTo: .title) private var symbolSize: CGFloat = 40

    /// The title of every search that found nothing.
    static var noResultsTitle: String {
        String(localized: "No Results", comment: "Empty state of a search that found nothing.")
    }

    /// What a search of a folder's listing that found nothing says. `query` is what was typed.
    static func nothingMatches(_ query: String) -> String {
        String(localized: "Nothing here matches “\(query)”.", comment: "Empty state of a search. The placeholder is what was typed.")
    }

    /// A search of a folder's listing that found nothing.
    static func noResults(matching query: String) -> EmptyState {
        EmptyState(systemImage: "magnifyingglass", title: noResultsTitle, message: nothingMatches(query))
    }

    /// The title and message of a folder that can no longer be read, in the library and in the
    /// picker that chooses where to move.
    static var folderUnavailable: EmptyState {
        EmptyState(
            systemImage: "exclamationmark.triangle",
            title: String(localized: "Folder unavailable", comment: "Empty state of a folder that can't be read."),
            message: String(
                localized: "This folder can no longer be read. It may have been moved or deleted.",
                comment: "Empty state of a folder that can't be read."))
    }

    /// A folder with no folders in it, in the pickers that choose where to move.
    static var noFolders: EmptyState {
        EmptyState(
            systemImage: "folder",
            title: String(localized: "No folders", comment: "Empty state of a folder in the sheet that picks where to move."),
            message: String(
                localized: "There are no folders in this one.",
                comment: "Empty state of a folder in the sheet that picks where to move."))
    }

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: symbolSize, weight: .light))
                .foregroundStyle(.secondaryText)
                .padding(.bottom, 4)
            Text(title)
                .font(.title3.weight(.semibold))
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondaryText)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 400)
        .padding(24)
        .accessibilityElement(children: .combine)
    }
}
