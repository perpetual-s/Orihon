import SwiftUI

/// What the app asks before an action that touches many books or cannot be undone. Every text is
/// already localized.
struct Confirmation {
    let title: String
    let message: String
    /// The confirming button's words: the action's own name.
    let confirmTitle: String
    /// Red, for what cannot be got back.
    var isDestructive = false

    /// The title of both cards that ask before a lock is removed.
    static var removeLockTitle: String {
        String(localized: "Remove the Lock?", comment: "Confirmation card title before a locked folder is decrypted back into the library.")
    }

    /// Their confirming button, which has the name of the menu item that asks.
    static var removeLockConfirmTitle: String {
        String(localized: "Remove Lock", comment: "Menu item and button: decrypts a locked folder back into the library.")
    }

    /// The confirming button of every card that asks before something is deleted for good.
    static var deleteConfirmTitle: String {
        String(localized: "Delete", comment: "Red button of a card that asks before something is deleted for good.")
    }
}

extension View {
    /// Asks `confirmation` on a card before `onConfirm` runs, with `artwork` above the title:
    /// the cover of the book or shelf the question is about (`cardArtwork()`), or a `CardSymbol`
    /// where it is about no one book. Cancel, a touch outside the card and a pull down all close
    /// it without doing anything.
    func confirmationCard<Artwork: View>(
        isPresented: Binding<Bool>, _ confirmation: Confirmation,
        onConfirm: @escaping () -> Void, @ViewBuilder artwork: @escaping () -> Artwork
    ) -> some View {
        sheet(isPresented: isPresented) {
            ConfirmationCard(
                confirmation: confirmation, close: { isPresented.wrappedValue = false },
                onConfirm: onConfirm, artwork: artwork)
        }
    }

    /// As `confirmationCard(isPresented:)`, for a question that depends on something worked out
    /// when it is asked. The card keeps that value while it closes, so its words and artwork do
    /// not change on the way out.
    func confirmationCard<Item: Identifiable, Artwork: View>(
        item: Binding<Item?>, _ confirmation: @escaping (Item) -> Confirmation,
        onConfirm: @escaping (Item) -> Void, @ViewBuilder artwork: @escaping (Item) -> Artwork
    ) -> some View {
        sheet(item: item) { asked in
            ConfirmationCard(
                confirmation: confirmation(asked), close: { item.wrappedValue = nil },
                onConfirm: { onConfirm(asked) }, artwork: { artwork(asked) })
        }
    }
}

private struct ConfirmationCard<Artwork: View>: View {
    let confirmation: Confirmation
    let close: () -> Void
    let onConfirm: () -> Void
    let artwork: () -> Artwork

    /// Set by the first press of the confirming button. The card takes a moment to leave, and a
    /// second press in that moment must not run the action again: removing a lock twice would
    /// report a failure for a folder the first press had already given back.
    @State private var hasConfirmed = false

    var body: some View {
        ActionCard(
            title: confirmation.title, confirmTitle: confirmation.confirmTitle,
            confirmIsDestructive: confirmation.isDestructive, closesOnTouchOutside: true,
            scrollsWhenTall: true,
            onCancel: close,
            onConfirm: {
                guard !hasConfirmed else { return }
                hasConfirmed = true
                close()
                onConfirm()
            },
            artwork: artwork
        ) {
            Text(confirmation.message)
                .font(.subheadline)
                .foregroundStyle(.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
    }
}

extension BookCover {
    /// At the size a card shows the book or shelf its question is about. The title names it, so
    /// the picture is not read out.
    func cardArtwork() -> some View {
        frame(width: 68)
            .accessibilityHidden(true)
    }
}

/// A card's artwork where its question is about no one book: what will happen, as a symbol on a
/// soft disc.
struct CardSymbol: View {
    let systemImage: String
    /// Red, with a destructive confirmation.
    var isDestructive = false

    var body: some View {
        let tone = isDestructive ? AnyShapeStyle(.red) : AnyShapeStyle(.ink)
        Image(systemName: systemImage)
            .font(.title2.weight(.semibold))
            .foregroundStyle(tone)
            .frame(width: 60, height: 60)
            .background(tone.opacity(0.12), in: Circle())
            .accessibilityHidden(true)
    }
}
