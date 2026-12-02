import SwiftUI

/// The small window the app asks its questions in: a card sized to what it holds, with Cancel and
/// one confirming button. A passcode is typed on one and an action is confirmed on one
/// (`confirmationCard`), so every question looks and behaves alike. A full-height sheet for a
/// single field covered the whole library, and the system's confirmation popover came out too
/// narrow for its own title on the iPhone Duo's open screen.
///
/// On a wide window it is a small centered card; on a narrow one, a short sheet at the bottom.
struct ActionCard<Artwork: View, Content: View>: View {
    let title: String
    let confirmTitle: String
    /// The confirming button in red, for what cannot be got back.
    var confirmIsDestructive = false
    var isWorking = false
    var canConfirm = true
    /// Whether a touch outside the card or a pull down closes it, as Cancel does. Off while a
    /// passcode is being typed or checked.
    var closesOnTouchOutside = false
    /// Whether the card scrolls when it is taller than the window, as a question with a cover
    /// and a long message is at the largest text sizes, where its confirming button was cut off
    /// below the screen. Only for a card with no text field (`confirmationCard`): a passcode
    /// card is left as it was, since a keyboard coming up could switch it between the two
    /// layouts and take the field's focus.
    var scrollsWhenTall = false
    let onCancel: () -> Void
    let onConfirm: () -> Void
    /// What the question is about, above the title; a passcode card has none.
    @ViewBuilder let artwork: Artwork
    @ViewBuilder let content: Content

    /// Measured, so the narrow-window sheet is exactly as tall as the card.
    @State private var cardHeight: CGFloat = 240

    var body: some View {
        Group {
            if scrollsWhenTall {
                // The card as it is whenever it fits, so only a card too tall for the window
                // changes. Its height is still measured whole, so the sheet asks for all of it.
                ViewThatFits(in: .vertical) {
                    card
                    ScrollView { card }
                        .scrollBounceBehavior(.basedOnSize)
                }
            } else {
                card
            }
        }
        .presentationSizing(.fitted)
        .presentationDetents([.height(cardHeight)])
        // The theme's raised surface, opaque. Left to the system, a card is a translucent sheet
        // that takes its tone from whatever is behind it: over dark covers its secondary text
        // measured 2.5:1 (found in review, 2026-11-28), on a surface no contrast check covers.
        .presentationBackground(.raisedBackground)
        .interactiveDismissDisabled(!closesOnTouchOutside)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(spacing: 14) {
                artwork
                Text(title)
                    .font(.headline)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            content
            // Side by side, or stacked when large text would break the words.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { buttons }
                VStack(spacing: 12) { buttons }
            }
            .controlSize(.large)
        }
        .padding(24)
        .frame(idealWidth: 340)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardHeight = $0 }
    }

    @ViewBuilder
    private var buttons: some View {
        let canPress = canConfirm && !isWorking
        Button(role: .cancel, action: onCancel) {
            Text("Cancel").fixedSize().frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .disabled(isWorking)

        Button(action: onConfirm) {
            Group {
                if isWorking {
                    ProgressView()
                        .tint(ThemeColor.appBackground)
                } else {
                    Text(confirmTitle).fixedSize()
                }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        // Named, not left to inherit: `.tint(nil)` gives the asset catalog's accent, not the
        // theme's ink.
        .tint(confirmIsDestructive ? AnyShapeStyle(.red) : AnyShapeStyle(.ink))
        // The fill is the tint, the theme's ink, so the label takes the theme's background;
        // white would vanish on a light ink. On red it is white. Disabled, the system's own
        // colours apply.
        .foregroundStyle(canPress ? (confirmIsDestructive ? AnyShapeStyle(.white) : AnyShapeStyle(.appBackground)) : AnyShapeStyle(.secondary))
        .disabled(!canPress)
    }
}

extension ActionCard where Artwork == EmptyView {
    /// A card with no artwork, as the passcode cards are.
    init(
        title: String, confirmTitle: String, isWorking: Bool, canConfirm: Bool,
        onCancel: @escaping () -> Void, onConfirm: @escaping () -> Void, @ViewBuilder content: () -> Content
    ) {
        self.init(
            title: title, confirmTitle: confirmTitle, isWorking: isWorking, canConfirm: canConfirm,
            onCancel: onCancel, onConfirm: onConfirm, artwork: { EmptyView() }, content: content)
    }
}
