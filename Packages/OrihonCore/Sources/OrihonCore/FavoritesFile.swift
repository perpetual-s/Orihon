import Foundation

/// The favorites as a file the owner can keep: `Orihon Favorites.txt` at the top of Documents,
/// where Finder shows it beside the folders. Favorites live in the app (`FavoritesStore`); this
/// file is written only when the owner exports and read only when they import, so favorites can
/// follow the folders to a fresh install.
///
/// It is plain text, one favorite a line: the folder's path below Documents, `/`-separated, in the
/// order the favorites were added. There is no header and no comment syntax, since any line could
/// be a folder's name. The owner may edit it by hand.
///
/// It lists visible folders only and must never name a locked one: favorites of locked folders
/// are not written to it, and when a folder is locked its lines are taken out
/// (`removePaths(atOrBelow:in:)`), because the file sits where Finder and a backup can read it.
public enum FavoritesFile {
    public static let name = "Orihon Favorites.txt"

    /// The largest file read. A list of favorites is a few kilobytes; anything far larger is not
    /// one, and reading it whole would only stall the import.
    public static let maximumBytes = 1_048_576

    public enum ReadError: Error, Equatable {
        /// Larger than `maximumBytes`.
        case tooLarge
        /// Neither UTF-8 nor UTF-16 with a byte-order mark, or text with a NUL in it.
        case notText
    }

    public static func url(in documents: URL) -> URL {
        documents.appendingPathComponent(name, isDirectory: false)
    }

    // MARK: Text

    /// The file's text for `paths`, in order: composed Unicode, so the names read the same on any
    /// system, one a line. A path that could not be read back (it is not a listable folder path,
    /// or holds a line break) is left out.
    public static func text(listing paths: [String]) -> String {
        var seen = Set<String>()
        let lines = paths.filter { isListablePath($0) && seen.insert($0).inserted }
        return lines.map { $0.precomposedStringWithCanonicalMapping + "\n" }.joined()
    }

    /// The folder paths `text` lists, in order, each once. Blank lines are skipped, and so is any
    /// line that cannot be a folder the library shows: a path that climbs (`..`) or is absolute
    /// would reach outside Documents, and hidden names and `__MACOSX` are never listed.
    public static func paths(in text: String) -> [String] {
        var seen = Set<String>()
        return Lines(text).lines.map(\.content).filter { isListablePath($0) && seen.insert($0).inserted }
    }

    /// `text` without the lines naming the folder at `folder` or anything inside it, for when
    /// that folder is locked; `nil` when it names none. Every other line is kept exactly as it
    /// was, the owner's own included, each with its own line ending, and so is a byte-order
    /// mark. Names are compared as the lock compares them (`BookID.isPath`), so a composed and a
    /// decomposed spelling are the same folder. Lines are found exactly as `paths(in:)` finds
    /// them: a line import would read as a folder is a line this takes out.
    public static func text(_ text: String, withoutPathsAtOrBelow folder: String) -> String? {
        var parsed = Lines(text)
        let countBefore = parsed.lines.count
        parsed.lines.removeAll { BookID.isPath($0.content, atOrBelow: folder) }
        return parsed.lines.count == countBefore ? nil : parsed.text
    }

    /// A file's text as its lines, each with the line ending that followed it, so putting them
    /// back together gives the text back exactly.
    ///
    /// Every kind of line break ends a line: line feed, carriage return (alone, as old Mac
    /// editors wrote, or before a line feed, as Windows does), and the Unicode separators. Cut by
    /// Unicode scalar: Swift reads a carriage return and line feed as one character. A
    /// byte-order mark, as some editors put first, is not part of the first line's name.
    private struct Lines {
        var hasByteOrderMark = false
        var lines: [(content: String, ending: String)] = []

        private static let byteOrderMark: Unicode.Scalar = "\u{FEFF}"
        private static let lineBreaks: Set<Unicode.Scalar> = ["\n", "\r", "\u{0B}", "\u{0C}", "\u{85}", "\u{2028}", "\u{2029}"]

        init(_ text: String) {
            var scalars = Substring.UnicodeScalarView(text.unicodeScalars)
            if scalars.first == Self.byteOrderMark {
                hasByteOrderMark = true
                scalars = scalars.dropFirst()
            }
            var content = String.UnicodeScalarView()
            var index = scalars.startIndex
            while index < scalars.endIndex {
                let scalar = scalars[index]
                index = scalars.index(after: index)
                guard Self.lineBreaks.contains(scalar) else {
                    content.append(scalar)
                    continue
                }
                var ending = String(scalar)
                if scalar == "\r", index < scalars.endIndex, scalars[index] == "\n" {
                    ending += "\n"
                    index = scalars.index(after: index)
                }
                lines.append((String(content), ending))
                content = String.UnicodeScalarView()
            }
            // What follows the last line break; empty when the text ends with one.
            if !content.isEmpty { lines.append((String(content), "")) }
        }

        var text: String {
            (hasByteOrderMark ? String(Self.byteOrderMark) : "") + lines.map { $0.content + $0.ending }.joined()
        }
    }

    private static func isListablePath(_ path: String) -> Bool {
        guard !path.isEmpty, !path.contains(where: \.isNewline) else { return false }
        return PathNames.of(path).allSatisfy { component in
            !component.isEmpty && !component.hasPrefix(".") && component != "__MACOSX"
        }
    }

    // MARK: The file

    /// Writes the file for `paths`, replacing one already there. The write is atomic: the old
    /// file stays whole if it fails.
    public static func write(_ paths: [String], in documents: URL) throws {
        try Data(text(listing: paths).utf8).write(to: url(in: documents), options: .atomic)
    }

    /// The paths the file lists; `nil` when there is no file.
    public static func read(in documents: URL) throws -> [String]? {
        try contents(in: documents).map { paths(in: $0.text) }
    }

    /// Takes the folder at `folder`, and everything inside it, out of the file: called when that
    /// folder is locked. Does nothing when there is no file or it names none of them. The file
    /// is written back in the encoding it was in. If the rewritten file cannot be saved, the
    /// file is deleted instead, since a list that names a locked folder must not stay; throws
    /// only when neither could be done, so the caller can say so. A file that is too large or
    /// not text is not a list of favorites this app would read, and is left alone.
    public static func removePaths(atOrBelow folder: String, in documents: URL) throws {
        try removePaths(atOrBelow: folder, in: documents) { data, file in
            try data.write(to: file, options: .atomic)
        }
    }

    /// As above, saving through `save`, so a test can make the save fail.
    static func removePaths(atOrBelow folder: String, in documents: URL, save: (Data, URL) throws -> Void) throws {
        let file = url(in: documents)
        guard let contents = try? contents(in: documents),
              let cleaned = text(contents.text, withoutPathsAtOrBelow: folder) else { return }
        do {
            try save(contents.encoding.data(for: cleaned), file)
        } catch {
            try FileManager.default.removeItem(at: file)
        }
    }

    /// How a file's bytes are text. UTF-8 is what the app writes and most editors save; UTF-16
    /// with its byte-order mark is what some editors on Windows save as "Unicode".
    private enum Encoding {
        case utf8
        case utf16(littleEndian: Bool)

        func data(for text: String) -> Data {
            switch self {
            case .utf8:
                Data(text.utf8)
            case .utf16(let littleEndian):
                // With the mark the file began with, which decoding took off.
                Data(littleEndian ? [0xFF, 0xFE] : [0xFE, 0xFF])
                    + (text.data(using: littleEndian ? .utf16LittleEndian : .utf16BigEndian) ?? Data())
            }
        }
    }

    private static func contents(in documents: URL) throws -> (text: String, encoding: Encoding)? {
        let file = url(in: documents)
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true else { return nil }
        guard (values.fileSize ?? 0) <= maximumBytes else { throw ReadError.tooLarge }
        let data = try Data(contentsOf: file)
        for (mark, littleEndian) in [([0xFF, 0xFE] as [UInt8], true), ([0xFE, 0xFF], false)] where data.starts(with: mark) {
            let body = data.dropFirst(mark.count)
            guard let text = String(data: body, encoding: littleEndian ? .utf16LittleEndian : .utf16BigEndian),
                  isText(text) else { throw ReadError.notText }
            return (text, .utf16(littleEndian: littleEndian))
        }
        // Checked as UTF-8, then decoded so that a byte-order mark stays in the text and goes
        // back into the file with it.
        guard String(data: data, encoding: .utf8) != nil else { throw ReadError.notText }
        let text = String(decoding: data, as: UTF8.self)
        guard isText(text) else { throw ReadError.notText }
        return (text, .utf8)
    }

    /// No file name holds a NUL, and UTF-16 saved without its byte-order mark is valid UTF-8
    /// with a NUL after every Latin letter: read as it stands, it would be a list of names
    /// that are in no library, and the owner would be told folders are missing instead of that
    /// the file cannot be read.
    private static func isText(_ text: String) -> Bool {
        !text.unicodeScalars.contains("\0")
    }
}
