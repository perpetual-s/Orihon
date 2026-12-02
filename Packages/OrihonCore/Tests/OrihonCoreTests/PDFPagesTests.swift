import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import OrihonCore

@Suite("PDF pages")
struct PDFPagesTests {
    /// A PDF drawn by Quartz, one page per entry: its size in points and what to draw on it.
    private func drawnPDF(_ pages: [(width: CGFloat, height: CGFloat, draw: (CGContext) -> Void)], options: [CFString: Any] = [:]) -> Data {
        let data = NSMutableData()
        let consumer = CGDataConsumer(data: data)!
        var box = CGRect(x: 0, y: 0, width: 100, height: 100)
        let context = CGContext(consumer: consumer, mediaBox: &box, options as CFDictionary)!
        for page in pages {
            var mediaBox = CGRect(x: 0, y: 0, width: page.width, height: page.height)
            let pageInfo = [kCGPDFContextMediaBox: Data(bytes: &mediaBox, count: MemoryLayout<CGRect>.size)] as CFDictionary
            context.beginPDFPage(pageInfo)
            page.draw(context)
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    private func fill(_ color: TestColor) -> (CGContext) -> Void {
        { context in
            let c = color.components
            context.setFillColor(red: c.red, green: c.green, blue: c.blue, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 10_000, height: 10_000))
        }
    }

    private func pdfPages(_ data: Data, in root: URL) throws -> PDFPages {
        let url = root.appendingPathComponent("book.pdf")
        try data.write(to: url)
        return try PDFPages(url: url)
    }

    private func image(_ jpeg: Data) -> CGImage {
        CGImageSourceCreateImageAtIndex(imageSource(jpeg), 0, nil)!
    }

    private func jpeg(width: Int, height: Int, quadrants: Quadrants = Quadrants()) -> Data {
        encode(makeQuadrantImage(width: width, height: height, quadrants: quadrants), as: .jpeg)
    }

    @Test("Each page of a drawn PDF becomes one JPEG, in order, at 300 dpi when it holds no image")
    func drawsVectorPagesAt300DPI() throws {
        try withTemporaryDirectory { root in
            let pdf = drawnPDF([(72, 144, fill(.red)), (144, 72, fill(.green)), (36, 36, fill(.blue))])
            var reported: [Int] = []

            let imported = try importComicFile(pdf, named: "Vector Book.pdf", in: root) { reported.append($0.completedFiles) }

            #expect(imported.lastPathComponent == "Vector Book")
            #expect(try storedNames(in: imported) == ["001.jpg", "002.jpg", "003.jpg"])
            let sizes = try storedNames(in: imported).map { name -> (Int, Int, TestColor?) in
                let page = image(try Data(contentsOf: imported.appendingPathComponent(name)))
                return (page.width, page.height, halves(of: page)?.top)
            }
            #expect(sizes.map(\.0) == [300, 600, 150])
            #expect(sizes.map(\.1) == [600, 300, 150])
            #expect(sizes.map(\.2) == [.red, .green, .blue])
            #expect(reported == [0, 1, 2, 3])
        }
    }

    @Test("A page that is one JPEG filling it is written as that JPEG, byte for byte")
    func passesAScannedPageThrough() throws {
        try withTemporaryDirectory { root in
            let scan = jpeg(width: 160, height: 80)
            let pdf = TestPDF([
                TestPDF.jpegPage(scan, pixelWidth: 160, pixelHeight: 80, width: 100, height: 50),
                // Recognised text, invisible, over the scan, as an OCR'd volume has it.
                TestPDF.jpegPage(scan, pixelWidth: 160, pixelHeight: 80, width: 100, height: 50, after: " BT 3 Tr /F1 12 Tf 10 10 Td (Hello) Tj ET"),
                // Placed by a producer that rounds: off by under 1%.
                TestPDF.jpegPage(scan, pixelWidth: 160, pixelHeight: 80, width: 100.4, height: 50.2),
            ]).data()
            let pages = try pdfPages(pdf, in: root)
            for number in 1...3 {
                let page = try pages.page(number)
                #expect(page.route == .passedThrough, "page \(number)")
                #expect(page.jpeg == scan, "page \(number)")
            }

            // A grey scan, the commonest kind of manga page; one whose page names its own
            // profile; recognised text kept in a form, as OCR tools add it; and a crop box away
            // from the origin.
            let grey = greyJPEG(width: 160, height: 80)
            var ocr = TestPDF.jpegPage(scan, pixelWidth: 160, pixelHeight: 80, width: 100, height: 50, after: " /Fm0 Do")
            ocr.images["Fm0"] = ("/Type /XObject /Subtype /Form /BBox [0 0 100 50]", Data("BT 3 Tr /F1 12 Tf 10 10 Td (Hello) Tj ET".utf8))
            var profiled = TestPDF.jpegPage(scan, pixelWidth: 160, pixelHeight: 80, width: 100, height: 50, colorSpace: "[/ICCBased ICCREF]")
            profiled.iccProfile = try #require(CGColorSpace(name: CGColorSpace.sRGB)?.copyICCData()) as Data
            var offset = TestPDF.Page(mediaBox: (300, 300), content: "q 100 0 0 50 200 150 cm /Im0 Do Q")
            offset.images = TestPDF.jpegPage(scan, pixelWidth: 160, pixelHeight: 80, width: 100, height: 50).images
            offset.cropBox = "[200 150 300 200]"
            let more = try pdfPages(TestPDF([
                TestPDF.jpegPage(grey, pixelWidth: 160, pixelHeight: 80, width: 100, height: 50, colorSpace: "/DeviceGray"), ocr, profiled, offset,
            ]).data(), in: root)
            for (number, expected) in [grey, scan, scan, scan].enumerated() {
                let page = try more.page(number + 1)
                #expect(page.route == .passedThrough, "page \(number + 1)")
                #expect(page.jpeg == expected, "page \(number + 1)")
            }

            // A JPEG tagged with an sRGB profile written otherwise than Apple's, as Photoshop's and
            // cameras' are: the same colours, so its bytes are the page.
            var otherSRGB = try #require(CGColorSpace(name: CGColorSpace.sRGB)?.copyICCData()) as Data
            for offset in 24..<36 { otherSRGB[offset] = 0x01 }
            let otherSpace = try #require(CGColorSpace(iccData: otherSRGB as CFData))
            #expect(otherSpace.name == nil)
            let otherScan = taggedJPEG(width: 160, height: 80, space: otherSpace)
            let other = try pdfPages(TestPDF([TestPDF.jpegPage(otherScan, pixelWidth: 160, pixelHeight: 80, width: 100, height: 50)]).data(), in: root).page(1)
            #expect(other.route == .passedThrough)
            #expect(other.jpeg == otherScan)
            #expect(!PDFPages.showsTheSame(try #require(CGColorSpace(name: CGColorSpace.displayP3)), as: try #require(CGColorSpace(name: CGColorSpace.sRGB))))

            // A JPEG scan Quartz writes into a PDF encrypted against printing, read through the
            // decryption.
            let quartz = drawnPDF([(100, 50, { [self] in $0.draw(image(scan), in: CGRect(x: 0, y: 0, width: 100, height: 50)) })],
                                  options: [kCGPDFContextOwnerPassword: "owner", kCGPDFContextAllowsPrinting: false])
            let encrypted = try pdfPages(quartz, in: root).page(1)
            #expect(encrypted.route == .passedThrough)
            #expect(encrypted.jpeg == scan)

            let imported = try importComicFile(pdf, named: "Scan.pdf", in: root)
            #expect(try Data(contentsOf: imported.appendingPathComponent("001.jpg")) == scan)
        }
    }

    @Test("Any other page is drawn: visible text, a second image, a page it does not fill, a clip, transparency, CMYK, a mask")
    func drawsWhatTheJPEGWouldNotShow() throws {
        try withTemporaryDirectory { root in
            let scan = jpeg(width: 160, height: 80)
            let square = jpeg(width: 160, height: 160)
            let cmyk = cmykJPEG(width: 160, height: 80)
            func page(_ extra: (inout TestPDF.Page) -> Void = { _ in }, before: String = "", after: String = "", colorSpace: String = "/DeviceRGB",
                      data: Data? = nil, pixelHeight: Int = 80, dictionary: String = "") -> TestPDF.Page {
                var page = TestPDF.jpegPage(
                    data ?? scan, pixelWidth: 160, pixelHeight: pixelHeight, width: 100, height: 50, colorSpace: colorSpace,
                    before: before, after: after, extraDictionary: dictionary)
                extra(&page)
                return page
            }
            let cases: [(String, TestPDF.Page)] = [
                ("visible text", page(after: " BT /F1 12 Tf 10 10 Td (Hello) Tj ET")),
                ("a filled path", page(after: " 0 0 10 10 re f")),
                ("the image twice", page(after: " q 10 0 0 10 0 0 cm /Im0 Do Q")),
                ("half the page", page { $0.content = "q 50 0 0 50 0 0 cm /Im0 Do Q" }),
                ("stretched", page(data: square, pixelHeight: 160)),
                ("flipped", page { $0.content = "q -100 0 0 50 100 0 cm /Im0 Do Q" }),
                ("clipped", page(before: "0 0 50 50 re W n ")),
                ("transparent", page({ $0.extraResources = "/ExtGState << /G0 << /ca 0.5 >> >>" }, before: "/G0 gs ")),
                ("a CMYK JPEG", page(colorSpace: "/DeviceCMYK", data: cmyk)),
                // An RGB JPEG the page shows in another colour space than its own.
                ("a Lab colour space", page(colorSpace: "[/Lab << /WhitePoint [0.9505 1 1.089] >>]")),
                ("a decode array that inverts", page(dictionary: " /Decode [1 0 1 0 1 0]")),
                ("a truncated JPEG", page(data: scan.prefix(scan.count / 2))),
                // A clip whose bounding box holds the page but which, sheared, cuts its corners.
                ("a sheared clip", page(before: "1 0 0.2 1 0 0 cm -50 -50 300 300 re W n 1 0 -0.2 1 0 0 cm ")),
                ("a soft mask", page({ $0.extraResources = "/ExtGState << /G0 << /SMask << /Type /Mask /S /Luminosity >> >> >>" }, before: "/G0 gs ")),
                ("a blend mode", page({ $0.extraResources = "/ExtGState << /G0 << /BM /Multiply >> >>" }, before: "/G0 gs ")),
                ("a stencil mask over it", page({ $0.images["Im1"] = ("/Type /XObject /Subtype /Image /Width 8 /Height 8 /ImageMask true /BitsPerComponent 1", Data(repeating: 0x55, count: 8)) },
                                                after: " q 10 0 0 10 0 0 cm /Im1 Do Q")),
                // Optional content, which a viewer may hide: by marked content, or the image's own.
                ("hidden optional content", page({ $0.extraResources = "/Properties << /oc1 << /Type /OCG /Name (Layer) >> >>" },
                                                 before: "/OC /oc1 BDC ", after: " EMC")),
                ("an optional image", page(dictionary: " /OC << /Type /OCG /Name (Layer) >>")),
                // JPEGs that ImageIO would show otherwise than the page does.
                ("an EXIF orientation", page(data: encode(makeQuadrantImage(width: 160, height: 80), as: .jpeg, orientation: 6))),
                ("a Display P3 profile", page(data: taggedJPEG(width: 160, height: 80, space: CGColorSpace.displayP3))),
                ("a grey JPEG in an RGB space", page(data: greyJPEG(width: 160, height: 80))),
                ("an RGB JPEG in a grey space", page(colorSpace: "/DeviceGray")),
                ("a grey JPEG with a linear profile", page(colorSpace: "/DeviceGray", data: greyJPEG(width: 160, height: 80, space: CGColorSpace.linearGray))),
                // Text a form shows under a mode it inherits: invisible the first time it is
                // drawn, visible the second.
                ("a form shown again with visible text", page({
                    $0.images["Fm"] = ("/Type /XObject /Subtype /Form /BBox [0 0 100 50] /Resources << /Font << /F1 << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> >> >>",
                                       Data("BT /F1 12 Tf 10 10 Td (Hello) Tj ET".utf8))
                }, after: " 3 Tr /Fm Do 0 Tr /Fm Do")),
                // A form without resources of its own, drawn twice, may hold something else the
                // second time.
                ("a form borrowing its resources, drawn twice", page({
                    $0.images["Fm"] = ("/Type /XObject /Subtype /Form /BBox [0 0 100 50]", Data("BT 3 Tr /F1 12 Tf 10 10 Td (Hello) Tj ET".utf8))
                }, after: " /Fm Do /Fm Do")),
                // A form with no resources of its own that draws, by a name the page defines, a
                // form with visible text.
                ("a visible form reached through a form without resources", page({
                    $0.images["Fm"] = ("/Type /XObject /Subtype /Form /BBox [0 0 100 50]", Data("/Fx Do".utf8))
                    $0.images["Fx"] = ("/Type /XObject /Subtype /Form /BBox [0 0 100 50]", Data("BT /F1 12 Tf 10 10 Td (Hello) Tj ET".utf8))
                }, after: " /Fm Do")),
                // A Type 3 font's glyphs are drawings, shown whatever the text mode.
                ("invisible text in a Type 3 font", page({
                    $0.images["Fm"] = ("/Type /XObject /Subtype /Form /BBox [0 0 100 50] /Resources << /Font << /T3 << /Type /Font /Subtype /Type3 /FontBBox [0 0 1 1] /FontMatrix [1 0 0 1 0 0] /CharProcs << >> /FirstChar 97 /LastChar 97 /Widths [1] >> >> >>",
                                       Data("BT 3 Tr /T3 50 Tf 10 10 Td (aa) Tj ET".utf8))
                }, after: " /Fm Do")),
                ("an ICC profile the JPEG does not carry", page({ $0.iccProfile = CGColorSpace(name: CGColorSpace.displayP3)!.copyICCData()! as Data },
                                                               colorSpace: "[/ICCBased ICCREF]")),
            ]
            let pages = try pdfPages(TestPDF(cases.map(\.1)).data(), in: root)
            #expect(pages.count == cases.count)
            for (number, (name, _)) in cases.enumerated() {
                let page = try pages.page(number + 1)
                #expect(page.route != .passedThrough, "\(name)")
                #expect(image(page.jpeg).width > 0, "\(name)")
            }
        }
    }

    @Test("A drawn page keeps the pixel density of its largest image")
    func drawsAtTheScansDensity() throws {
        try withTemporaryDirectory { root in
            // A PNG scan, which Quartz writes compressed with Flate, so it cannot pass through.
            let scan = makeQuadrantImage(width: 400, height: 200)
            let pdf = drawnPDF([(100, 50, { $0.draw(scan, in: CGRect(x: 0, y: 0, width: 100, height: 50)) })])
            let pages = try pdfPages(pdf, in: root)

            let page = try pages.page(1)

            #expect(page.route == .drawn(width: 400, height: 200))
            #expect(quadrants(of: image(page.jpeg)) == Quadrants())
        }
    }

    @Test("A small picture of many pixels does not blow the page up: never more pixels than its images hold, never under 300 dpi")
    func capsTheDensityAtTheImagesPixels() throws {
        try withTemporaryDirectory { root in
            // An A4 page of text with a 4000-pixel photograph placed an inch wide: drawn at the
            // photograph's own density it would be 33,000 pixels across.
            let photo = makeQuadrantImage(width: 4000, height: 4000)
            let pdf = drawnPDF([(595, 842, { context in
                context.draw(photo, in: CGRect(x: 72, y: 700, width: 72, height: 72))
                context.setFillColor(gray: 0, alpha: 1)
                context.fill(CGRect(x: 72, y: 72, width: 400, height: 2))
            })])
            let drawn = try pdfPages(pdf, in: root).page(1)
            let held = (4000.0 * 4000.0 / (595.0 * 842.0)).squareRoot()
            #expect(held > 300.0 / 72.0)
            #expect(drawn.route == .drawn(width: Int((595 * held).rounded()), height: Int((842 * held).rounded())))

            // A small picture with few pixels: the page's vector content is still 300 dpi.
            let thumbnail = makeQuadrantImage(width: 20, height: 20)
            let small = drawnPDF([(100, 100, { $0.draw(thumbnail, in: CGRect(x: 0, y: 0, width: 50, height: 50)) })])
            #expect(try pdfPages(small, in: root).page(1).route == .drawn(width: 417, height: 417))
        }
    }

    @Test("Heavy real pages come out: a large scan passed through, and dense vector art drawn")
    func heavyPages() throws {
        try withTemporaryDirectory { root in
            let scan = jpeg(width: 4000, height: 5600)
            let vector = TestPDF.Page(mediaBox: (500, 700), content: (0..<40_000).map { index in
                let x = index % 200 * 2 + 50, y = index / 200 * 3 + 50
                return "\(index % 3 == 0 ? "0 0 0" : "0.5 0.5 0.5") rg \(x) \(y) 1.5 2 re f"
            }.joined(separator: " ") + " BT /F1 9 Tf 50 680 Td (Dense vector art) Tj ET")
            let pages = try pdfPages(TestPDF([
                TestPDF.jpegPage(scan, pixelWidth: 4000, pixelHeight: 5600, width: 500, height: 700), vector,
            ]).data(), in: root)
            let first = try pages.page(1)
            #expect(first.route == .passedThrough)
            #expect(first.jpeg == scan)
            let second = try pages.page(2)
            #expect(second.route == .drawn(width: 2083, height: 2917))
        }
    }

    @Test("The document is opened again after a drawn page, which lets go what CoreGraphics kept of it, and kept after one passed through")
    func reopensAfterDrawnPages() throws {
        try withTemporaryDirectory { root in
            let scan = jpeg(width: 160, height: 80)
            let pages = try pdfPages(TestPDF([
                TestPDF.jpegPage(scan, pixelWidth: 160, pixelHeight: 80, width: 100, height: 50),
                TestPDF.jpegPage(scan, pixelWidth: 160, pixelHeight: 80, width: 100, height: 50, after: " 0 0 1 1 re f"),
            ]).data(), in: root)
            let opened = pages.document
            #expect(try pages.page(1).route == .passedThrough)
            #expect(pages.document === opened)
            #expect(try pages.page(2).route != .passedThrough)
            #expect(pages.document !== opened)
        }
    }

    @Test("A rotated page is drawn turned as it is shown")
    func drawsARotatedPageTurned() throws {
        try withTemporaryDirectory { root in
            let scan = jpeg(width: 160, height: 80)
            let pages = try pdfPages(TestPDF([
                TestPDF.jpegPage(scan, pixelWidth: 160, pixelHeight: 80, width: 100, height: 50, rotate: 90),
                TestPDF.jpegPage(scan, pixelWidth: 160, pixelHeight: 80, width: 100, height: 50, rotate: 180),
                TestPDF.jpegPage(scan, pixelWidth: 160, pixelHeight: 80, width: 100, height: 50, rotate: -90),
            ]).data(), in: root)

            // A quarter turn clockwise: the left column goes to the top.
            let clockwise = try pages.page(1)
            #expect(clockwise.route == .drawn(width: 80, height: 160))
            #expect(quadrants(of: image(clockwise.jpeg)) == Quadrants(topLeft: .blue, topRight: .red, bottomLeft: .white, bottomRight: .green))
            let halfTurn = try pages.page(2)
            #expect(halfTurn.route == .drawn(width: 160, height: 80))
            #expect(quadrants(of: image(halfTurn.jpeg)) == Quadrants(topLeft: .white, topRight: .blue, bottomLeft: .green, bottomRight: .red))
            let anticlockwise = try pages.page(3)
            #expect(anticlockwise.route == .drawn(width: 80, height: 160))
            #expect(quadrants(of: image(anticlockwise.jpeg)) == Quadrants(topLeft: .green, topRight: .white, bottomLeft: .red, bottomRight: .blue))
        }
    }

    @Test("A crop box smaller than the page draws only what it shows")
    func respectsTheCropBox() throws {
        try withTemporaryDirectory { root in
            // Left half red, right half green; the crop box takes the right half.
            var page = TestPDF.Page(mediaBox: (200, 100), content: "1 0 0 rg 0 0 100 100 re f 0 1 0 rg 100 0 100 100 re f")
            page.cropBox = "[100 0 200 100]"
            let pages = try pdfPages(TestPDF([page]).data(), in: root)

            let drawn = try pages.page(1)

            #expect(drawn.route == .drawn(width: 417, height: 417))
            #expect(quadrants(of: image(drawn.jpeg)) == Quadrants(topLeft: .green, topRight: .green, bottomLeft: .green, bottomRight: .green))
        }
    }

    @Test("A PDF that needs a password is refused; one locked only against printing imports")
    func passwords() throws {
        try withTemporaryDirectory { root in
            let locked = drawnPDF([(72, 72, fill(.red))], options: [kCGPDFContextUserPassword: "secret", kCGPDFContextOwnerPassword: "owner"])
            #expect(comicFileFailure(locked, named: "Locked.pdf", in: root) == .passwordProtected)

            let restricted = drawnPDF([(72, 72, fill(.red))], options: [
                kCGPDFContextOwnerPassword: "owner", kCGPDFContextAllowsPrinting: false, kCGPDFContextAllowsCopying: false,
            ])
            let imported = try importComicFile(restricted, named: "Restricted.pdf", in: root)
            #expect(try storedNames(in: imported) == ["001.jpg"])
        }
    }

    @Test("A damaged PDF and one with no pages are refused, each leaving nothing behind")
    func damagedAndEmpty() throws {
        try withTemporaryDirectory { root in
            #expect(comicFileFailure(Data("%PDF-1.4\nnot really a PDF at all\n".utf8), named: "Broken.pdf", in: root) == .damaged)
            let empty = Data("%PDF-1.4\n1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n2 0 obj << /Type /Pages /Kids [] /Count 0 >> endobj\ntrailer << /Root 1 0 R >>\n%%EOF\n".utf8)
            let failure = comicFileFailure(empty, named: "Empty.pdf", in: root)
            #expect(failure == .nothingToImport || failure == .damaged)
        }
    }

    @Test("A page too large for memory is drawn smaller, to fit")
    func fitsAHugePageToMemory() throws {
        let (width, height) = try PDFPages.pixelSize(width: 1_000_000, height: 1_000_000)
        let bytes = Double(width) * Double(height) * 4
        #expect(bytes <= Double(PDFPages.availableMemory()) / 4 * 1.01)
        #expect(width == height)
        // No side longer than a JPEG can store, the other side kept in proportion.
        #expect(try PDFPages.pixelSize(width: 100_000, height: 1000) == (65_535, 655))
        #expect(try PDFPages.pixelSize(width: 2480, height: 3508) == (2480, 3508))
        #expect(throws: ComicFileImporter.Failure.damaged) { try PDFPages.pixelSize(width: .nan, height: 10) }
    }

    @Test("A page's turn is read as quarter turns, whatever it is written as")
    func normalisesTheRotation() {
        // Through the transform the drawing uses: each turn maps the crop box onto the bitmap.
        for rotation in [0, 90, 180, 270] {
            let transform = PDFPages.drawingTransform(cropBox: CGRect(x: 10, y: 20, width: 100, height: 50), rotation: rotation, width: 100, height: 100)
            let corners = [CGPoint(x: 10, y: 20), CGPoint(x: 110, y: 20), CGPoint(x: 10, y: 70), CGPoint(x: 110, y: 70)].map { $0.applying(transform) }
            #expect(corners.allSatisfy { (-0.001...100.001).contains($0.x) && (-0.001...100.001).contains($0.y) }, "rotation \(rotation)")
        }
    }

    /// A one-page PDF whose page draws form F1 `fanout` times, F1 draws F2 as often, and so on
    /// to `depth`, the last painting a small square; with `selfReferencing`, the last form also
    /// draws itself.
    private func nestedForms(depth: Int, fanout: Int, selfReferencing: Bool = false) -> Data {
        func stream(_ dictionary: String, _ content: String) -> String {
            "<< \(dictionary) /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream"
        }
        let draws = { (name: String) in Array(repeating: "/\(name) Do", count: fanout).joined(separator: " ") }
        var bodies = [
            "<< /Type /Catalog /Pages 2 0 R >>", "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Resources << /XObject << /F1 5 0 R >> >> /Contents 4 0 R >>",
            stream("", draws("F1")),
        ]
        for level in 1...depth {
            let number = 4 + level
            let isLast = level == depth
            let next = isLast ? (selfReferencing ? "/F\(level) \(number) 0 R" : "") : "/F\(level + 1) \(number + 1) 0 R"
            let content = "0 0 1 rg 10 10 5 5 re f" + (isLast ? (selfReferencing ? " /F\(level) Do" : "") : " " + draws("F\(level + 1)"))
            bodies.append(stream("/Type /XObject /Subtype /Form /BBox [0 0 100 100] /Resources << /XObject << \(next) >> >>", content))
        }
        var out = "%PDF-1.4\n"
        var offsets: [Int] = []
        for (index, body) in bodies.enumerated() {
            offsets.append(out.utf8.count)
            out += "\(index + 1) 0 obj\n\(body)\nendobj\n"
        }
        let xref = out.utf8.count
        out += "xref\n0 \(bodies.count + 1)\n0000000000 65535 f \n" + offsets.map { String(format: "%010d 00000 n \n", $0) }.joined()
        out += "trailer\n<< /Size \(bodies.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        return Data(out.utf8)
    }

    @Test("A page CoreGraphics would draw for ever does not hold the import: Cancel ends it at once, leaving nothing")
    func cancelsAPageThatNeverFinishesDrawing() async throws {
        try await withTemporaryDirectory { root in
            let (library, elsewhere) = try importPlaces(in: root)
            let source = elsewhere.appendingPathComponent("Bomb.pdf")
            // Fifty to the eighth power drawings of a square, from 3 KB.
            try nestedForms(depth: 8, fanout: 50).write(to: source)
            // Workers of its own, so the page left drawing does not hold back other tests' PDFs.
            let importer = ComicFileImporter(pageWorkers: PageWorkers())
            let outcome = Outcome()
            let task = Task {
                do {
                    _ = try importer.importFile(at: source, into: library, library: library)
                    outcome.set("imported")
                } catch is CancellationError {
                    outcome.set("cancelled")
                } catch {
                    outcome.set("failed: \(error)")
                }
            }
            try await Task.sleep(for: .milliseconds(500))
            #expect(outcome.value == nil, "the page was not still being drawn")
            task.cancel()
            // Watched, not awaited, so an import that does not stop fails this test rather than
            // hanging it.
            let deadline = Date().addingTimeInterval(2)
            while outcome.value == nil, Date() < deadline { try await Task.sleep(for: .milliseconds(20)) }
            #expect(outcome.value == "cancelled")
            // The staging folder went with the cancellation, though the page is still drawing.
            #expect(try storedNames(in: library).isEmpty)
            // While it draws, no other PDF is started; other files still import.
            let other = elsewhere.appendingPathComponent("Other.pdf")
            try TestPDF([TestPDF.Page(mediaBox: (20, 20), content: "0 0 1 rg 0 0 20 20 re f")]).data().write(to: other)
            #expect(throws: ComicFileImporter.Failure.previousPDFStillStopping) {
                try importer.importFile(at: other, into: library, library: library)
            }
            let archive = elsewhere.appendingPathComponent("Other.cbz")
            try TestZip([.file("1.jpg", "page")]).data().write(to: archive)
            _ = try importer.importFile(at: archive, into: library, library: library)
            #expect(try storedNames(in: library) == ["Other"])
        }
    }

    @Test("An import cancelled before it begins starts nothing that could keep the next PDF waiting")
    func startsNothingWhenAlreadyCancelled() async throws {
        try await withTemporaryDirectory { root in
            let (library, elsewhere) = try importPlaces(in: root)
            let source = elsewhere.appendingPathComponent("Book.pdf")
            try TestPDF([TestPDF.Page(mediaBox: (20, 20), content: "0 0 1 rg 0 0 20 20 re f")]).data().write(to: source)
            let workers = PageWorkers()
            let importer = ComicFileImporter(pageWorkers: workers)
            let task = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                return try importer.importFile(at: source, into: library, library: library)
            }
            await #expect(throws: CancellationError.self) { try await task.value }
            #expect(!workers.isStopping)
            #expect(try storedNames(in: library).isEmpty)
        }
    }

    @Test("At most one page is left being made: no PDF starts until a page given up on ends, and one can as soon as it has")
    func onePageLeftRunningAtMost() async throws {
        try await withTemporaryDirectory { root in
            let (library, elsewhere) = try importPlaces(in: root)
            let source = elsewhere.appendingPathComponent("Book.pdf")
            try TestPDF([TestPDF.Page(mediaBox: (20, 20), content: "0 0 1 rg 0 0 20 20 re f")]).data().write(to: source)
            let workers = PageWorkers()
            let importer = ComicFileImporter(pageWorkers: workers)
            // A worker held open, as a page CoreGraphics does not finish holds one.
            let release = DispatchSemaphore(value: 0)
            let outcome = Outcome()
            let task = Task {
                do {
                    _ = try PageWork<Int>.run(workers: workers) {
                        release.wait()
                        return 1
                    }
                    outcome.set("finished")
                } catch is CancellationError {
                    outcome.set("cancelled")
                } catch {
                    outcome.set("failed: \(error)")
                }
            }
            try await Task.sleep(for: .milliseconds(200))
            #expect(!workers.isStopping)
            task.cancel()
            let deadline = Date().addingTimeInterval(2)
            while outcome.value == nil, Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
            #expect(outcome.value == "cancelled")
            #expect(workers.isStopping)
            #expect(throws: ComicFileImporter.Failure.previousPDFStillStopping) {
                try importer.importFile(at: source, into: library, library: library)
            }
            #expect(try storedNames(in: library).isEmpty)

            // The page ends: PDFs import again.
            release.signal()
            let ended = Date().addingTimeInterval(2)
            while workers.isStopping, Date() < ended { try await Task.sleep(for: .milliseconds(10)) }
            #expect(!workers.isStopping)
            let imported = try importer.importFile(at: source, into: library, library: library)
            #expect(try storedNames(in: imported) == ["001.jpg"])
        }
    }

    @Test("Forms nested deep, drawn many times, or drawing themselves come out")
    func drawsNestedForms() throws {
        try withTemporaryDirectory { root in
            for (name, pdf) in [("fanout", nestedForms(depth: 3, fanout: 10)), ("deep", nestedForms(depth: 200, fanout: 1)),
                                ("self", nestedForms(depth: 1, fanout: 1, selfReferencing: true))] {
                let imported = try importComicFile(pdf, named: "\(name).pdf", in: root)
                #expect(try storedNames(in: imported) == ["001.jpg"], "\(name)")
            }
        }
        // The scan reads each form once: a thousand forms' worth of drawing is scanned in a
        // moment.
        try withTemporaryDirectory { root in
            let url = root.appendingPathComponent("bomb.pdf")
            try nestedForms(depth: 8, fanout: 50).write(to: url)
            let paints = try finishing(within: 2) { () -> Bool? in
                guard let page = CGPDFDocument(url as CFURL)?.page(at: 1) else { return nil }
                return PDFPageContent(of: page, cropBox: page.getBoxRect(.cropBox)).paintsOtherThanImages
            }
            #expect(paints == true)
        }
    }

    @Test("A form or a tiling pattern that draws itself, directly or through another, is drawn as CoreGraphics draws it, quickly")
    func drawsLoops() throws {
        let scan = jpeg(width: 160, height: 80)
        var scanPage = TestPDF.jpegPage(scan, pixelWidth: 160, pixelHeight: 80, width: 100, height: 50, after: " /Fm Do")
        scanPage.images["Fm"] = ("/Type /XObject /Subtype /Form /BBox [0 0 100 50]", Data("BT 3 Tr /F1 12 Tf 10 10 Td (ocr) Tj /Fm Do ET".utf8))
        let loops: [(String, Data)] = [
            ("self", nestedForms(depth: 1, fanout: 50, selfReferencing: true)),
            // F1 draws F2 fifty times, which draws F1.
            ("mutual", onePage(
                resources: "/XObject << /F1 5 0 R >>", content: "/F1 Do",
                objects: [
                    form(resources: "/XObject << /F2 6 0 R >>", content: "0 0 1 rg 0 0 5 5 re f " + Array(repeating: "/F2 Do", count: 50).joined(separator: " ")),
                    form(resources: "/XObject << /F1 5 0 R >>", content: "/F1 Do"),
                ])),
            // A pattern whose cell fills with itself.
            ("pattern", onePage(
                resources: "/Pattern << /P0 5 0 R >>", content: "/Pattern cs /P0 scn 0 0 100 100 re f",
                objects: [stream(
                    "/PatternType 1 /PaintType 1 /TilingType 1 /BBox [0 0 10 10] /XStep 10 /YStep 10 /Resources << /Pattern << /P0 5 0 R >> >>",
                    "/Pattern cs /P0 scn 0 0 5 5 re f")])),
            // A scan whose recognised text sits in a form that also draws itself: drawn, not
            // passed through, since what the loop shows is not looked into.
            ("scan", TestPDF([scanPage]).data()),
        ]
        try withTemporaryDirectory { root in
            for (name, pdf) in loops {
                let imported = try finishing(within: 5) { () -> [String] in
                    try storedNames(in: try importComicFile(pdf, named: "\(name).pdf", in: root.appendingPathComponent(name)))
                }
                #expect(imported == ["001.jpg"], "\(name)")
            }
            let scanJPEG = try Data(contentsOf: root.appendingPathComponent("scan/Documents/scan/001.jpg"))
            #expect(scanJPEG != scan)
        }
    }

    @Test("A page whose content is no stream is drawn blank, and the scan of it does not trap")
    func pageWithoutAContentStream() throws {
        // CoreGraphics makes no content stream for such a page, which Swift sees as a pointer
        // that cannot be nil: kept in the scan's array, it read back as nil and trapped.
        var pdf = String(decoding: onePage(resources: "", content: "0 0 1 rg 0 0 100 100 re f", objects: []), as: UTF8.self)
        pdf = pdf.replacingOccurrences(of: "stream\n0 0 1 rg", with: "strea}\n0 0 1 rg")
        try withTemporaryDirectory { root in
            let pages = try pdfPages(Data(pdf.utf8), in: root)
            let page = try pages.page(1)
            #expect(page.route == .drawn(width: 417, height: 417))
            #expect(halves(of: image(page.jpeg))?.top == .white)
        }
    }

    private func stream(_ dictionary: String, _ content: String) -> String {
        "<< \(dictionary) /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream"
    }

    private func form(resources: String, content: String) -> String {
        stream("/Type /XObject /Subtype /Form /BBox [0 0 100 100] /Resources << \(resources) >>", content)
    }

    /// A one-page PDF of 100 x 100 points: the page's resources and content, then `objects`,
    /// numbered from 5.
    private func onePage(resources: String, content: String, objects: [String]) -> Data {
        let bodies = [
            "<< /Type /Catalog /Pages 2 0 R >>", "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Resources << \(resources) >> /Contents 4 0 R >>",
            stream("", content),
        ] + objects
        var out = "%PDF-1.4\n"
        var offsets: [Int] = []
        for (index, body) in bodies.enumerated() {
            offsets.append(out.utf8.count)
            out += "\(index + 1) 0 obj\n\(body)\nendobj\n"
        }
        let xref = out.utf8.count
        out += "xref\n0 \(bodies.count + 1)\n0000000000 65535 f \n" + offsets.map { String(format: "%010d 00000 n \n", $0) }.joined()
        out += "trailer\n<< /Size \(bodies.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        return Data(out.utf8)
    }

    /// How an import running in a task ended, set from that task and read from the test.
    private final class Outcome: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: String?

        var value: String? { lock.withLock { stored } }

        func set(_ value: String) {
            lock.withLock { stored = value }
        }
    }

    /// A JPEG of the quadrant image drawn in `space`, which the JPEG carries as its profile.
    private func taggedJPEG(width: Int, height: Int, space: CFString) -> Data {
        taggedJPEG(width: width, height: height, space: CGColorSpace(name: space)!)
    }

    private func taggedJPEG(width: Int, height: Int, space: CGColorSpace) -> Data {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.draw(makeQuadrantImage(width: width, height: height), in: CGRect(x: 0, y: 0, width: width, height: height))
        return encode(context.makeImage()!, as: .jpeg)
    }

    /// A grey JPEG, as most manga scans are: white above, black below.
    private func greyJPEG(width: Int, height: Int, space: CFString = CGColorSpace.genericGrayGamma2_2) -> Data {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: space)!, bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: height / 2, width: width, height: height - height / 2))
        return encode(context.makeImage()!, as: .jpeg)
    }

    private func cmykJPEG(width: Int, height: Int) -> Data {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceCMYK(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        context.setFillColor(CGColor(colorSpace: CGColorSpaceCreateDeviceCMYK(), components: [0, 1, 1, 0, 1])!)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return encode(context.makeImage()!, as: .jpeg)
    }
}
