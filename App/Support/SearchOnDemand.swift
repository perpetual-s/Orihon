import SwiftUI

extension View {
    /// Search for a listing that takes no room until it is asked for: `SearchButton` in the
    /// toolbar opens the field where the title is, and closing it gives the title back.
    ///
    /// The field exists only while it is in use. The system's own ways to keep one out of the way
    /// did not fit: a drawer that hides on scrolling stays open at the top of a list once it has
    /// been used, and the search the system folds into a toolbar button opens, in the side bar the
    /// open iPhone Duo has, as a field that runs off the screen with no way to close it (iOS 27.2
    /// simulator).
    ///
    /// This is the one way a listing gets a search field, so the two things every such field
    /// owes the lock hold everywhere: the keyboard learns nothing typed into it, and when the
    /// vault locks the query is cleared and the field closed, because a query can be a locked
    /// title.
    func searchOnDemand(text: Binding<String>, isPresented: Binding<Bool>, prompt: LocalizedStringKey) -> some View {
        modifier(SearchOnDemand(text: text, isPresented: isPresented, prompt: prompt))
    }
}

/// The toolbar button that opens a listing's search. Dimmed while the field is open.
struct SearchButton: View {
    let text: String
    @Binding var isPresented: Bool

    var body: some View {
        Button("Search", systemImage: "magnifyingglass") { isPresented = true }
            .disabled(SearchOnDemand.showsField(text: text, isPresented: isPresented))
    }
}

private struct SearchOnDemand: ViewModifier {
    @Binding var text: String
    @Binding var isPresented: Bool
    let prompt: LocalizedStringKey

    /// The field stays while there is a query, so a filtered list always shows what filters it.
    static func showsField(text: String, isPresented: Bool) -> Bool {
        isPresented || !text.isEmpty
    }

    func body(content: Content) -> some View {
        content
            // In a background of its own, so the field coming and going leaves the listing, its
            // scroll position and its cells as they are.
            .background {
                if Self.showsField(text: text, isPresented: isPresented) {
                    Color.clear
                        .searchable(
                            text: $text, isPresented: $isPresented,
                            placement: .navigationBarDrawer(displayMode: .always), prompt: prompt)
                        // Folder names are not words to correct.
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }
            }
            .searchFieldLearnsNothing()
            .onReceive(NotificationCenter.default.publisher(for: .vaultDidLock)) { _ in
                text = ""
                isPresented = false
            }
    }
}
