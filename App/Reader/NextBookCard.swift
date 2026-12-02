import OrihonCore
import SwiftUI

extension View {
    /// The card offering the next book at the end of the open one (`AppModel.nextBookOffer`): its
    /// cover as the library draws it, its name, and the page it opens at, with Cancel and Open. A
    /// touch outside the card cancels it, and the reader stays where it was. If the book cannot be
    /// opened after all, a notice over the reader says so and the reader stays.
    func nextBookCard() -> some View {
        modifier(NextBookCard())
    }
}

private struct NextBookCard: ViewModifier {
    @Environment(AppModel.self) private var appModel

    func body(content: Content) -> some View {
        content
            .alert(
                appModel.nextBookFailure?.title ?? "",
                isPresented: Binding(get: { appModel.nextBookFailure != nil }, set: { if !$0 { appModel.nextBookFailure = nil } }),
                presenting: appModel.nextBookFailure
            ) { _ in
                Button("OK", role: .cancel) {}
            } message: { failure in
                Text(failure.message)
            }
            .confirmationCard(item: Bindable(appModel).nextBookOffer) { offer in
                Confirmation(
                    title: String(
                        localized: "Read “\(offer.name)” Next?",
                        comment: "Title of the card offered at the end of a book. The placeholder is the next book's name."),
                    message: place(of: offer),
                    confirmTitle: String(localized: "Open", comment: "Button of the card offered at the end of a book: opens the next book."))
            } onConfirm: { offer in
                appModel.openNextBook(offer)
            } artwork: { offer in
                BookCover(
                    style: .book(binding: offer.settings?.direction ?? .rightToLeft, isInProgress: offer.progress != nil),
                    cover: offer.cover, isLocked: offer.isLocked
                ).cardArtwork()
            }
    }

    /// Where the book opens: its saved place, or its first page if it was never opened.
    private func place(of offer: NextBookOffer) -> String {
        guard let progress = offer.progress else {
            return String(
                localized: "Starts at page 1 of \(offer.pageCount).",
                comment: "On the card offered at the end of a book, for a next book never opened. The placeholder is how many pages it has.")
        }
        return String(
            localized: "Continues from page \(progress.page) of \(progress.pageCount).",
            comment: "On the card offered at the end of a book. The first placeholder is the page it was left on, the second how many pages it has.")
    }
}

private extension NextBookOffer {
    var progress: ReadingProgress? {
        ReadingProgress(settings: settings, pageCount: pageCount)
    }
}
