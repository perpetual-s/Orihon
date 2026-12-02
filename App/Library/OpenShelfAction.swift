import OrihonCore
import SwiftUI

/// Browses into a shelf on the current tab's own navigation stack. Each tab sets it, so a shelf
/// opened from Favorites stays on the Favorites tab, as a `NavigationLink` would.
struct OpenShelfAction {
    let open: @MainActor (LibraryEntry) -> Void

    @MainActor
    func callAsFunction(_ shelf: LibraryEntry) {
        open(shelf)
    }
}

extension EnvironmentValues {
    /// Does nothing outside a tab's navigation stack.
    @Entry var openShelf = OpenShelfAction { _ in }
}
