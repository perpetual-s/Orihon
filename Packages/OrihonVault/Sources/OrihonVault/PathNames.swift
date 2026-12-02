/// A `/`-separated path taken apart into the names between its slashes, as the file system
/// reads it.
///
/// Cut by Unicode scalar, never by Character: Swift joins a slash and a combining mark that
/// follows it into one Character, which is not equal to "/", so splitting a String at "/" misses
/// that slash while the file system does not. A manifest path such as `../` followed by a name
/// that begins with a combining mark then read as one harmless name. The vault does not depend
/// on OrihonCore, which has the same rule for the library's paths.
enum PathNames {
    /// The names between the slashes of `path`, empty ones included.
    static func of(_ path: String) -> [String] {
        path.unicodeScalars.split(separator: "/", omittingEmptySubsequences: false).map { String(String.UnicodeScalarView($0)) }
    }

    /// `path` without its last name, the directory that holds it; `nil` when it is a single name.
    static func parent(of path: String) -> String? {
        guard let slash = path.unicodeScalars.lastIndex(of: "/") else { return nil }
        return String(path.unicodeScalars[..<slash])
    }
}
