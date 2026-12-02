import CoreGraphics
import Darwin
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import OrihonCore

/// Measures importing a large scanned PDF both ways a page can come out: its JPEG passed through,
/// and drawn and encoded again. Prints the time per page and the process's memory footprint
/// (what iOS counts against an app) before, at its peak during, and after each page, so it shows
/// whether memory stays flat across pages.
///
/// Off unless asked for, since it writes hundreds of megabytes and takes a while:
///
///     ORIHON_PDF_BENCHMARK=300 swift test -c release -Xswiftc -enable-testing \
///         --package-path Packages/OrihonCore --filter PDFImportBenchmark
///
/// The number is the page count. The pages are synthetic: 2000 x 2900 pixels of grey shapes and
/// noise, JPEG at quality 0.8, on pages of 516 x 748 points (about B5 at 280 dpi).
@Suite("PDF import benchmark", .enabled(if: ProcessInfo.processInfo.environment["ORIHON_PDF_BENCHMARK"] != nil))
struct PDFImportBenchmark {
    static let pageCount = Int(ProcessInfo.processInfo.environment["ORIHON_PDF_BENCHMARK"] ?? "") ?? 300
    static let pixelWidth = 2000, pixelHeight = 2900
    static let pointWidth = 516.0, pointHeight = 748.0

    @Test("Time per page and peak memory, passed through and drawn")
    func measure() throws {
        try withTemporaryDirectory { root in
            let (library, elsewhere) = try importPlaces(in: root)
            let scans = (0..<6).map { Self.scan(seed: UInt64($0)) }
            let passThrough = elsewhere.appendingPathComponent("Pass Through.pdf")
            let drawn = elsewhere.appendingPathComponent("Drawn.pdf")
            try Self.writePDF(to: passThrough, scans: scans, extraContent: "")
            // A one-point square painted over each scan, so every page must be drawn.
            try Self.writePDF(to: drawn, scans: scans, extraContent: " 0 0 0 rg 0 0 1 1 re f")
            let fileSize = (try FileManager.default.attributesOfItem(atPath: passThrough.path)[.size] as? Int) ?? 0
            print("BENCHMARK \(Self.pageCount) pages, PDF \(fileSize / 1_000_000) MB, scans \(scans.map { $0.count / 1000 }) KB")

            for (label, source) in [("passed through", passThrough), ("drawn", drawn)] {
                let result = try Self.run(source, into: library)
                print("BENCHMARK \(label): \(result)")
                let imported = try storedNames(in: library)
                #expect(imported.count == 1)
                let folder = library.appendingPathComponent(imported[0])
                #expect(try storedNames(in: folder).count == Self.pageCount)
                try FileManager.default.removeItem(at: folder)
            }
        }
    }

    private struct Result: CustomStringConvertible {
        var seconds: Double
        var pageTimes: [Double]
        var baseline: UInt64
        var peak: UInt64
        var afterPages: [UInt64]

        var description: String {
            let sorted = pageTimes.sorted()
            func ms(_ value: Double) -> String { String(format: "%.1f ms", value * 1000) }
            func mb(_ value: UInt64) -> String { String(format: "%.1f MB", Double(value) / 1_048_576) }
            let early = afterPages.dropFirst(5).prefix(10), late = afterPages.suffix(10)
            return [
                "total \(String(format: "%.1f s", seconds))",
                "per page median \(ms(sorted[sorted.count / 2])), p95 \(ms(sorted[sorted.count * 95 / 100])), max \(ms(sorted.last!))",
                "footprint before \(mb(baseline)), peak \(mb(peak)) (+\(mb(peak - baseline)))",
                "after pages 6-15 \(mb(early.min()!))-\(mb(early.max()!)), last 10 \(mb(late.min()!))-\(mb(late.max()!))",
            ].joined(separator: "; ")
        }
    }

    private static func run(_ source: URL, into library: URL) throws -> Result {
        let sampler = FootprintSampler()
        let baseline = footprint()
        var times: [Double] = [], after: [UInt64] = []
        var last = Date()
        let start = Date()
        sampler.start()
        _ = try ComicFileImporter().importFile(at: source, into: library, library: library) { progress in
            guard progress.completedFiles > 0 else {
                last = Date()
                return
            }
            let now = Date()
            times.append(now.timeIntervalSince(last))
            last = now
            after.append(footprint())
        }
        let seconds = Date().timeIntervalSince(start)
        let peak = sampler.stop()
        return Result(seconds: seconds, pageTimes: times, baseline: baseline, peak: max(peak, after.max() ?? 0), afterPages: after)
    }

    /// A synthetic scan: grey panels and strokes over a noise texture, so it compresses like a
    /// page and not like a flat colour.
    private static func scan(seed: UInt64) -> Data {
        let context = CGContext(
            data: nil, width: pixelWidth, height: pixelHeight, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        let tileSide = 256
        let tileNoise = [UInt8](noise(tileSide * tileSide, seed: seed + 11))
        let tile = CGContext(
            data: nil, width: tileSide, height: tileSide, bitsPerComponent: 8, bytesPerRow: tileSide,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        tile.data!.copyMemory(from: tileNoise.map { 160 &+ $0 / 3 }, byteCount: tileNoise.count)
        let tileImage = tile.makeImage()!
        context.setAlpha(0.12)
        for x in stride(from: 0, to: pixelWidth, by: tileSide) {
            for y in stride(from: 0, to: pixelHeight, by: tileSide) {
                context.draw(tileImage, in: CGRect(x: x, y: y, width: tileSide, height: tileSide))
            }
        }
        context.setAlpha(1)
        var state = seed &* 0x9E37_79B9_7F4A_7C15 | 1
        func random(_ bound: Int) -> CGFloat {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return CGFloat(state % UInt64(bound))
        }
        for _ in 0..<400 {
            context.setStrokeColor(gray: random(100) / 300, alpha: 1)
            context.setLineWidth(1 + random(6))
            context.move(to: CGPoint(x: random(pixelWidth), y: random(pixelHeight)))
            context.addLine(to: CGPoint(x: random(pixelWidth), y: random(pixelHeight)))
            context.strokePath()
        }
        for _ in 0..<12 {
            context.setStrokeColor(gray: 0, alpha: 1)
            context.setLineWidth(6)
            context.stroke(CGRect(x: random(pixelWidth - 600), y: random(pixelHeight - 600), width: 300 + random(300), height: 300 + random(300)))
        }
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        precondition(CGImageDestinationFinalize(destination))
        return data as Data
    }

    /// Writes a PDF of `pageCount` pages, each one of `scans` filling it, a page at a time, so
    /// the whole file is never in memory.
    private static func writePDF(to url: URL, scans: [Data], extraContent: String) throws {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        var offset = 0
        var offsets: [Int: Int] = [:]
        func write(_ data: Data) throws {
            try handle.write(contentsOf: data)
            offset += data.count
        }
        func object(_ number: Int, _ body: Data) throws {
            offsets[number] = offset
            try write(Data("\(number) 0 obj\n".utf8) + body + Data("\nendobj\n".utf8))
        }
        try write(Data("%PDF-1.4\n".utf8))
        // 1 catalog, 2 page tree; page n has its image, its content and itself at 3n, 3n+1, 3n+2.
        var kids: [String] = []
        for page in 1...pageCount {
            let image = 3 * page, content = 3 * page + 1, pageObject = 3 * page + 2
            let scan = scans[page % scans.count]
            try object(image, Data(
                "<< /Type /XObject /Subtype /Image /Width \(pixelWidth) /Height \(pixelHeight) /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length \(scan.count) >>\nstream\n".utf8)
                + scan + Data("\nendstream".utf8))
            let drawing = Data("q \(pointWidth) 0 0 \(pointHeight) 0 0 cm /Im0 Do Q\(extraContent)".utf8)
            try object(content, Data("<< /Length \(drawing.count) >>\nstream\n".utf8) + drawing + Data("\nendstream".utf8))
            try object(pageObject, Data(
                "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 \(pointWidth) \(pointHeight)] /Resources << /XObject << /Im0 \(image) 0 R >> >> /Contents \(content) 0 R >>".utf8))
            kids.append("\(pageObject) 0 R")
        }
        try object(1, Data("<< /Type /Catalog /Pages 2 0 R >>".utf8))
        try object(2, Data("<< /Type /Pages /Kids [\(kids.joined(separator: " "))] /Count \(pageCount) >>".utf8))
        let size = 3 * pageCount + 3
        let xref = offset
        var table = "xref\n0 \(size)\n0000000000 65535 f \n"
        for number in 1..<size {
            table += offsets[number].map { String(format: "%010d 00000 n \n", $0) } ?? "0000000000 65535 f \n"
        }
        try write(Data((table + "trailer\n<< /Size \(size) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n").utf8))
    }
}

/// The process's physical footprint, which is what iOS holds an app to.
func footprint() -> UInt64 {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(task_self_trap(), task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return result == KERN_SUCCESS ? info.phys_footprint : 0
}

/// Samples the footprint every millisecond on a thread of its own, keeping the largest seen.
final class FootprintSampler: @unchecked Sendable {
    private let lock = NSLock()
    private var running = false
    private var peak: UInt64 = 0
    private var thread: Thread?

    func start() {
        lock.withLock {
            running = true
            peak = footprint()
        }
        let thread = Thread { [self] in
            while lock.withLock({ running }) {
                let now = footprint()
                lock.withLock { peak = max(peak, now) }
                usleep(1000)
            }
        }
        self.thread = thread
        thread.start()
    }

    func stop() -> UInt64 {
        lock.withLock {
            running = false
            return peak
        }
    }
}
