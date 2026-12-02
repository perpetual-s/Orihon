import SwiftUI

/// The Orihon wordmark from `docs/brand`, in the theme's ink: ink, or paper in dark appearance,
/// under Automatic. It stands in for the visible title, so it reads as "Orihon".
///
/// Where it stands in a navigation bar's large title (the library), the bar keeps the view as it
/// was first drawn, so whoever puts it there must make it anew when its colour changes
/// (`LibraryView`, `WordmarkInk`).
struct Wordmark: View {
    var body: some View {
        Image(.wordmark)
            .resizable()
            .scaledToFit()
            .foregroundStyle(.ink)
            .accessibilityLabel(Text(verbatim: "Orihon"))
            .accessibilityAddTraits(.isHeader)
    }
}
