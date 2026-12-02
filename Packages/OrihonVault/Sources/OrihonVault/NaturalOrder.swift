import Foundation

/// Finder-style ordering ("2.png" before "10.png") made total, so sorting is deterministic.
enum NaturalOrder {
    /// `localizedStandardCompare`, with a code-point tie-break for names it considers equal.
    static func precedes(_ lhs: String, _ rhs: String) -> Bool {
        switch lhs.localizedStandardCompare(rhs) {
        case .orderedAscending: true
        case .orderedDescending: false
        case .orderedSame: lhs < rhs
        }
    }

    /// Compares `/`-separated paths component by component, so `Chapter 2/…` sorts before
    /// `Chapter 10/…` and a directory's contents stay together relative to its siblings.
    static func pathPrecedes(_ lhs: String, _ rhs: String) -> Bool {
        let left = PathNames.of(lhs)
        let right = PathNames.of(rhs)
        for (a, b) in zip(left, right) where a != b {
            return precedes(a, b)
        }
        return left.count < right.count
    }
}
