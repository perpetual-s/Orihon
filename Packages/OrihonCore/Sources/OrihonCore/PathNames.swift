/// A `/`-separated path taken apart into the names between its slashes, as the file system
/// reads it.
///
/// A path is cut at every slash by Unicode scalar, never by Character. Swift joins a slash and a
/// combining mark that follows it into one Character, which is not equal to "/", so
/// `split(separator: "/")`, `hasPrefix("Folder/")` and `lastIndex(of: "/")` on a String all miss
/// that slash, while the file system, which reads bytes, does not. A folder whose name begins
/// with a combining mark then passed for part of its parent's name, and every rule applied name
/// by name skipped a level: whether a folder lies inside the one just locked, whether a folder on
/// the way is a symbolic link, whether a name is `..`. Every place that takes a path apart goes
/// through here, and every place that takes a fixed prefix off a name or path (`folder:`,
/// `file:`, `book.`) uses `removingPrefix`, since the last character of a prefix joins a mark
/// after it in the same way.
public enum PathNames {
    /// The names between the slashes of `path`, empty ones included: `""` is one empty name,
    /// and a leading, trailing or doubled slash gives an empty name.
    public static func of(_ path: String) -> [String] {
        path.unicodeScalars.split(separator: "/", omittingEmptySubsequences: false).map { String(String.UnicodeScalarView($0)) }
    }

    /// `path` without its last name, the folder that holds it; `nil` when it is a single name.
    public static func parent(of path: String) -> String? {
        guard let slash = path.unicodeScalars.lastIndex(of: "/") else { return nil }
        return String(path.unicodeScalars[..<slash])
    }

    /// `path` taken relative to `folder`: `""` for the folder itself, the names below it joined
    /// for anything inside it, and `nil` when `path` is neither. Names are compared as Swift
    /// compares strings, so a composed and a decomposed spelling are the same name, and name by
    /// name, so "Vol 1" does not hold "Vol 10".
    public static func path(_ path: String, below folder: String) -> String? {
        let names = of(path), folderNames = of(folder)
        guard names.count >= folderNames.count, zip(names, folderNames).allSatisfy({ $0 == $1 }) else { return nil }
        return names.dropFirst(folderNames.count).joined(separator: "/")
    }
}

extension String {
    /// This string without `prefix` at its start, matched and cut by Unicode scalar; `nil` when
    /// it does not start with it. `hasPrefix("folder:")` is false for `folder:` followed by a
    /// name that begins with a combining mark, because the colon and the mark are one Character:
    /// an ID or key naming such a folder then read as no ID at all, and whatever was meant to
    /// find it (a lock taking the folder's settings, a purge of its covers) passed it by.
    func removingPrefix(_ prefix: String) -> String? {
        let scalars = unicodeScalars, prefixScalars = prefix.unicodeScalars
        guard scalars.starts(with: prefixScalars) else { return nil }
        return String(scalars.dropFirst(prefixScalars.count))
    }
}
