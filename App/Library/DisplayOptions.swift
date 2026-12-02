import OrihonCore
import SwiftUI

/// Covers in a grid, or one compact row per book or shelf.
enum LibraryLayout: String {
    case grid
    case list
}

extension EnvironmentValues {
    /// How the cells below lay themselves out; set once per screen.
    @Entry var libraryLayout = LibraryLayout.grid
}

/// The UserDefaults keys of the display choices. Each is global, one per kind of list and never
/// per folder, so no folder name can end up in a key.
enum DisplayPreferenceKey {
    /// Grid or list, for the Library tab, every shelf and Favorites alike.
    static let layout = "display.layout"
    /// The order of the Library tab and every shelf.
    static let libraryOrder = "display.libraryOrder"
    /// Favorites keeps its own order, by default the order they were added in.
    static let favoritesOrder = "display.favoritesOrder"
    /// The colour theme (`ThemeSettings`); absent for Automatic.
    static let theme = "display.theme"
}

/// What a library listing's ··· menu offers to do with its folder, after the view options.
struct FolderMenuActions {
    /// Starts choosing items to move or delete; `nil` while the listing has none that can be.
    let select: (() -> Void)?
    /// Opens the card that names a new folder in the listing's folder; `nil` while the folder
    /// cannot be read.
    let newFolder: (() -> Void)?
    /// Opens the picker that imports folders into the listing's folder, for a shelf; `nil` for
    /// the top of the library, whose import is in Settings.
    let importIntoFolder: (() -> Void)?
}

/// The toolbar menu that switches grid and list and picks the order, like the Files app's, and in
/// a library listing then offers what can be done with the folder.
struct DisplayOptionsMenu: View {
    @Binding var layout: LibraryLayout
    @Binding var order: LibraryOrder
    /// The orders this list offers, in menu order; with none, the menu only switches grid and
    /// list.
    let keys: [LibraryOrder.Key]
    /// `nil` for a list that is not a folder (Favorites, Recent).
    let folderActions: FolderMenuActions?

    /// Grid and list only, for a list whose order is fixed (Recent's, newest first).
    init(layout: Binding<LibraryLayout>) {
        self.init(layout: layout, order: .constant(.libraryDefault), keys: [])
    }

    init(layout: Binding<LibraryLayout>, order: Binding<LibraryOrder>, keys: [LibraryOrder.Key], folderActions: FolderMenuActions? = nil) {
        _layout = layout
        _order = order
        self.keys = keys
        self.folderActions = folderActions
    }

    var body: some View {
        Menu {
            Picker(selection: $layout) {
                Label {
                    Text("Grid", comment: "View option: books as a grid of covers.")
                } icon: {
                    Image(systemName: "square.grid.2x2")
                }
                .tag(LibraryLayout.grid)
                Label {
                    Text("List", comment: "View option: books as a list of rows.")
                } icon: {
                    Image(systemName: "list.bullet")
                }
                .tag(LibraryLayout.list)
            } label: {
                Text("View", comment: "Label of the grid-or-list choice in the view options menu.")
            }
            .pickerStyle(.palette)
            if !keys.isEmpty {
                Picker(selection: key) {
                    ForEach(keys, id: \.self) { key in
                        Text(key.title).tag(key)
                    }
                } label: {
                    Text("Sort By", comment: "Heading of the sort choices in the view options menu.")
                }
                .pickerStyle(.inline)
                Picker(selection: $order.ascending) {
                    ForEach(order.key.directions, id: \.self) { ascending in
                        Text(order.key.title(ascending: ascending)).tag(ascending)
                    }
                } label: {
                    Text("Order", comment: "Heading of the sort direction choices in the view options menu.")
                }
                .pickerStyle(.inline)
            }
            if let folderActions {
                Section {
                    Button("Select", systemImage: "checkmark.circle") { folderActions.select?() }
                        .disabled(folderActions.select == nil)
                    Button("New Folder…", systemImage: "folder.badge.plus") { folderActions.newFolder?() }
                        .disabled(folderActions.newFolder == nil)
                    if let importIntoFolder = folderActions.importIntoFolder {
                        Button(
                            String(localized: "Import into This Folder…", comment: "Menu item: imports folders and comic files picked in the Files app into the folder on screen."),
                            systemImage: "square.and.arrow.down", action: importIntoFolder)
                    }
                }
            }
        } label: {
            Label(
                folderActions == nil
                    ? String(localized: "View Options", comment: "Accessibility label of the ··· button that opens the view options menu.")
                    : String(
                        localized: "View Options and Actions",
                        comment: "Accessibility label of the ··· button that opens the menu of view options and actions such as Select and New Folder."),
                systemImage: "ellipsis")
        }
    }

    /// Picking a different key starts it in its natural direction: names from A, dates from
    /// newest.
    private var key: Binding<LibraryOrder.Key> {
        Binding(
            get: { order.key },
            set: { newKey in
                if newKey != order.key { order = LibraryOrder(key: newKey) }
            })
    }
}

private extension LibraryOrder.Key {
    var title: LocalizedStringResource {
        switch self {
        case .name: LocalizedStringResource("Name", comment: "Sort choice: by the folder's name.")
        case .date: LocalizedStringResource("Date", comment: "Sort choice: by the date the folder was last changed.")
        case .lastRead:
            // Its own key: the Recent tab's title has the same English words and another job.
            LocalizedStringResource("sort.recentlyRead", defaultValue: "Recently Read", comment: "Sort choice: by when a book was last read.")
        case .added: LocalizedStringResource("Order Added", comment: "Sort choice in Favorites: in the order the favorites were added.")
        }
    }

    /// The two directions, the one this key starts in first.
    var directions: [Bool] {
        [defaultAscending, !defaultAscending]
    }

    func title(ascending: Bool) -> LocalizedStringResource {
        switch self {
        case .name:
            ascending
                ? LocalizedStringResource("A to Z", comment: "Sort direction for names: alphabetical.")
                : LocalizedStringResource("Z to A", comment: "Sort direction for names: reverse alphabetical.")
        case .date, .lastRead, .added:
            ascending
                ? LocalizedStringResource("Oldest First", comment: "Sort direction for dates.")
                : LocalizedStringResource("Newest First", comment: "Sort direction for dates.")
        }
    }
}
