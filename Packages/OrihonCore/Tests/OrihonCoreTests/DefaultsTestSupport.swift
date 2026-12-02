import Foundation
import Testing

/// A private UserDefaults suite that is wiped when the test ends.
final class ScratchDefaults {
    let defaults: UserDefaults
    private let suiteName = "orihon.tests." + UUID().uuidString

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suiteName))
    }

    /// The keys this suite itself holds, without the system's global defaults, each exactly as it
    /// is stored. Read through Objective-C: a Swift dictionary would hold two keys that differ only
    /// in spelling (composed and decomposed Hangul) as one, and a test would not see a duplicate.
    var keys: [String] {
        let stored = defaults.perform(NSSelectorFromString("persistentDomainForName:"), with: suiteName)?
            .takeUnretainedValue() as? NSDictionary
        return (stored?.allKeys.compactMap { $0 as? String } ?? []).sorted()
    }

    /// Stores `settings` under exactly `key`, in whichever spelling it is given, as a build
    /// before keys had one spelling did.
    func store(_ settings: some Encodable, underKey key: String) throws {
        defaults.set(try PropertyListEncoder().encode(settings), forKey: key)
    }

    deinit {
        defaults.removePersistentDomain(forName: suiteName)
    }
}
