import SwiftUI
import UIKit

extension View {
    /// Keeps the system keyboard from learning what is typed into this view's `.searchable` field.
    ///
    /// A query may be the title of a locked book. The keyboard keeps words typed into a field in
    /// its own learned-phrase store, outside the vault and in device backups, and turning off
    /// autocorrection alone does not stop it: in a simulator test the Korean keyboard learned what
    /// was typed into search with autocorrection off, and stopped once spell checking and inline
    /// prediction were off as well. SwiftUI offers no modifier for those two, so this reaches the
    /// search field through its `UISearchController`. If the field cannot be found nothing changes,
    /// and the field behaves as it did before.
    ///
    /// `searchOnDemand` applies it; a listing gets its search field only through that.
    func searchFieldLearnsNothing() -> some View {
        background {
            SearchFieldTraitsSetter()
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
    }
}

/// Sets the traits on the search field of the screen it is placed in: whenever that screen appears
/// or redraws, and again as a field starts being edited or the keyboard is about to come up, which
/// is when the field of a search just opened first exists.
private struct SearchFieldTraitsSetter: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller {
        Controller()
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.applyTraits()
    }

    final class Controller: UIViewController {
        override func loadView() {
            view = UIView(frame: .zero)
            view.isUserInteractionEnabled = false
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            // The search field is made when the search is opened, after this screen appeared, and
            // is focused at once. It gets its traits at the latest as it starts being edited,
            // which happens with a hardware keyboard too, and as the keyboard is about to show.
            // Selector observers are removed by the system when this controller goes away.
            let center = NotificationCenter.default
            center.addObserver(
                self, selector: #selector(fieldWillTakeText), name: UITextField.textDidBeginEditingNotification, object: nil)
            center.addObserver(
                self, selector: #selector(fieldWillTakeText), name: UIResponder.keyboardWillShowNotification, object: nil)
        }

        @objc private func fieldWillTakeText() {
            applyTraits()
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            applyTraits()
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            applyTraits()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            applyTraits()
        }

        func applyTraits() {
            guard let field = searchField else { return }
            KeyboardLearning.turnOff(in: field)
        }

        /// The search field of the nearest view controller above this one that has a search
        /// controller: the screen's own, as SwiftUI installs `.searchable` there.
        private var searchField: UISearchTextField? {
            var responder: UIResponder? = self
            while let current = responder {
                if let controller = current as? UIViewController, let search = controller.navigationItem.searchController {
                    return search.searchBar.searchTextField
                }
                responder = current.next
            }
            return nil
        }
    }
}

/// The traits that keep the system keyboard from learning what is typed into a field: the search
/// field's, and the field a new folder is named in (`LearnsNothingTextField`).
enum KeyboardLearning {
    /// Autocorrection, spell checking and inline prediction off. A field already being typed in
    /// reloads its keyboard, which reads the traits again.
    @MainActor
    static func turnOff(in field: UITextField) {
        guard field.autocorrectionType != .no || field.spellCheckingType != .no || field.inlinePredictionType != .no
        else { return }
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.inlinePredictionType = .no
        if field.isFirstResponder { field.reloadInputViews() }
    }
}
