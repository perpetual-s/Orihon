import Foundation
import Testing
@testable import OrihonCore

/// A library folder and, beside it, somewhere else to pick files from.
func importPlaces(in root: URL) throws -> (library: URL, elsewhere: URL) {
    let library = root.appendingPathComponent("Documents", isDirectory: true)
    let elsewhere = root.appendingPathComponent("Other App", isDirectory: true)
    try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
    return (library, elsewhere)
}

/// Every regular file below `root` by its path, hidden ones included, with its bytes; a folder
/// holding nothing as its path with a trailing slash; a link as its path with "@".
func fileTree(_ root: URL) throws -> [String: Data] {
    var found: [String: Data] = [:]
    for path in try FileManager.default.subpathsOfDirectory(atPath: root.path) {
        let url = root.appendingPathComponent(path)
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey])
        if values.isSymbolicLink == true {
            found[path + "@"] = Data()
        } else if values.isRegularFile == true {
            found[path] = try Data(contentsOf: url)
        } else if values.isDirectory == true, try FileManager.default.contentsOfDirectory(atPath: url.path).isEmpty {
            found[path + "/"] = Data()
        }
    }
    return found
}

/// The names directly in `folder`, hidden ones included, sorted.
func storedNames(in folder: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
}

/// Imports `data`, written as `fileName` somewhere outside the library, into the library's top.
func importComicFile(
    _ data: Data, named fileName: String, in root: URL, into destination: URL? = nil,
    progress: ((ComicFileImporter.Progress) -> Void)? = nil
) throws -> URL {
    let (library, elsewhere) = try importPlaces(in: root)
    let source = elsewhere.appendingPathComponent(fileName)
    try data.write(to: source)
    return try ComicFileImporter().importFile(at: source, into: destination ?? library, library: library, progress: progress)
}

/// What `work` gives, run on a thread of its own, or `nil` when it has not finished within
/// `seconds`: for a test of something that must not take long, which then fails instead of
/// hanging when it does. The thread is left to finish by itself.
func finishing<T: Sendable>(within seconds: TimeInterval, _ work: @escaping @Sendable () throws -> T) throws -> T? {
    let box = FinishingBox<T>()
    Thread {
        box.result = Result { try work() }
        box.done.signal()
    }.start()
    guard box.done.wait(timeout: .now() + seconds) == .success else { return nil }
    return try box.result!.get()
}

/// `finishing`'s result, written by its thread before it signals and read only after.
private final class FinishingBox<T: Sendable>: @unchecked Sendable {
    let done = DispatchSemaphore(value: 0)
    var result: Result<T, any Error>?
}

/// The failure importing `data` ends in, or `nil` when it imports; and in either case, that
/// nothing but what it imported is left in the library, the staging folder included.
func comicFileFailure(_ data: Data, named fileName: String = "Book.cbz", in root: URL) -> ComicFileImporter.Failure? {
    let library = root.appendingPathComponent("Documents", isDirectory: true)
    do {
        _ = try importComicFile(data, named: fileName, in: root)
        return nil
    } catch let failure as ComicFileImporter.Failure {
        #expect((try? storedNames(in: library)) == [], "an import that failed left something in the library")
        return failure
    } catch {
        Issue.record("not a typed failure: \(error)")
        return nil
    }
}
