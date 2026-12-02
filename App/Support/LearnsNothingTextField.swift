import SwiftUI
import UIKit

/// A one-line text field that keeps the system keyboard from learning what is typed into it, for
/// a name that may be locked later: a folder named here can become a locked title, and the
/// keyboard keeps learned words outside the vault and in device backups.
///
/// SwiftUI's `TextField` can turn off autocorrection only, which does not stop the learning (see
/// `searchFieldLearnsNothing()`), so this is a `UITextField` with every trait set before it first
/// takes text. It takes the keyboard as soon as it is on screen, as the passcode cards' fields do.
struct LearnsNothingTextField: UIViewRepresentable {
    let placeholder: String
    @Binding var text: String
    /// Return on the keyboard.
    let onSubmit: () -> Void

    func makeUIView(context: Context) -> FocusingTextField {
        let field = FocusingTextField()
        field.placeholder = placeholder
        field.accessibilityLabel = placeholder
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.returnKeyType = .done
        field.clearButtonMode = .whileEditing
        KeyboardLearning.turnOff(in: field)
        // A name is not prose: it keeps the quotes and hyphens typed, and nothing typed is
        // offered to Writing Tools or checked for grammar.
        field.smartQuotesType = .no
        field.smartDashesType = .no
        field.writingToolsBehavior = .none
        field.grammarCheckingType = .no
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.textChanged(_:)), for: .editingChanged)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateUIView(_ field: FocusingTextField, context: Context) {
        context.coordinator.parent = self
        // Not while a word is still being composed (Korean, Japanese): setting the text ends it.
        if field.markedTextRange == nil, field.text != text {
            field.text = text
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: FocusingTextField, context: Context) -> CGSize? {
        let natural = uiView.intrinsicContentSize
        return CGSize(width: proposal.width ?? natural.width, height: natural.height)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    @MainActor
    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: LearnsNothingTextField

        init(parent: LearnsNothingTextField) {
            self.parent = parent
        }

        @objc func textChanged(_ field: UITextField) {
            parent.text = field.text ?? ""
        }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            parent.onSubmit()
            return false
        }
    }

    final class FocusingTextField: UITextField {
        private var hasTakenFocus = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, !hasTakenFocus else { return }
            hasTakenFocus = true
            // A turn later, once the card holding it is being presented.
            Task { @MainActor [weak self] in
                self?.becomeFirstResponder()
            }
        }
    }
}
