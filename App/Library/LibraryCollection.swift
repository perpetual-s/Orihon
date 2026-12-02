import SwiftUI

/// Lays out library cells as the screen's layout asks: a grid of covers, or a list of rows.
/// Both are lazy, so a folder of thousands builds only the cells on screen.
struct LibraryCollection<Content: View>: View {
    @ViewBuilder let content: () -> Content

    @Environment(\.libraryLayout) private var layout

    private static var gridColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 140, maximum: 200), spacing: 20, alignment: .top)]
    }

    var body: some View {
        switch layout {
        case .grid:
            LazyVGrid(columns: Self.gridColumns, spacing: 24, content: content)
                .buttonStyle(.plain)
        case .list:
            LazyVStack(alignment: .leading, spacing: 0, content: content)
                .buttonStyle(.plain)
        }
    }
}
