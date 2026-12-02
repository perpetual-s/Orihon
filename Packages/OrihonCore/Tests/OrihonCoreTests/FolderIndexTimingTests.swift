import Foundation
import Testing
@testable import OrihonCore

/// A listing's search also matches every folder below it on each keystroke, so this times the
/// walk and the matching over an index as large as `FolderIndex.folderLimit` allows.
@Suite("Folder index timing")
struct FolderIndexTimingTests {
    /// Loose enough never to fail on a busy machine in a debug build; the measured figures are
    /// printed for the record.
    @Test func everyKeystrokeSearchesAFullIndexQuickly() throws {
        try withTemporaryDirectory { root in
            // 100 shelves of 199 titles each: the bound exactly, names as in the scale library.
            let names = LibrarySearchTimingTests.names
            var paths: [String] = []
            for shelf in 0..<100 {
                for title in 0..<199 {
                    paths.append("Shelf \(shelf)/\(names[(shelf * 199 + title) % names.count])/")
                }
            }
            try makeTree(paths, in: root)

            let clock = ContinuousClock()
            var index = FolderIndex(rootPath: "")
            let walk = try clock.measure { index = try FolderIndex.walk(root, rootPath: "") }
            #expect(index.folders.count == FolderIndex.folderLimit - 100)
            #expect(!index.isCut)

            var matched = 0
            var slowest = Duration.zero
            let total = try clock.measure {
                for query in LibrarySearchTimingTests.keystrokes {
                    let elapsed = try clock.measure {
                        matched += try index.matches(LibrarySearch(query), limit: 200).folders.count
                    }
                    slowest = max(slowest, elapsed)
                }
            }
            let average = total / LibrarySearchTimingTests.keystrokes.count
            // A query that matches nothing reads every name; one that matches much stops at the limit.
            let unmatched = ["ㅋ", "ㅋㅋ", "zq", "zqx", "없는"]
            var slowestUnmatched = Duration.zero
            var unmatchedShown = 0
            for query in unmatched {
                let elapsed = try clock.measure {
                    unmatchedShown += try index.matches(LibrarySearch(query), limit: 200).folders.count
                }
                slowestUnmatched = max(slowestUnmatched, elapsed)
            }
            #expect(unmatchedShown == 0)
            print("Folder index timing: walk of \(index.folders.count + 100) empty folders \(walk); \(LibrarySearchTimingTests.keystrokes.count) keystrokes, average \(average), slowest \(slowest), \(matched) shown in all; a query matching nothing, slowest \(slowestUnmatched)")
            #expect(matched > 0)
            #expect(average < .milliseconds(100))
            #expect(slowestUnmatched < .milliseconds(200))
        }
    }
}
