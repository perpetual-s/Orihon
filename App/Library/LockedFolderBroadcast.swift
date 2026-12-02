import Foundation

/// Something that lists folders and must forget one the moment it is locked.
@MainActor
protocol LockedFolderListener: AnyObject {
    /// The folder at `relativePath` below Documents is now locked: drop it and everything below
    /// it, before any rescan.
    func folderWasLocked(atPath relativePath: String)
}

/// Tells every folder listing that exists, on either tab, visible or not, that a folder was
/// locked. A listing open in another tab would otherwise keep the locked folder's name and cover
/// on screen until it next rescanned, and a view that is not on screen may not rescan at all.
@MainActor
final class LockedFolderBroadcast {
    static let shared = LockedFolderBroadcast()

    private struct WeakListener {
        weak var listener: (any LockedFolderListener)?
    }

    /// Held weakly: a listing goes away with its screen.
    private var listeners: [ObjectIdentifier: WeakListener] = [:]

    private init() {}

    func add(_ listener: any LockedFolderListener) {
        listeners[ObjectIdentifier(listener)] = WeakListener(listener: listener)
    }

    func folderWasLocked(atPath relativePath: String) {
        listeners = listeners.filter { $0.value.listener != nil }
        for entry in listeners.values {
            entry.listener?.folderWasLocked(atPath: relativePath)
        }
    }
}
