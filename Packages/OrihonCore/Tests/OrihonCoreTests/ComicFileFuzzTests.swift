import CoreGraphics
import Foundation
import Testing
@testable import OrihonCore

/// Feeds the importer damaged copies of small valid files: cut short at many lengths, a bit
/// flipped here and there, a run of bytes overwritten (which is how a length or an offset field
/// goes wrong). Each must end in an import or a typed failure, quickly, and leave nothing in the
/// library but what it imported.
@Suite("Comic file fuzzing")
struct ComicFileFuzzTests {
    /// How long one damaged file may take, on a debug build. A hang or a runaway allocation shows
    /// as far longer.
    static let timeLimit: TimeInterval = 2

    private struct Outcome {
        var imported = 0
        var failures: [String: Int] = [:]
    }

    private func run(_ variants: [Data], named fileName: String, in root: URL) throws -> Outcome {
        let (library, elsewhere) = try importPlaces(in: root)
        let source = elsewhere.appendingPathComponent(fileName)
        var outcome = Outcome()
        for (index, variant) in variants.enumerated() {
            try variant.write(to: source)
            let start = Date()
            do {
                let folder = try ComicFileImporter().importFile(at: source, into: library, library: library)
                outcome.imported += 1
                try FileManager.default.removeItem(at: folder)
            } catch let failure as ComicFileImporter.Failure {
                outcome.failures["\(failure)", default: 0] += 1
            } catch let error as POSIXError {
                outcome.failures["POSIX \(error.code.rawValue)", default: 0] += 1
            } catch {
                Issue.record("variant \(index) of \(fileName) ended in an untyped error: \(error)")
            }
            let elapsed = Date().timeIntervalSince(start)
            #expect(elapsed < Self.timeLimit, "variant \(index) of \(fileName) took \(elapsed) s")
            #expect(try storedNames(in: library).isEmpty, "variant \(index) of \(fileName) left something behind")
        }
        return outcome
    }

    /// Copies of `data` cut short, with a bit flipped, and with four bytes overwritten, from a
    /// fixed seed so a failure can be run again.
    private func variants(of data: Data, flips: Int = 160) -> [Data] {
        var variants: [Data] = []
        let bytes = [UInt8](data)
        // Every length near either end, where headers and records lie, and a spread between.
        var lengths = Set(0..<min(bytes.count, 80))
        lengths.formUnion(max(0, bytes.count - 120)..<bytes.count)
        lengths.formUnion(stride(from: 0, to: bytes.count, by: max(1, bytes.count / 60)))
        variants += lengths.sorted().map { Data(bytes.prefix($0)) }
        var state: UInt64 = 0x5EED
        func next() -> Int {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return Int(state % UInt64(bytes.count))
        }
        for _ in 0..<flips {
            var flipped = bytes
            let position = next()
            flipped[position] ^= UInt8(1 << (position % 8))
            variants.append(Data(flipped))
        }
        for round in 0..<(flips / 2) {
            var overwritten = bytes
            let position = next()
            for offset in 0..<4 where position + offset < overwritten.count {
                overwritten[position + offset] = round % 2 == 0 ? 0xFF : 0x00
            }
            variants.append(Data(overwritten))
        }
        return variants
    }

    @Test("Damaged ZIPs end in an import or a typed failure")
    func zip() throws {
        try withTemporaryDirectory { root in
            let data = TestZip([
                .folder("Book"),
                TestZip.Entry(name: "Book/001.jpg", data: noise(700)),
                .file("Book/002.jpg", String(repeating: "page two ", count: 40)),
                .file("Book/별빛.png", "three", method: 0),
            ]).data()
            var zip64 = TestZip([TestZip.Entry(name: "001.jpg", data: noise(300)), .file("002.jpg", "two")])
            zip64.zip64End = true
            zip64.entries[0].zip64 = true
            let outcome = try run(variants(of: data) + variants(of: zip64.data(), flips: 80), named: "Book.cbz", in: root)
            #expect(outcome.imported > 0)
            #expect(outcome.failures["damaged", default: 0] > 0)
        }
    }

    @Test("Damaged EPUBs end in an import or a typed failure")
    func epub() throws {
        try withTemporaryDirectory { root in
            let package = """
                <package xmlns="http://www.idpf.org/2007/opf"><manifest>
                <item id="p" href="p.xhtml" media-type="application/xhtml+xml"/>
                <item id="i" href="i.jpg" media-type="image/jpeg" properties="cover-image"/>
                <item id="j" href="j.png" media-type="image/png"/>
                </manifest><spine><itemref idref="p"/></spine></package>
                """
            let data = TestZip([
                .file("mimetype", "application/epub+zip", method: 0),
                .file("META-INF/container.xml", #"<container><rootfiles><rootfile full-path="c.opf" media-type="application/oebps-package+xml"/></rootfiles></container>"#),
                .file("c.opf", package),
                .file("p.xhtml", #"<html><body><img src="j.png"/><svg><image xlink:href="i.jpg"/></svg></body></html>"#),
                TestZip.Entry(name: "i.jpg", data: noise(400)),
                TestZip.Entry(name: "j.png", data: noise(300, seed: 2)),
            ]).data()
            let outcome = try run(variants(of: data), named: "Book.epub", in: root)
            #expect(outcome.imported > 0)
            #expect(outcome.failures["damaged", default: 0] > 0)
        }
    }

    @Test("Damaged PDFs end in an import or a typed failure")
    func pdf() throws {
        try withTemporaryDirectory { root in
            let jpeg = encode(makeQuadrantImage(width: 32, height: 16), as: .jpeg)
            var formPage = TestPDF.jpegPage(jpeg, pixelWidth: 32, pixelHeight: 16, width: 32, height: 16, after: " /Fm0 Do /Fm0 Do")
            formPage.images["Fm0"] = ("/Type /XObject /Subtype /Form /BBox [0 0 32 16] /Matrix [1 0 0 1 2 2]",
                                      Data("q 1 0 0 1 0 0 cm 0 0 1 rg 1 1 4 4 re f BT 3 Tr /F1 6 Tf 1 1 Td (ocr) Tj ET /Im0 Do Q".utf8))
            let handWritten = TestPDF([
                TestPDF.jpegPage(jpeg, pixelWidth: 32, pixelHeight: 16, width: 32, height: 16),
                TestPDF.Page(mediaBox: (20, 20), content: "0 0 1 rg 0 0 20 20 re f BT /F1 8 Tf 2 2 Td (x) Tj ET"),
                formPage,
            ]).data()
            let outcome = try run(variants(of: handWritten, flips: 120), named: "Book.pdf", in: root)
            #expect(outcome.imported > 0)
            #expect(!outcome.failures.isEmpty)
        }
    }
}
