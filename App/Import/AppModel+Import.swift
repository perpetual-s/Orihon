import Foundation
import OrihonCore
import UIKit

/// Importing what the owner picked in the system's file picker into the library: folders
/// (`FolderImporter`) and comics kept as one file, a PDF, a CBZ or ZIP, or an EPUB, each of which
/// becomes a folder of page images (`ComicFileImporter`). It is the way to add manga on the
/// phone, from another app's files say, since the library itself is kept out of the Files app
/// (see the design).
///
/// An import writes visible folders and touches nothing of the vault, so it shows as the one
/// running operation without holding the vault open: the vault locks at once if the app leaves
/// the foreground meanwhile (`VaultActivity.usesVault`).
extension AppModel {
    /// Imports each picked folder or file into `folder`, a folder of the library, one after
    /// another, then says what was imported and what could not be. Cancelling stops the one being
    /// imported, which leaves nothing of it behind, and those still waiting are not started;
    /// those already imported stay.
    func importPicked(_ picked: [URL], into folder: URL) async {
        guard activity == nil, !picked.isEmpty else { return }
        let documents = documents
        let assertion = BackgroundAssertion(name: "Importing")
        defer { assertion.end() }
        // The screen stays on meanwhile: a large import takes minutes, and once the phone locks
        // itself iOS suspends the app with the copy half done. Only one long operation runs at a
        // time, so it is simply let go again at the end.
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = false }

        importWasCancelled = false
        var imported: [String] = []
        var unconverted = 0
        var failures: [ImportMessages.Failure] = []
        for source in picked where !importWasCancelled {
            let name = source.lastPathComponent
            let report = beginActivity(
                String(localized: "Importing “\(name)”", comment: "Progress while a folder or a comic file is imported. The placeholder is its name; do not call it a folder."),
                usesVault: false, canCancel: true)
            let copy = Self.copy(source, into: folder, library: documents, report: report)
            runningImport = copy
            do {
                let item = try await copy.value
                imported.append(item.name)
                unconverted += item.unconvertedFiles
            } catch is CancellationError {
                importWasCancelled = true
            } catch {
                failures.append(ImportMessages.Failure(name: name, error: error))
            }
            runningImport = nil
        }
        endActivity()
        if !imported.isEmpty { noteLibraryChanged() }
        notice = importWasCancelled
            ? ImportMessages.cancelled(imported: imported, unconverted: unconverted)
            : ImportMessages.finished(imported: imported, unconverted: unconverted, failures: failures)
    }

    /// Stops the import that is running. It stops after the file or page it is on, so the overlay
    /// stays a moment longer, with its button off.
    func cancelImport() {
        guard let runningImport else { return }
        importWasCancelled = true
        runningImport.cancel()
        markActivityCancelling()
    }

    /// Starts one import off the main actor. The picker hands out a folder or a file in another
    /// app's files: it can be read only between the two security-scope calls, and through a
    /// coordinated read, which also lets a file provider bring it up to date first. A folder is
    /// copied, with the comic files in it turned into folders of their pages, and anything else
    /// is read as a comic file, which says so itself if it is not one. The importers look for
    /// cancellation of this task as they go; the coordinated read calls them on this task's own
    /// thread.
    ///
    /// Before that the read may wait, for a file still in iCloud to come down say, where no
    /// importer is running to notice a cancellation: so cancelling the task also cancels the
    /// coordinator, which gives up the wait.
    nonisolated private static func copy(
        _ source: URL, into folder: URL, library: URL, report: @escaping @Sendable (Int, Int) -> Void
    ) -> Task<ImportedItem, any Error> {
        Task.detached(priority: .userInitiated) {
            let isScoped = source.startAccessingSecurityScopedResource()
            defer { if isScoped { source.stopAccessingSecurityScopedResource() } }
            let coordination = Coordination()
            return try await withTaskCancellationHandler {
                var coordinationError: NSError?
                var result: Result<ImportedItem, any Error>?
                coordination.coordinator.coordinate(readingItemAt: source, options: .withoutChanges, error: &coordinationError) { readable in
                    result = Result {
                        // Of the item itself: a link to a folder is not a folder to copy.
                        let isFolder = (try? readable.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                        if isFolder {
                            let made = try FolderImporter().importFolder(
                                at: readable, into: folder, library: library, convertingComicFilesWith: ComicFileImporter()
                            ) {
                                report($0.completedFiles, $0.totalFiles)
                            }
                            return ImportedItem(name: made.folder.lastPathComponent, unconvertedFiles: made.unconvertedFiles.count)
                        }
                        let made = try ComicFileImporter().importFile(at: readable, into: folder, library: library) {
                            report($0.completedFiles, $0.totalFiles)
                        }
                        return ImportedItem(name: made.lastPathComponent, unconvertedFiles: 0)
                    }
                }
                // What the read did is what happened, whatever was cancelled since: an import
                // that was on its last file when Cancel came has placed its folder, and saying
                // that nothing was added would be untrue. The importers throw their own
                // `CancellationError` when they stop early, which comes out of the result too.
                if let result { return try result.get() }
                // The read never ran. A wait that was given up comes back as the coordinator's
                // own error, which is a cancellation and is reported as one.
                try Task.checkCancellation()
                throw coordinationError ?? CocoaError(.fileReadUnknown)
            } onCancel: {
                coordination.coordinator.cancel()
            }
        }
    }
}

/// What one import made: the folder's name in the library, and how many comic files inside it
/// could not be turned into folders of pages and were copied as the files they are.
struct ImportedItem: Sendable {
    let name: String
    let unconvertedFiles: Int
}

/// The coordinator of one import's read, handed to the cancellation handler. Unchecked
/// Sendable: `NSFileCoordinator.cancel()` may be called from any thread, and nothing else of it
/// is used from more than one.
private final class Coordination: @unchecked Sendable {
    let coordinator = NSFileCoordinator()
}

/// What the owner is told when an import ends. The names are those of folders and files outside
/// the library or just added to it, never of anything locked. A picked file and a picked folder
/// are both "items" here: what was a PDF is a folder once it is in the library.
enum ImportMessages {
    struct Failure {
        let name: String
        let error: any Error
    }

    /// What is said when comic files inside an imported folder came as the files they are; `nil`
    /// when none did. `afterFailures` is for the notice whose message is about what could not be
    /// imported: there "inside" alone would read as inside the item that failed, so the sentence
    /// says whose files it means.
    private static func unconvertedNote(_ count: Int, afterFailures: Bool = false) -> String? {
        guard count > 0 else { return nil }
        if afterFailures {
            return String(
                localized: "Inside the imported folders, \(count) comic files couldn’t be imported as books and were copied as they are. Orihon doesn’t show them.",
                comment: "Sentence added to an alert that first says which picked items could not be imported. This sentence is about the other items, the folders that were imported: the placeholder is a count, 1 or more, of PDF, CBZ, EPUB or similar files inside those folders that could not be turned into books (damaged, protected, or a format the app does not read).")
        }
        return String(
            localized: "\(count) comic files inside couldn’t be imported as books and were copied as they are. Orihon doesn’t show them.",
            comment: "Sentence added to an alert after an import of a folder. The placeholder is a count, 1 or more, of PDF, CBZ, EPUB or similar files inside the folder that could not be turned into books (damaged, protected, or a format the app does not read).")
    }

    private static func adding(_ note: String?, to message: String) -> String {
        note.map { Sentences.join(message, $0) } ?? message
    }

    static func cancelled(imported: [String], unconverted: Int) -> AppNotice {
        let message = switch imported.count {
        case 0:
            String(localized: "Nothing was added to the library.", comment: "Alert message after an import was cancelled.")
        case 1:
            String(
                localized: "“\(imported[0])” had already been imported and is in the library.",
                comment: "Alert message after an import was cancelled. The placeholder is the name of a folder or a comic file; do not call it a folder.")
        default:
            String(
                localized: "\(imported.count) items had already been imported and are in the library.",
                comment: "Alert message after an import was cancelled. The placeholder is a count, 2 or more, of folders and comic files.")
        }
        return AppNotice(
            title: String(localized: "Import Cancelled", comment: "Alert title."),
            message: adding(unconvertedNote(unconverted), to: message))
    }

    static func finished(imported: [String], unconverted: Int, failures: [Failure]) -> AppNotice {
        guard let first = failures.first else {
            return AppNotice(
                title: String(localized: "Imported \(imported.count) Items", comment: "Alert title. The placeholder is a count, 1 or more, of folders and comic files."),
                message: adding(
                    unconvertedNote(unconverted),
                    to: imported.count == 1
                        ? String(
                            localized: "“\(imported[0])” is in the library. The original is still where it was.",
                            comment: "Alert message after an import, which copies. The placeholder is the name it has in the library.")
                        : String(
                            localized: "They are in the library. The originals are still where they were.",
                            comment: "Alert message after an import of several folders or comic files, which copies them; do not call them folders.")))
        }
        let picked = imported.count + failures.count
        let title = imported.isEmpty
            ? String(localized: "Couldn’t Import", comment: "Alert title: nothing of what was picked could be imported.")
            : String(
                localized: "Imported \(imported.count) of \(picked) Items",
                comment: "Alert title. The first placeholder is how many were imported, the second how many were picked (2 or more).")
        let others = failures.count - 1
        let firstFailure = String(
            localized: "“\(first.name)”: \(reason(first.error))",
            comment: "Alert message. The first placeholder is the name of a folder or a file, the second one sentence saying what went wrong with it.")
        return AppNotice(
            title: title,
            message: adding(
                unconvertedNote(unconverted, afterFailures: true),
                to: others == 0
                    ? firstFailure
                    : Sentences.join(
                        firstFailure,
                        String(
                            localized: "\(others) others couldn’t be imported either.",
                            comment: "Second sentence of an alert about folders and comic files that couldn't be imported. The placeholder is a count, 1 or more."))))
    }

    private static func reason(_ error: any Error) -> String {
        if let failure = error as? FolderImporter.Failure {
            switch failure {
            case .sourceNotAFolder:
                return String(localized: "It isn’t a folder Orihon can read.", comment: "Why a folder couldn't be imported.")
            case .destinationNotAFolder:
                return destinationGone
            case .overlapsLibrary:
                return String(localized: "It is already part of Orihon’s library.", comment: "Why a folder couldn't be imported.")
            case .nothingToImport:
                return String(localized: "It holds no files.", comment: "Why a folder couldn't be imported.")
            case .notDownloaded:
                return String(
                    localized: "Some of its files are still in iCloud. Download the folder in the Files app, then import it again.",
                    comment: "Why a folder couldn't be imported. Files is Apple's app of that name; use its name in this language.")
            case .tooDeep:
                return String(localized: "Its folders are nested too deeply.", comment: "Why a folder couldn't be imported.")
            }
        }
        if let failure = error as? ComicFileImporter.Failure {
            switch failure {
            case .sourceNotAFile:
                return String(localized: "It isn’t a file Orihon can read.", comment: "Why a file couldn't be imported.")
            case .destinationNotAFolder:
                return destinationGone
            case .notAComicFile:
                return String(localized: "It isn’t a PDF, CBZ, ZIP or EPUB file.", comment: "Why a file couldn't be imported: it is none of the kinds the app reads.")
            case .unreadFormat:
                return String(
                    localized: "Orihon doesn’t read RAR or 7z archives (CBR, CB7). Convert it to CBZ or PDF, then import it again.",
                    comment: "Why a file couldn't be imported. RAR, 7z, CBR, CB7, CBZ and PDF are file formats; keep them as they are.")
            case .damaged:
                return String(localized: "The file is damaged.", comment: "Why a file couldn't be imported.")
            case .passwordProtected:
                return String(localized: "It is protected by a password.", comment: "Why a file couldn't be imported. A password on the file itself, not this app's passcode.")
            case .unsupportedCompression:
                return String(localized: "It is compressed in a way Orihon doesn’t read.", comment: "Why an archive couldn't be imported.")
            case .partOfSplitArchive:
                return String(localized: "It is one part of an archive split across several files.", comment: "Why an archive couldn't be imported.")
            case .nothingToImport:
                return String(localized: "It holds no page images.", comment: "Why a comic file couldn't be imported.")
            case .previousPDFStillStopping:
                return String(
                    localized: "A PDF whose import was cancelled is still stopping. Try again in a moment; if this keeps happening, close Orihon and open it again.",
                    comment: "Why a PDF couldn't be imported: an earlier, cancelled PDF import has not finished stopping. It usually ends by itself within a moment.")
            }
        }
        if (error as? CocoaError)?.code == .fileWriteOutOfSpace || (error as? POSIXError)?.code == .ENOSPC {
            return String(localized: "There isn’t enough free space.", comment: "Why a folder or a file couldn't be imported.")
        }
        if (error as? POSIXError)?.code == .ENOMEM {
            return String(localized: "There isn’t enough memory for one of its pages.", comment: "Why a PDF couldn't be imported: a page is too large to draw in the memory there is.")
        }
        return String(localized: "Orihon couldn’t import it.", comment: "Why a folder or a file couldn't be imported, when nothing more is known.")
    }

    private static var destinationGone: String {
        String(localized: "The folder to import into is no longer in the library.", comment: "Why a folder or a file couldn't be imported.")
    }
}
