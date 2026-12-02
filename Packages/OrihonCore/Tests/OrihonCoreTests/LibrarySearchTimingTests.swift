import Foundation
import Testing
@testable import OrihonCore

/// Search runs on every keystroke over every name in a folder. The owner's libraries are large,
/// so this times it over the 5,000 names the sample library's scale test uses.
@Suite("Library search timing")
struct LibrarySearchTimingTests {
    /// The names `Scripts/make-sample-library.py --scale 5000` writes, every other decomposed.
    static let names: [String] = {
        let series = [
            "Paper Lanterns", "Harbor Lights", "Café Étoile", "Night Train", "Garden Notes",
            "바다의 노래", "작은 서점", "별빛 일기", "겨울 정원",
            "紙の町", "夜明けの列車", "ねこの手帖", "カフェ物語",
        ]
        return (1...5_000).map { number in
            let name = "\(series[number % series.count]) \(String(format: "%04d", number))"
            return number % 2 == 0 ? name.decomposedStringWithCanonicalMapping : name
        }
    }()

    /// What the search field holds after each keystroke while typing these.
    static let keystrokes: [String] = [
        "ㅂ", "바", "받", "바다", "바당", "바다으", "바다의", "바다의 ", "바다의 ㄴ", "바다의 노", "바다의 놀", "바다의 노래",
        "ㄱ", "ㄱㅇ", "ㄱㅇ ", "ㄱㅇ ㅈ", "ㄱㅇ ㅈㅇ",
        "n", "ni", "nig", "nigh", "night", "night ", "night t", "night tr",
        "ね", "ねこ", "ねこの", "カ", "カフ", "カフェ",
    ]

    /// Loose enough never to fail on a busy machine in a debug build; the measured figure is
    /// printed for the record.
    @Test func everyKeystrokeFiltersFiveThousandNamesQuickly() {
        let keys = Self.names.map(LibrarySearch.key(for:))
        var matched = 0
        let clock = ContinuousClock()
        var slowest = Duration.zero
        let total = clock.measure {
            for query in Self.keystrokes {
                let elapsed = clock.measure {
                    let search = LibrarySearch(query)
                    matched += keys.filter { search.matches(key: $0) }.count
                }
                slowest = max(slowest, elapsed)
            }
        }
        let average = total / Self.keystrokes.count
        print("Search timing: \(Self.keystrokes.count) keystrokes over \(keys.count) names, average \(average), slowest \(slowest), \(matched) matches in all")
        #expect(matched > 0)
        #expect(average < .milliseconds(50))
    }
}
