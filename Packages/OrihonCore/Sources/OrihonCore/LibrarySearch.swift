import Foundation

/// Filtering a list by name as the reader types.
///
/// A name matches when it contains every word of the query, ignoring case, accents and
/// full- or half-width forms (`ｶﾌｪ` finds `カフェ`). Names copied from older Mac disks often store
/// Hangul and accented letters decomposed, while the keyboard types them composed; both sides are
/// brought to the same form first, so the two spellings find each other. Kana keep their voicing
/// marks (`か` does not find `が`).
///
/// Hangul is matched the way it is typed (`HangulTyping`), so results do not vanish while a
/// syllable is being composed:
/// - the syllable being typed, the last of the query, matches what it can still become: `하`
///   finds `한` and `하늘`, `고` finds `과`;
/// - its final may instead be the next syllable's initial: `간` finds `가나` as well as `간장`;
/// - a lone consonant matches any syllable starting with it, so consonants alone match by
///   initials: `ㄱㄴ` finds `가나` and `고난`; a double consonant counts as its two consonants,
///   so `ㄳ` finds `고사` as `ㄱㅅ` does.
/// Every syllable before the last is finished and matched as it is, and so is the last once a
/// space follows it.
public struct LibrarySearch: Sendable {
    /// A name in the form `matches(key:)` compares, worked out once per name so that filtering
    /// thousands of names per keystroke stays cheap.
    public struct Key: Sendable {
        /// The folded, composed name.
        fileprivate let scalars: [UInt32]
        /// Each scalar's initial consonant (`HangulTyping.initial(of:)`).
        fileprivate let initials: [UInt8]
    }

    /// The query's words in comparable form; empty when the query is blank.
    private let terms: [Term]

    public init(_ query: String) {
        let words = query.split(whereSeparator: \.isWhitespace)
        // The keyboard finishes a syllable when a space is typed after it.
        let lastIsBeingTyped = !(query.last?.isWhitespace ?? true)
        terms = words.indices.map { index in
            Term(Self.comparableForm(of: String(words[index])), isBeingTyped: lastIsBeingTyped && index == words.count - 1)
        }
    }

    /// True when the query is blank: every name matches and the list shows unfiltered.
    public var isEmpty: Bool { terms.isEmpty }

    public static func key(for name: String) -> Key {
        let scalars = comparableForm(of: name).unicodeScalars.map(\.value)
        return Key(scalars: scalars, initials: scalars.map(HangulTyping.initial(of:)))
    }

    /// Whether a name, given by its `key(for:)`, matches.
    public func matches(key: Key) -> Bool {
        terms.allSatisfy { $0.isFound(in: key) }
    }

    /// Whether `name` matches; for one-off checks of a few names.
    public func matches(_ name: String) -> Bool {
        isEmpty || matches(key: Self.key(for: name))
    }

    /// Folded, then composed (NFC), so a literal comparison treats canonically equal spellings
    /// as equal.
    private static func comparableForm(of text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .precomposedStringWithCanonicalMapping
    }
}

/// One word of a query, as a run of characters each name position must match in turn.
private struct Term: Sendable {
    private enum Unit: Sendable {
        /// This character and no other.
        case scalar(UInt32)
        /// A lone consonant: itself, or any character starting with it.
        case initial(UInt32, UInt8)
        /// A lone double consonant such as ㄳ: itself, or two characters starting with its two
        /// consonants in turn. Never both: a character holding the cluster has no initial.
        case cluster(UInt32, first: UInt8, second: UInt8)
        /// The syllable being typed: one it can still become, or `kept` followed by a character
        /// starting with `movedInitial`.
        case open(initial: UInt8, vowels: UInt32, finals: UInt32, kept: UInt32?, movedInitial: UInt8)
    }

    private let units: [Unit]
    /// A name position can start a match only if it holds `firstScalar` or starts with
    /// `firstInitial`; checked in one tight loop before anything else, since filtering runs over
    /// thousands of names on every keystroke, in debug builds too.
    private let firstScalar: UInt32
    private let firstInitial: UInt8

    /// Matches no name position, as an initial (`HangulTyping.noInitial` marks positions without
    /// one) or as a scalar (beyond Unicode).
    private static let unmatchableInitial: UInt8 = HangulTyping.noInitial - 1
    private static let unmatchableScalar = UInt32.max

    init(_ word: String, isBeingTyped: Bool) {
        let scalars = word.unicodeScalars.map(\.value)
        let units = Self.units(of: scalars, isBeingTyped: isBeingTyped)
        self.units = units
        switch units.first {
        case .scalar(let scalar)?:
            (firstScalar, firstInitial) = (scalar, Self.unmatchableInitial)
        case .initial(let scalar, let initial)?, .cluster(let scalar, let initial, _)?:
            (firstScalar, firstInitial) = (scalar, initial)
        case .open(let initial, _, _, _, _)?:
            // Whatever it becomes, and the syllable that keeps part of it, start with its initial.
            (firstScalar, firstInitial) = (Self.unmatchableScalar, initial)
        case nil:
            (firstScalar, firstInitial) = (Self.unmatchableScalar, Self.unmatchableInitial)
        }
    }

    private static func units(of scalars: [UInt32], isBeingTyped: Bool) -> [Unit] {
        scalars.indices.map { index in
            let scalar = scalars[index]
            if let syllable = HangulTyping.Syllable(scalar) {
                guard isBeingTyped, index == scalars.count - 1 else { return .scalar(scalar) }
                let split = HangulTyping.split(final: syllable.final)
                return .open(
                    initial: syllable.initial,
                    vowels: HangulTyping.vowelsReachable(from: syllable.vowel),
                    finals: HangulTyping.finalsReachable(from: syllable.final),
                    kept: split.map { HangulTyping.Syllable(initial: syllable.initial, vowel: syllable.vowel, final: $0.kept).scalar },
                    movedInitial: split?.movedInitial ?? HangulTyping.noInitial)
            }
            if let cluster = HangulTyping.clusterInitials(of: scalar) {
                return .cluster(scalar, first: cluster.first, second: cluster.second)
            }
            let initial = HangulTyping.initial(of: scalar)
            return initial == HangulTyping.noInitial ? .scalar(scalar) : .initial(scalar, initial)
        }
    }

    func isFound(in key: LibrarySearch.Key) -> Bool {
        let count = key.scalars.count
        // Each unit takes at least one position, a cluster's two initials take two.
        guard !units.isEmpty, units.count <= count else { return units.isEmpty }
        let lastStart = count - units.count
        let firstScalar = firstScalar
        let firstInitial = firstInitial
        return key.scalars.withUnsafeBufferPointer { scalars in
            key.initials.withUnsafeBufferPointer { initials in
                var start = 0
                while start <= lastStart {
                    if scalars[start] == firstScalar || initials[start] == firstInitial,
                       matches(at: start, scalars, initials) {
                        return true
                    }
                    start += 1
                }
                return false
            }
        }
    }

    private func matches(at start: Int, _ scalars: UnsafeBufferPointer<UInt32>, _ initials: UnsafeBufferPointer<UInt8>) -> Bool {
        var position = start
        for unit in units {
            guard position < scalars.count else { return false }
            let scalar = scalars[position]
            switch unit {
            case .scalar(let wanted):
                guard scalar == wanted else { return false }
            case .initial(let wanted, let initial):
                guard scalar == wanted || initials[position] == initial else { return false }
            case .cluster(let wanted, let first, let second):
                if scalar != wanted {
                    guard initials[position] == first, position + 1 < scalars.count,
                          initials[position + 1] == second else { return false }
                    position += 1
                }
            case .open(let initial, let vowels, let finals, let kept, let movedInitial):
                // Always the last unit, so either way the word is found or not here.
                if let syllable = HangulTyping.Syllable(scalar), syllable.initial == initial,
                   vowels & (1 << syllable.vowel) != 0, finals & (1 << syllable.final) != 0 {
                    return true
                }
                return scalar == kept && position + 1 < scalars.count && initials[position + 1] == movedInitial
            }
            position += 1
        }
        return true
    }
}
