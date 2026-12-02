import CoreGraphics
import Foundation
import Testing
@testable import OrihonCore

/// A source that supplies only encoded bytes, as the vault's adapter does, so the
/// protocol's default implementations are what these tests exercise.
private struct InMemoryPageSource: PageSource {
    let pages: [Data]
    var pageCount: Int { pages.count }

    func data(forPage index: Int) throws -> Data {
        guard pages.indices.contains(index) else { throw PageSourceError.pageOutOfRange(index: index, pageCount: pageCount) }
        return pages[index]
    }
}

@Suite("Page sources")
struct PageSourceTests {
    @Test("A folder source reads pages in natural order straight from the files")
    func folderSource() throws {
        try withTemporaryDirectory { root in
            let book = root.appendingPathComponent("Book", isDirectory: true)
            try makeTree(["Book/notes.txt"], in: root)
            try encode(makeQuadrantImage(width: 60, height: 100), as: .png).write(to: book.appendingPathComponent("1.png"))
            try encode(makeQuadrantImage(width: 200, height: 100), as: .jpeg).write(to: book.appendingPathComponent("2.jpg"))
            try FileManager.default.copyItem(at: try webPFixtureURL(), to: book.appendingPathComponent("3.webp"))
            try encode(makeQuadrantImage(width: 50, height: 50), as: .png).write(to: book.appendingPathComponent("10.png"))
            try Data("not an image".utf8).write(to: book.appendingPathComponent("broken.png"))

            let source = try FolderPageSource(directory: book)
            #expect(source.pageURLs.map(\.lastPathComponent) == ["1.png", "2.jpg", "3.webp", "10.png", "broken.png"])
            #expect(source.pageCount == 5)
            #expect(source.widePages() == [1, 2])
            #expect(source.pixelSize(ofPage: 0) == CGSize(width: 60, height: 100))
            #expect(source.pixelSize(ofPage: 4) == nil)
            #expect(try source.data(forPage: 0) == Data(contentsOf: book.appendingPathComponent("1.png")))

            let right = try #require(source.image(forPage: 1, crop: .rightHalf, maxPixelDimension: 1_000))
            #expect((right.width, right.height) == (100, 100))
            #expect(halves(of: right).map { [$0.top, $0.bottom] } == [.green, .white])
            #expect(source.image(forPage: 4, crop: .full, maxPixelDimension: 100) == nil)
        }
    }

    @Test("A folder source answers nil or throws for pages outside the book")
    func folderSourceOutOfRange() throws {
        let source = FolderPageSource(pageURLs: [try webPFixtureURL()])
        #expect(source.pixelSize(ofPage: -1) == nil)
        #expect(source.pixelSize(ofPage: 1) == nil)
        #expect(source.image(forPage: 1, crop: .full, maxPixelDimension: 100) == nil)
        #expect(throws: PageSourceError.pageOutOfRange(index: 1, pageCount: 1)) { try source.data(forPage: 1) }
        #expect(throws: PageSourceError.pageOutOfRange(index: -1, pageCount: 1)) { try source.data(forPage: -1) }
    }

    @Test("A folder source keeps the page order it is given")
    func folderSourceFromURLs() throws {
        let webP = try webPFixtureURL()
        let other = webP.deletingLastPathComponent().appendingPathComponent("missing.png")
        let source = FolderPageSource(pageURLs: [other, webP])
        #expect(source.pageURLs == [other, webP])
        #expect(source.widePages() == [1])
    }

    @Test("A folder source cannot be made from a folder that cannot be listed")
    func folderSourceFromMissingFolder() throws {
        try withTemporaryDirectory { root in
            #expect(throws: (any Error).self) { try FolderPageSource(directory: root.appendingPathComponent("Missing")) }
        }
    }

    @Test("The default implementations work from data(forPage:) alone")
    func dataOnlySource() throws {
        let source = InMemoryPageSource(pages: [
            encode(makeQuadrantImage(width: 30, height: 50), as: .png),
            encode(makeQuadrantImage(width: 120, height: 60), as: .png),
            encode(makeQuadrantImage(width: 50, height: 50), as: .png),
            encode(makeQuadrantImage(width: 30, height: 60), as: .jpeg, orientation: 6),
            Data(),
        ])
        #expect(source.widePages() == [1, 3])
        #expect(source.pixelSize(ofPage: 0) == CGSize(width: 30, height: 50))
        #expect(source.pixelSize(ofPage: 3) == CGSize(width: 60, height: 30))
        #expect(source.pixelSize(ofPage: 4) == nil)
        #expect(source.pixelSize(ofPage: 5) == nil)

        let left = try #require(source.image(forPage: 1, crop: .leftHalf, maxPixelDimension: 30))
        #expect((left.width, left.height) == (30, 30))
        #expect(halves(of: left).map { [$0.top, $0.bottom] } == [.red, .blue])
        #expect(source.image(forPage: 4, crop: .full, maxPixelDimension: 30) == nil)
        #expect(source.image(forPage: 5, crop: .full, maxPixelDimension: 30) == nil)
    }
}
