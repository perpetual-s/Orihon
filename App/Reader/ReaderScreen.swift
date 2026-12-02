import SwiftUI
import OrihonCore

/// The UIKit reader for SwiftUI, meant to be presented full screen.
struct ReaderScreen: View {
    let book: ReaderBook
    let onClose: () -> Void
    /// Called each time the book's last screen comes on screen.
    let onShowsLastScreen: () -> Void
    /// Called when a forward turn is asked on the last screen, where there is no page to turn to.
    let onAsksPastLastScreen: () -> Void

    var body: some View {
        ReaderControllerRepresentable(
            book: book, onClose: onClose, onShowsLastScreen: onShowsLastScreen, onAsksPastLastScreen: onAsksPastLastScreen)
            // Another book gets a reader of its own, in the same place on screen.
            .id(book.id)
            .ignoresSafeArea()
            .background(.black)
            .statusBarHidden()
            .persistentSystemOverlays(.hidden)
    }
}

private struct ReaderControllerRepresentable: UIViewControllerRepresentable {
    let book: ReaderBook
    let onClose: () -> Void
    let onShowsLastScreen: () -> Void
    let onAsksPastLastScreen: () -> Void

    func makeUIViewController(context: Context) -> ReaderViewController {
        ReaderViewController(
            book: book, store: BookSettingsStore(), onClose: onClose,
            onShowsLastScreen: onShowsLastScreen, onAsksPastLastScreen: onAsksPastLastScreen)
    }

    func updateUIViewController(_ controller: ReaderViewController, context: Context) {}
}
