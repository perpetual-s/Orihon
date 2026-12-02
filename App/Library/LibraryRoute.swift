import OrihonCore

/// A page on the Library tab's stack: a visible shelf, or a folder of the locked books'
/// arrangement (`LockedArrangement`) by its path.
///
/// A locked folder's path is made of locked names, so a route holding one exists in memory only,
/// on the stack, which nothing saves: the vault locking pops every one (`AppModel.lockVault()`),
/// and a page whose folder is gone is popped as the arrangement changes
/// (`AppModel.closeGoneLockedFolders()`). A locked folder is pushed only from the Locked section,
/// at the top of the library, or from another locked folder's page, so a stack holds either
/// visible shelves or locked folders.
enum LibraryRoute: Hashable {
    case shelf(LibraryEntry)
    case lockedFolder(String)

    var lockedFolder: String? {
        if case .lockedFolder(let path) = self { path } else { nil }
    }
}
