import Foundation
import Testing
@testable import OrihonCore

@Suite("Library search")
struct LibrarySearchTests {
    func matches(_ query: String, _ name: String) -> Bool {
        let search = LibrarySearch(query)
        // Both ways in must agree: the per-name key the lists use, and the one-off check.
        let byKey = search.isEmpty || search.matches(key: LibrarySearch.key(for: name))
        #expect(byKey == search.matches(name))
        return byKey
    }

    @Test func aBlankQueryMatchesEverything() {
        #expect(LibrarySearch("").isEmpty)
        #expect(LibrarySearch("  \t ").isEmpty)
        #expect(matches("", "Anything"))
        #expect(matches("   ", "Anything"))
    }

    @Test func caseAndAccentsAreIgnored() {
        #expect(matches("cafe", "Café Étoile 0002"))
        #expect(matches("ÉTOILE", "Cafe Etoile"))
        #expect(matches("étoile", "CAFE ETOILE"))
        #expect(!matches("cafes", "Café Étoile"))
    }

    @Test func everyWordMustBeFoundAnywhere() {
        #expect(matches("vol 2", "Demo Manga Vol 2"))
        #expect(matches("2 demo", "Demo Manga Vol 2"))
        #expect(!matches("vol 3", "Demo Manga Vol 2"))
    }

    /// The keyboard types Hangul composed; names from older Mac disks are often decomposed.
    @Test func koreanMatchesInEitherUnicodeForm() {
        let composed = "바다의 노래 0002"
        let decomposed = composed.decomposedStringWithCanonicalMapping
        #expect(composed.unicodeScalars.count != decomposed.unicodeScalars.count)
        #expect(matches("바다", decomposed))
        #expect(matches("노래", composed))
        #expect(matches("바다".decomposedStringWithCanonicalMapping, composed))
        #expect(matches("_컬러", "_컬러"))
        #expect(!matches("겨울", composed))
    }

    // MARK: Hangul as it is typed

    /// Typing 한 shows ㅎ, then 하, then 한. Each step must keep finding what the finished
    /// syllable will.
    @Test func anIncompleteLastSyllableMatchesWhatItCouldBecome() {
        #expect(matches("하", "한국"))
        #expect(matches("하", "하늘"))
        #expect(matches("ㅎ", "한국"))
        #expect(matches("ㅎ", "흰 눈"))
        #expect(matches("한", "한국"))
        // A vowel typed next can join the last one: ㅗ+ㅏ is ㅘ, ㅜ+ㅣ is ㅟ, ㅡ+ㅣ is ㅢ.
        #expect(matches("고", "과자"))
        #expect(matches("고", "괴물"))
        #expect(matches("우", "위로"))
        #expect(matches("바다으", "바다의 노래"))
        // A final typed next can join the last one: ㄴ+ㅈ is ㄵ, ㄹ+ㄱ is ㄺ.
        #expect(matches("안", "앉은 자리"))
        #expect(matches("다", "닭"))
        #expect(matches("달", "닭"))
    }

    /// Typing 가 then ㄴ shows 간 until the next vowel moves the ㄴ on: 가나.
    @Test func aTrailingFinalMayBeTheNextSyllablesInitial() {
        #expect(matches("간", "가나"))
        #expect(matches("간", "간장"))
        #expect(matches("바닫", "바다의 노래".replacingOccurrences(of: "의", with: "데")))
        // Of a double final, the second consonant moves: 앉 then ㅏ is 안자.
        #expect(matches("앉", "안주"))
        #expect(matches("닭", "달걀"))
        #expect(matches("밨", "바싹"))
    }

    @Test func aConsonantAfterASyllableStartsTheNextOne() {
        #expect(matches("한ㄱ", "한국"))
        #expect(matches("바다ㅇ", "바다의 노래"))
        #expect(!matches("한ㄱ", "한나"))
    }

    /// The common Korean way to search: initial consonants only.
    @Test func consonantsAloneMatchByInitials() {
        #expect(matches("ㄱㄴ", "가나"))
        #expect(matches("ㄱㄴ", "고난"))
        #expect(matches("ㅂㄷㅇ", "바다의 노래"))
        #expect(matches("ㅂㄷ ㄴㄹ", "바다의 노래"))
        #expect(matches("ㄱㅇ ㅈㅇ", "겨울 정원 1984".decomposedStringWithCanonicalMapping))
        #expect(!matches("ㄱㄴ", "가다"))
        #expect(!matches("ㄱㄴ", "간"))
    }

    /// A double consonant in a query, pasted or from another input method, is searched as its
    /// two consonants, where initials are matched.
    @Test func aDoubleConsonantMatchesAsItsTwoInitials() {
        #expect(matches("ㄳ", "고사"))
        #expect(matches("ㄳ", "가수"))
        #expect(!matches("ㄳ", "고기"))
        #expect(matches("ㅄ", "부산 1권"))
        #expect(!matches("ㅄ", "바다"))
        // Within a word and before the syllable being typed.
        #expect(matches("ㅎㄳ", "한국사"))
        #expect(matches("ㄳ저", "고사정"))
        #expect(!matches("ㄳ저", "고사리"))
        // Its two initials need two characters.
        #expect(!matches("ㄳ", "고"))
        #expect(!matches("ㅎㄳ", "한국"))
        #expect(!matches("ㄳ저", "고사"))
        // A name holding the cluster itself is still found by it.
        #expect(matches("ㄳ", "ㄳ 모음"))
        #expect(matches("ㄳ".decomposedStringWithCanonicalMapping, "고사".decomposedStringWithCanonicalMapping))
    }

    @Test(arguments: [
        ("ㄳ", "가사"), ("ㄵ", "나자"), ("ㄶ", "나하"), ("ㄺ", "라가"), ("ㄻ", "라마"), ("ㄼ", "라바"),
        ("ㄽ", "라사"), ("ㄾ", "라타"), ("ㄿ", "라파"), ("ㅀ", "라하"), ("ㅄ", "바사"),
    ])
    func everyDoubleConsonantStandsForItsOwnTwo(cluster: String, name: String) {
        #expect(matches(cluster, name))
        #expect(matches(cluster + " ", name))
        // The same two the other way round are a different pair.
        #expect(!matches(cluster, String(name.reversed())))
    }

    @Test func hangulMatchingFindsNothingItShouldNot() {
        #expect(!matches("가", "나"))
        #expect(!matches("하", "허"))
        #expect(!matches("고", "구"))
        #expect(!matches("간", "가다"))
        #expect(!matches("간", "갈"))
        #expect(!matches("앉", "안개"))
        #expect(!matches("ㄱ", "나무"))
        // Only the syllable being typed is open; those before it are finished.
        #expect(!matches("하늘", "한늘"))
        #expect(!matches("하늘", "하느"))
        #expect(matches("하늘", "하늘색"))
    }

    /// A space ends the word, and the keyboard has finished its last syllable.
    @Test func aFinishedWordIsMatchedWhole() {
        #expect(!matches("하 ", "한국"))
        #expect(matches("하 ", "하 늘"))
        #expect(matches("바다 노", "바다의 노래"))
        #expect(matches("노 바", "바다의 노래"))
    }

    /// Typed composed or decomposed, against names stored either way.
    @Test func hangulTypingWorksInEitherUnicodeForm() {
        let name = "한국 만화".decomposedStringWithCanonicalMapping
        #expect(matches("하", name))
        #expect(matches("간".decomposedStringWithCanonicalMapping, "가나"))
        // A lone conjoining initial, as a decomposed name or query can hold.
        #expect(matches("\u{1112}", "한국"))
        #expect(matches("ㄱㄴ", "가나".decomposedStringWithCanonicalMapping))
    }

    /// Every prefix of a name, as it appears in the field while typed, finds the name.
    @Test func everyStepOfTypingANameFindsIt() {
        // As the two-set keyboard composes it: ㄷ and ㅇ join the syllable before as finals until
        // a vowel moves them on.
        let steps = ["ㅂ", "바", "받", "바다", "바당", "바다으", "바다의", "바다의 ", "바다의 ㄴ", "바다의 노", "바다의 놀", "바다의 노래"]
        for step in steps {
            #expect(matches(step, "바다의 노래 0002"), "\(step)")
            #expect(matches(step, "바다의 노래 0002".decomposedStringWithCanonicalMapping), "\(step), decomposed")
        }
    }

    /// Before typing-aware matching, any piece of a name found it. That must still hold for every
    /// piece of every kind of name, composed or decomposed, as typed or after a space.
    @Test func everyPieceOfANameStillFindsIt() {
        let names = ["바다의 노래 0002", "앉은뱅이 닭갈비", "괴물과 과자", "Café Étoile 0002", "ねこの手帖 0011", "カフェ物語", "_컬러 1권", "ｶﾌｪ 2", "ㄳ ㅄ 모음"]
        for name in names {
            let characters = Array(name)
            for start in characters.indices {
                for end in start..<characters.count {
                    let piece = String(characters[start...end])
                    guard !piece.allSatisfy(\.isWhitespace) else { continue }
                    for form in [name, name.decomposedStringWithCanonicalMapping] {
                        #expect(matches(piece, form), "“\(piece)” in “\(name)”")
                        #expect(matches(piece + " ", form), "“\(piece) ” in “\(name)”")
                    }
                }
            }
        }
    }

    @Test func latinAndJapaneseAreUnaffected() {
        #expect(matches("night tr", "Night Train 4488"))
        #expect(!matches("nightx", "Night Train"))
        #expect(matches("夜明け", "夜明けの列車 0504"))
        #expect(!matches("か", "が"))
        #expect(matches("ｶﾌｪ", "カフェ物語"))
    }

    @Test func japaneseMatchesKanaAndKanjiAndWidths() {
        #expect(matches("ねこ", "ねこの手帖 0011"))
        #expect(matches("手帖", "ねこの手帖 0011"))
        #expect(matches("ｶﾌｪ", "カフェ物語 0012"))
        #expect(matches("ＣＡＦＥ", "cafe"))
        #expect(matches("物語".decomposedStringWithCanonicalMapping, "カフェ物語"))
        #expect(!matches("いぬ", "ねこの手帖"))
    }

    /// Voiced kana are different letters, not accented ones.
    @Test func kanaKeepTheirVoicingMarks() {
        #expect(!matches("か", "が"))
        #expect(matches("が", "が".decomposedStringWithCanonicalMapping))
    }
}
