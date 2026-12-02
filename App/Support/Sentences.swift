import Foundation

/// Putting complete, already localized sentences one after the other. A message whose second
/// sentence is there only sometimes ("One other folder couldn’t be moved either.") is built from
/// whole sentences, never from fragments, so each language keeps its own word order; what lies
/// between two sentences differs too (a space in English and Korean, nothing in Japanese and
/// Chinese), so that is localized as well.
enum Sentences {
    static func join(_ first: String, _ second: String) -> String {
        String(
            localized: "\(first) \(second)",
            comment: "Two complete sentences, one after the other. Keep the space only if this language puts one between sentences.")
    }
}
