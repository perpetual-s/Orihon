import SwiftUI
import UniformTypeIdentifiers

/// What the system's file picker offers for an import: folders, and comics kept as one file
/// (`AppModel.importPicked`).
enum ImportPicker {
    /// Folders, and any file. What a picked file is, is told from its content when it is
    /// imported, and a file that is not a comic says so then: narrowing the picker to types
    /// would grey out files the importer can read. No system type names a CBZ, so one is typed
    /// by its extension where the place it lies in types by extension, and not where a file
    /// provider goes by the kind of content it was told, nor when the file has another
    /// extension or none (an independent review, 2026-11-28; not tried on a device). RAR and 7z
    /// files can be picked too, and picking one says that Orihon does not read the format.
    static let contentTypes: [UTType] = [.folder, .data]
}

extension View {
    /// The picker for an import, the same from Settings and from a shelf's menu. `onPick` is
    /// given what was picked, folders and files together, when anything was.
    func importPicker(isPresented: Binding<Bool>, onPick: @escaping ([URL]) -> Void) -> some View {
        fileImporter(isPresented: isPresented, allowedContentTypes: ImportPicker.contentTypes, allowsMultipleSelection: true) { result in
            guard case .success(let picked) = result, !picked.isEmpty else { return }
            onPick(picked)
        }
    }
}
