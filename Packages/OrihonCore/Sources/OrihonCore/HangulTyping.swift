import Foundation

/// How Hangul looks in a text field while it is typed on the two-set keyboard, for search that
/// keeps finding a name as it is being typed.
///
/// A syllable is assembled in place: ㅎ, then 하, then 한. A vowel typed next can join the last
/// one (고 + ㅏ is 과), a consonant typed next can join the last final (안 + ㅈ is 앉), and a vowel
/// typed after a final takes that final as its own initial (간 + ㅏ is 가나). Unicode composes a
/// syllable arithmetically from an initial (19), a vowel (21) and an optional final (27).
enum HangulTyping {
    private static let syllableBase: UInt32 = 0xAC00
    private static let syllableEnd: UInt32 = 0xD7A3
    private static let vowelCount: UInt32 = 21
    private static let finalCount: UInt32 = 28

    /// A precomposed syllable's parts: initial 0..<19, vowel 0..<21, final 0..<28 (0 is none).
    struct Syllable: Equatable {
        let initial: UInt8
        let vowel: UInt8
        let final: UInt8

        init?(_ scalar: UInt32) {
            guard scalar >= HangulTyping.syllableBase, scalar <= HangulTyping.syllableEnd else { return nil }
            let index = scalar - HangulTyping.syllableBase
            initial = UInt8(index / (HangulTyping.vowelCount * HangulTyping.finalCount))
            vowel = UInt8(index % (HangulTyping.vowelCount * HangulTyping.finalCount) / HangulTyping.finalCount)
            final = UInt8(index % HangulTyping.finalCount)
        }

        init(initial: UInt8, vowel: UInt8, final: UInt8) {
            self.initial = initial
            self.vowel = vowel
            self.final = final
        }

        var scalar: UInt32 {
            HangulTyping.syllableBase
                + (UInt32(initial) * HangulTyping.vowelCount + UInt32(vowel)) * HangulTyping.finalCount + UInt32(final)
        }
    }

    /// No initial consonant, in `initial(of:)`'s tables.
    static let noInitial: UInt8 = .max

    /// The initial consonant a character starts with: a syllable's, a lone consonant's as the
    /// keyboard shows it (compatibility jamo, ㄱ), or a conjoining initial's (ᄀ). `noInitial` for
    /// anything else, double finals such as ㄳ included, which never start a syllable.
    static func initial(of scalar: UInt32) -> UInt8 {
        if let syllable = Syllable(scalar) { return syllable.initial }
        if scalar >= 0x1100, scalar <= 0x1112 { return UInt8(scalar - 0x1100) }
        if scalar >= 0x3131, scalar <= 0x314E { return compatibilityInitials[Int(scalar - 0x3131)] }
        return noInitial
    }

    /// Initial index of each compatibility consonant ㄱ (U+3131) to ㅎ (U+314E).
    private static let compatibilityInitials: [UInt8] = {
        let x = noInitial
        //    ㄱ ㄲ ㄳ ㄴ ㄵ ㄶ ㄷ ㄸ ㄹ ㄺ ㄻ ㄼ ㄽ ㄾ ㄿ ㅀ ㅁ ㅂ ㅃ ㅄ ㅅ ㅆ ㅇ ㅈ ㅉ ㅊ ㅋ ㅌ ㅍ ㅎ
        return [0, 1, x, 2, x, x, 3, 4, 5, x, x, x, x, x, x, x, 6, 7, 8, x, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18]
    }()

    /// The two initials a lone double consonant stands for when initials are searched: ㄳ is ㄱ
    /// then ㅅ, ㅄ is ㅂ then ㅅ. `nil` for anything else. The iOS two-set keyboard types ㄱ then ㅅ
    /// as two letters, but the cluster still reaches a query pasted or typed another way, and
    /// whoever searches with it means its two consonants.
    static func clusterInitials(of scalar: UInt32) -> (first: UInt8, second: UInt8)? {
        switch scalar {
        case 0x3133: (0, 9)  // ㄳ
        case 0x3135: (2, 12)  // ㄵ
        case 0x3136: (2, 18)  // ㄶ
        case 0x313A: (5, 0)  // ㄺ
        case 0x313B: (5, 6)  // ㄻ
        case 0x313C: (5, 7)  // ㄼ
        case 0x313D: (5, 9)  // ㄽ
        case 0x313E: (5, 16)  // ㄾ
        case 0x313F: (5, 17)  // ㄿ
        case 0x3140: (5, 18)  // ㅀ
        case 0x3144: (7, 9)  // ㅄ
        default: nil
        }
    }

    /// The vowels a vowel can still become with one more vowel key: ㅗ to ㅘ ㅙ ㅚ, ㅜ to ㅝ ㅞ ㅟ,
    /// ㅡ to ㅢ. As a bit set over vowel indices, the vowel itself included.
    static func vowelsReachable(from vowel: UInt8) -> UInt32 {
        let own = UInt32(1) << vowel
        switch vowel {
        case 8: return own | 1 << 9 | 1 << 10 | 1 << 11
        case 13: return own | 1 << 14 | 1 << 15 | 1 << 16
        case 18: return own | 1 << 19
        default: return own
        }
    }

    /// The finals a final can still become with one more consonant key: ㄱ to ㄳ, ㄴ to ㄵ ㄶ,
    /// ㄹ to ㄺ to ㅀ, ㅂ to ㅄ. As a bit set over final indices, the final itself included; from no
    /// final, every final.
    static func finalsReachable(from final: UInt8) -> UInt32 {
        let own = UInt32(1) << final
        switch final {
        case 0: return (UInt32(1) << finalCount) - 1
        case 1: return own | 1 << 3
        case 4: return own | 1 << 5 | 1 << 6
        case 8: return own | (0b111_1111 << 9)
        case 17: return own | 1 << 18
        default: return own
        }
    }

    /// What a final leaves behind and which initial it gives the next syllable when a vowel is
    /// typed after it: all of a single final moves (간 + ㅏ is 가나); a double final splits and
    /// its second consonant moves (앉 + ㅏ is 안자).
    static func split(final: UInt8) -> (kept: UInt8, movedInitial: UInt8)? {
        guard final > 0, Int(final) < finalSplits.count else { return nil }
        let split = finalSplits[Int(final)]
        return split.movedInitial == noInitial ? nil : split
    }

    /// Indexed by final 1..<28.
    private static let finalSplits: [(kept: UInt8, movedInitial: UInt8)] = [
        (0, noInitial),
        (0, 0), (0, 1), (1, 9), (0, 2), (4, 12), (4, 18), (0, 3),  // ㄱ ㄲ ㄳ ㄴ ㄵ ㄶ ㄷ
        (0, 5), (8, 0), (8, 6), (8, 7), (8, 9), (8, 16), (8, 17), (8, 18),  // ㄹ ㄺ ㄻ ㄼ ㄽ ㄾ ㄿ ㅀ
        (0, 6), (0, 7), (17, 9), (0, 9), (0, 10), (0, 11), (0, 12),  // ㅁ ㅂ ㅄ ㅅ ㅆ ㅇ ㅈ
        (0, 14), (0, 15), (0, 16), (0, 17), (0, 18),  // ㅊ ㅋ ㅌ ㅍ ㅎ
    ]
}
