import Foundation
import Testing
@testable import OrihonCore

@Suite("EPUB pages")
struct EPUBPagesTests {
    /// An EPUB: its mimetype, a container naming `packagePath`, the package document, and
    /// `files`, each as text or bytes.
    private func epub(
        packagePath: String = "OEBPS/content.opf", manifest: String, spine: String, metadata: String = "",
        files: [(String, Data)], container: String? = nil, mimetype: Bool = true
    ) -> Data {
        let package = """
            <?xml version="1.0" encoding="UTF-8"?>
            <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">
              <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Test</dc:title>\(metadata)</metadata>
              <manifest>\(manifest)</manifest>
              <spine>\(spine)</spine>
            </package>
            """
        let containerXML = container ?? """
            <?xml version="1.0"?>
            <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
              <rootfiles><rootfile full-path="\(packagePath)" media-type="application/oebps-package+xml"/></rootfiles>
            </container>
            """
        var entries: [TestZip.Entry] = []
        if mimetype { entries.append(.file("mimetype", "application/epub+zip", method: 0)) }
        entries.append(.file("META-INF/container.xml", containerXML))
        entries.append(.file(packagePath, package))
        entries += files.map { TestZip.Entry(name: $0.0, data: $0.1) }
        return TestZip(entries).data()
    }

    private func page(_ images: [String], svg: Bool = false) -> Data {
        let body = images.map { svg ? "<svg xmlns:xlink=\"http://www.w3.org/1999/xlink\"><image xlink:href=\"\($0)\"/></svg>" : "<img src=\"\($0)\"/>" }
        return Data("<html xmlns=\"http://www.w3.org/1999/xhtml\"><body>\(body.joined())</body></html>".utf8)
    }

    private func image(_ name: String) -> Data { Data("image \(name)".utf8) }

    /// The pages imported, by their new names, as the image each was.
    private func imported(_ data: Data, in root: URL) throws -> [String: String] {
        let folder = try importComicFile(data, named: "Book.epub", in: root)
        defer { try? FileManager.default.removeItem(at: folder) }
        return try fileTree(folder).mapValues { String(decoding: $0, as: UTF8.self) }
    }

    @Test("Pages follow the spine, not the order of names, each image once at its first appearance")
    func followsTheSpine() throws {
        try withTemporaryDirectory { (root: URL) throws in
            let data = epub(
                manifest: """
                    <item id="p1" href="text/b-first.xhtml" media-type="application/xhtml+xml"/>
                    <item id="p2" href="text/a-second.xhtml" media-type="application/xhtml+xml"/>
                    <item id="i1" href="images/z.jpg" media-type="image/jpeg"/>
                    <item id="i2" href="images/a.png" media-type="image/png"/>
                    <item id="i3" href="images/m.jpg" media-type="image/jpeg"/>
                    """,
                spine: #"<itemref idref="p1"/><itemref idref="p2"/>"#,
                files: [
                    ("OEBPS/text/b-first.xhtml", page(["../images/z.jpg", "../images/a.png"])),
                    // Shown again on the next page, and once more there.
                    ("OEBPS/text/a-second.xhtml", page(["../images/a.png", "../images/m.jpg", "../images/z.jpg"])),
                    ("OEBPS/images/z.jpg", image("z")), ("OEBPS/images/a.png", image("a")), ("OEBPS/images/m.jpg", image("m")),
                ])
            #expect(try imported(data, in: root) == ["001.jpg": "image z", "002.png": "image a", "003.jpg": "image m"])
        }
    }

    @Test("SVG-wrapped pages, percent-encoded and relative paths, and tag soup are all read")
    func readsWhatRealBooksWrite() throws {
        try withTemporaryDirectory { (root: URL) throws in
            let soup = Data("""
                <html><body>
                <!-- <img src="../images/commented.jpg"> -->
                <script>var s = '<img src="../images/scripted.jpg">';</script>
                <p>An unclosed paragraph & a stray ampersand &nbsp;
                <IMG SRC='../images/second%20page.jpg' alt=unquoted>
                <img alt="no source">
                <div><img src=../images/third.jpg></div>
                <img src="../images/fourth.jpg#frag">
                <img src="http://example.com/remote.jpg"><img src="data:image/png;base64,AAAA">
                </body>
                """.utf8)
            let data = epub(
                manifest: """
                    <item id="c1" href="chapter%201/one.xhtml" media-type="application/xhtml+xml"/>
                    <item id="c2" href="chapter%201/two.xhtml" media-type="application/xhtml+xml"/>
                    """,
                spine: #"<itemref idref="c1"/><itemref idref="c2"/>"#,
                files: [
                    ("OEBPS/chapter 1/one.xhtml", page(["../images/first&amp;cover.jpg"], svg: true)),
                    ("OEBPS/chapter 1/two.xhtml", soup),
                    ("OEBPS/images/first&cover.jpg", image("1")), ("OEBPS/images/second page.jpg", image("2")),
                    ("OEBPS/images/third.jpg", image("3")), ("OEBPS/images/fourth.jpg", image("4")),
                    ("OEBPS/images/commented.jpg", image("no")), ("OEBPS/images/scripted.jpg", image("no")),
                ])
            #expect(try imported(data, in: root) == ["001.jpg": "image 1", "002.jpg": "image 2", "003.jpg": "image 3", "004.jpg": "image 4"])
        }
    }

    @Test("A document the spine lists twenty thousand times is read once")
    func readsARepeatedDocumentOnce() throws {
        try withTemporaryDirectory { (root: URL) throws in
            // A megabyte of markup showing one image, listed over and over: read each time, it
            // took hours.
            let markup = Data(("<html><body>" + String(repeating: "<p>text</p>", count: 90_000) + "<img src=\"a.jpg\"/></body></html>").utf8)
            let data = epub(
                manifest: #"<item id="p" href="p.xhtml" media-type="application/xhtml+xml"/><item id="a" href="a.jpg" media-type="image/jpeg"/>"#,
                spine: String(repeating: #"<itemref idref="p"/>"#, count: 20_000),
                files: [("OEBPS/p.xhtml", markup), ("OEBPS/a.jpg", image("a"))])
            let pages = try finishing(within: 2) { [self] in try imported(data, in: root) }
            #expect(pages == ["001.jpg": "image a"])
        }
    }

    @Test("A script or style closed on itself, or prefixed, hides nothing after it")
    func scriptsAndStylesHideNothing() throws {
        try withTemporaryDirectory { (root: URL) throws in
            let page = Data("""
                <html><head><script src="fixed.js"/><style/><svg:style>.x { }</svg:style></head>
                <body><img src="1.jpg"/><script type="text/javascript">var s = '<img src="no.jpg">';</script><img src="2.jpg"/></body></html>
                """.utf8)
            let data = epub(
                manifest: #"<item id="p" href="p.xhtml" media-type="application/xhtml+xml"/>"#, spine: #"<itemref idref="p"/>"#,
                files: [("OEBPS/p.xhtml", page), ("OEBPS/1.jpg", image("1")), ("OEBPS/2.jpg", image("2")), ("OEBPS/no.jpg", image("no"))])
            #expect(try imported(data, in: root) == ["001.jpg": "image 1", "002.jpg": "image 2"])
        }
    }

    @Test("An EPUB whose entries are stored as ./OEBPS/… is read")
    func readsDotSlashEntries() throws {
        try withTemporaryDirectory { (root: URL) throws in
            var entries: [TestZip.Entry] = [.file("mimetype", "application/epub+zip", method: 0)]
            entries.append(.file("./META-INF/container.xml", #"<container><rootfiles><rootfile full-path="OEBPS/c.opf" media-type="application/oebps-package+xml"/></rootfiles></container>"#))
            entries.append(.file("./OEBPS/c.opf", #"<package><manifest><item id="p" href="text/p.xhtml" media-type="application/xhtml+xml"/></manifest><spine><itemref idref="p"/></spine></package>"#))
            entries.append(TestZip.Entry(name: "./OEBPS/text/p.xhtml", data: page(["../images/1.jpg"])))
            entries.append(TestZip.Entry(name: "./OEBPS/images/1.jpg", data: image("1")))
            #expect(try imported(TestZip(entries).data(), in: root) == ["001.jpg": "image 1"])
        }
    }

    @Test("A package document in the encoding it declares keeps its pages")
    func readsADeclaredEncoding() throws {
        try withTemporaryDirectory { (root: URL) throws in
            for (declared, encoding, folder) in [("Shift_JIS", String.Encoding.shiftJIS, "第1話"), ("EUC-KR", String.Encoding(rawValue: 0x8000_0940), "제1화")] {
                let book = try legacyBook(declaring: declared, folder: folder) { try #require($0.data(using: encoding)) }
                // Read as UTF-8 these paths matched nothing, and the book came out with no page.
                #expect(try imported(book, in: root) == ["001.jpg": "image 2", "002.jpg": "image 1"], "\(declared)")
            }
        }
    }

    /// An EPUB whose package document and one page document both declare `declared` and are
    /// stored as `bytes` makes of them, with two pages in `folder`, shown in the order 2, 1.
    private func legacyBook(declaring declared: String, folder: String, bytes: (String) throws -> Data) throws -> Data {
        let package = """
            <?xml version='1.0' encoding="\(declared)" ?>
            <package xmlns="http://www.idpf.org/2007/opf" version="2.0">
              <manifest>
                <item id="p" href="p.xhtml" media-type="application/xhtml+xml"/>
                <item id="a" href="\(folder)/001.jpg" media-type="image/jpeg"/>
                <item id="b" href="\(folder)/002.jpg" media-type="image/jpeg"/>
              </manifest>
              <spine><itemref idref="p"/></spine>
            </package>
            """
        let pageDocument = """
            <?xml version="1.0" encoding="\(declared)"?>
            <html><body><img src="\(folder)/002.jpg"/><img src="\(folder)/001.jpg"/></body></html>
            """
        return TestZip([
            .file("mimetype", "application/epub+zip", method: 0),
            .file("META-INF/container.xml", #"<container><rootfiles><rootfile full-path="content.opf"/></rootfiles></container>"#),
            TestZip.Entry(name: "content.opf", data: try bytes(package)),
            TestZip.Entry(name: "p.xhtml", data: try bytes(pageDocument)),
            TestZip.Entry(name: "\(folder)/001.jpg", data: image("1")),
            TestZip.Entry(name: "\(folder)/002.jpg", data: image("2")),
        ]).data()
    }

    private func encoding(_ encoding: CFStringEncodings) -> String.Encoding {
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(encoding.rawValue)))
    }

    @Test("A legacy encoding's name is read as the wider encoding Windows wrote under it")
    func readsWindowsCodePages() throws {
        try withTemporaryDirectory { (root: URL) throws in
            // Each folder's name has a character the named standard lacks and its Windows
            // superset has: a circled number, a rare Hangul syllable, a rare Han character. Read
            // strictly, one such character failed the whole document and every page was lost.
            for (declared, narrow, wide, folder) in [
                ("Shift_JIS", CFStringEncodings.shiftJIS, CFStringEncodings.dosJapanese, "第①話"),
                ("EUC-KR", .EUC_KR, .dosKorean, "똠방 1화"),
                ("ks_c_5601-1987", .EUC_KR, .dosKorean, "똠방 1화"),
                ("GB2312", .EUC_CN, .GB_18030_2000, "㐀 第1话"),
                ("GBK", .EUC_CN, .GB_18030_2000, "㐀 第1话"),
            ] {
                #expect(folder.data(using: encoding(narrow)) == nil, "\(declared): the test needs a name outside the narrow encoding")
                let book = try legacyBook(declaring: declared, folder: folder) { try #require($0.data(using: self.encoding(wide))) }
                #expect(try imported(book, in: root) == ["001.jpg": "image 2", "002.jpg": "image 1"], "\(declared)")
            }
        }
    }

    @Test("A legacy document that is also valid UTF-8 is read as declared when that names the book's files")
    func choosesTheReadingThatNamesTheBooksFiles() throws {
        try withTemporaryDirectory { (root: URL) throws in
            // ISO-2022-JP is seven-bit, so always valid UTF-8; in EUC-KR "화" is two bytes that
            // are one valid UTF-8 character. A rule that took valid UTF-8 for UTF-8 read both
            // wrongly and lost the pages under these folders.
            for (declared, encoding, folder) in [
                ("ISO-2022-JP", String.Encoding.iso2022JP, "第1話"),
                ("EUC-KR", String.Encoding(rawValue: 0x8000_0940), "1화"),
            ] {
                var documents: [Data] = []
                let book = try legacyBook(declaring: declared, folder: folder) {
                    let data = try #require($0.data(using: encoding))
                    documents.append(data)
                    return data
                }
                #expect(documents.allSatisfy { String(data: $0, encoding: .utf8) != nil }, "\(declared): the test needs documents that are valid UTF-8 too")
                #expect(try imported(book, in: root) == ["001.jpg": "image 2", "002.jpg": "image 1"], "\(declared)")
            }
        }
    }

    @Test("A document that is UTF-8 is read as UTF-8, whatever encoding it declares")
    func believesTheBytesOverTheDeclaration() throws {
        try withTemporaryDirectory { (root: URL) throws in
            let folder = "café 제1화 第1話"
            // An editor re-saves a file as UTF-8 and leaves the declaration; a writer that works
            // in UTF-16 strings declares UTF-16 on what it then stores as UTF-8.
            for declared in ["ISO-8859-1", "windows-1252", "US-ASCII", "Shift_JIS", "EUC-KR", "GB2312", "Big5",
                             "UTF-16", "UTF-16LE", "UTF-16BE", "UCS-2", "ISO-10646-UCS-2", "UTF-32", "no-such-encoding"] {
                let book = try legacyBook(declaring: declared, folder: folder) { Data($0.utf8) }
                #expect(try imported(book, in: root) == ["001.jpg": "image 2", "002.jpg": "image 1"], "\(declared)")
            }
            // UTF-8's own byte-order mark settles it too.
            let marked = try legacyBook(declaring: "Shift_JIS", folder: folder) { Data([0xEF, 0xBB, 0xBF]) + Data($0.utf8) }
            #expect(try imported(marked, in: root) == ["001.jpg": "image 2", "002.jpg": "image 1"])
        }
    }

    @Test("A cover the spine does not show is not made a page; one it shows stays where it is shown")
    func leavesAnUnshownCoverOut() throws {
        try withTemporaryDirectory { (root: URL) throws in
            let files: [(String, Data)] = [("OEBPS/p.xhtml", page(["inside.jpg"])), ("OEBPS/inside.jpg", image("inside")), ("OEBPS/cover.jpg", image("cover"))]
            let manifest = """
                <item id="p" href="p.xhtml" media-type="application/xhtml+xml"/>
                <item id="inside" href="inside.jpg" media-type="image/jpeg"/>
                """
            // EPUB 3's property.
            let three = epub(manifest: manifest + #"<item id="cv" href="cover.jpg" media-type="image/jpeg" properties="cover-image"/>"#,
                             spine: #"<itemref idref="p"/>"#, files: files)
            #expect(try imported(three, in: root) == ["001.jpg": "image inside"])
            // EPUB 2's meta.
            let two = epub(manifest: manifest + #"<item id="cv" href="cover.jpg" media-type="image/jpeg"/>"#,
                           spine: #"<itemref idref="p"/>"#, metadata: #"<meta name="cover" content="cv"/>"#, files: files)
            #expect(try imported(two, in: root) == ["001.jpg": "image inside"])
            // A cover the spine shows stays where it is shown.
            let shown = epub(manifest: manifest + #"<item id="cv" href="cover.jpg" media-type="image/jpeg" properties="cover-image"/>"#,
                             spine: #"<itemref idref="p"/>"#,
                             files: [("OEBPS/p.xhtml", page(["inside.jpg", "cover.jpg"])), ("OEBPS/inside.jpg", image("inside")), ("OEBPS/cover.jpg", image("cover"))])
            #expect(try imported(shown, in: root) == ["001.jpg": "image inside", "002.jpg": "image cover"])
        }
    }

    @Test("With no image in the spine, the manifest's images are the pages, by natural name order, cover first")
    func fallsBackToTheManifest() throws {
        try withTemporaryDirectory { (root: URL) throws in
            let data = epub(
                manifest: """
                    <item id="t" href="text.xhtml" media-type="application/xhtml+xml"/>
                    <item id="i10" href="img/p10.jpg" media-type="image/jpeg"/>
                    <item id="i2" href="img/p2.jpg" media-type="image/jpeg"/>
                    <item id="i1" href="img/p1" media-type="image/png"/>
                    <item id="cv" href="img/zz-cover.jpg" media-type="image/jpeg" properties="cover-image"/>
                    <item id="svg" href="img/art.svg" media-type="image/svg+xml"/>
                    """,
                spine: #"<itemref idref="t"/>"#,
                files: [
                    ("OEBPS/text.xhtml", Data("<html><body><p>Words only.</p></body></html>".utf8)),
                    ("OEBPS/img/p10.jpg", image("10")), ("OEBPS/img/p2.jpg", image("2")), ("OEBPS/img/p1", image("1")),
                    ("OEBPS/img/zz-cover.jpg", image("cover")), ("OEBPS/img/art.svg", image("svg")),
                ])
            // An image whose name has no extension takes its media type's; an SVG is no page.
            #expect(try imported(data, in: root) == ["001.jpg": "image cover", "002.png": "image 1", "003.jpg": "image 2", "004.jpg": "image 10"])
        }
    }

    @Test("A package document at the top or deep in folders, a spine item that is an image, and a case slip are found")
    func findsThePackageAnywhere() throws {
        try withTemporaryDirectory { (root: URL) throws in
            let top = epub(packagePath: "book.opf", manifest: #"<item id="a" href="pic.jpg" media-type="image/jpeg"/>"#,
                           spine: #"<itemref idref="a"/>"#, files: [("pic.jpg", image("top"))])
            #expect(try imported(top, in: root) == ["001.jpg": "image top"])
            let deep = epub(packagePath: "a/b/c/package.opf", manifest: """
                <item id="p" href="../x/p.xhtml" media-type="application/xhtml+xml"/>
                """, spine: #"<itemref idref="p"/>"#,
                files: [("a/b/x/p.xhtml", page(["../../IMAGES/Pic.JPG"])), ("a/images/pic.jpg", image("deep"))])
            #expect(try imported(deep, in: root) == ["001.jpg": "image deep"])
        }
    }

    @Test("A package document that is not well-formed XML is still read")
    func readsABrokenPackage() throws {
        try withTemporaryDirectory { (root: URL) throws in
            let broken = """
                <package><metadata><dc:title>Tom & Jerry</dc:title></metadata>
                <manifest><item id="p" href="p.xhtml" media-type="application/xhtml+xml"><item id="i" href="i.png" media-type="image/png"></manifest>
                <spine><itemref idref="p"></spine>
                """
            var entries: [TestZip.Entry] = [.file("mimetype", "application/epub+zip", method: 0)]
            entries.append(.file("META-INF/container.xml", #"<container><rootfiles><rootfile full-path="c.opf" media-type="application/oebps-package+xml"/></rootfiles></container>"#))
            entries.append(.file("c.opf", broken))
            entries.append(TestZip.Entry(name: "p.xhtml", data: page(["i.png"])))
            entries.append(TestZip.Entry(name: "i.png", data: image("i")))
            #expect(try imported(TestZip(entries).data(), in: root) == ["001.png": "image i"])
        }
    }

    @Test("An EPUB with no image has nothing to import; one with no package document is damaged")
    func refusals() throws {
        try withTemporaryDirectory { (root: URL) throws in
            let words = epub(manifest: #"<item id="t" href="t.xhtml" media-type="application/xhtml+xml"/>"#, spine: #"<itemref idref="t"/>"#,
                             files: [("OEBPS/t.xhtml", Data("<p>Only words.</p>".utf8))])
            #expect(comicFileFailure(words, named: "Novel.epub", in: root) == .nothingToImport)
            let noPackage = epub(manifest: "", spine: "", files: [("OEBPS/x.jpg", image("x"))],
                                 container: #"<container><rootfiles><rootfile full-path="missing.opf"/></rootfiles></container>"#)
            #expect(comicFileFailure(noPackage, named: "Broken.epub", in: root) == .damaged)
            // A page stored encrypted, which no DRM check looks for: the archive's own encryption.
            var entries: [TestZip.Entry] = [.file("mimetype", "application/epub+zip", method: 0)]
            entries.append(.file("META-INF/container.xml", #"<container><rootfiles><rootfile full-path="c.opf"/></rootfiles></container>"#))
            entries.append(.file("c.opf", #"<package><manifest><item id="i" href="i.jpg" media-type="image/jpeg"/></manifest><spine><itemref idref="i"/></spine></package>"#))
            var locked = TestZip.Entry(name: "i.jpg", data: image("i"), method: 0)
            locked.flags |= 1
            entries.append(locked)
            #expect(comicFileFailure(TestZip(entries).data(), named: "Locked.epub", in: root) == .passwordProtected)
        }
    }

    @Test("An archive is an EPUB by its mimetype or its container, and a CBZ otherwise")
    func detection() throws {
        try withTemporaryDirectory { (root: URL) throws in
            func isEPUB(_ entries: [TestZip.Entry]) throws -> Bool {
                let url = root.appendingPathComponent(UUID().uuidString)
                try TestZip(entries).data().write(to: url)
                return try EPUBPages.isEPUB(try ZipArchive(file: ReadOnlyFile(path: url.path)))
            }
            #expect(try isEPUB([.file("mimetype", "application/epub+zip\n", method: 0)]))
            #expect(try isEPUB([.file("META-INF/container.xml", "<container/>")]))
            #expect(try !isEPUB([.file("mimetype", "application/zip", method: 0), .file("1.jpg", "x")]))
            #expect(try !isEPUB([.file("1.jpg", "x")]))
        }
    }

    @Test("Markup made to make a scan quadratic is read in one pass: megabytes in well under a second")
    func readsPathologicalMarkupInLinearTime() throws {
        // A "name" of a million letters ending as a style, then a quarter of a million near-miss
        // end tags: the end tag was searched for with the whole name as the pattern.
        let longName = Data(("<p:" + String(repeating: "a", count: 1_000_000) + ":style>" + String(repeating: "</p:aaaa>", count: 250_000)
            + "<img src=\"1.jpg\"/>").utf8)
        // A script never closed, among hundreds of thousands of end tags that are almost its own.
        let nearMisses = Data(("<img src=\"0.jpg\"/><script>" + String(repeating: "</scriptx>", count: 300_000) + "<img src=\"no.jpg\"/>").utf8)
        // Hundreds of thousands of tags, each a script or style closed at once.
        let many = Data((String(repeating: "<script></script><style/>", count: 120_000) + "<img src=\"2.jpg\"/>").utf8)
        for (document, expected) in [(longName, ["1.jpg"]), (nearMisses, ["0.jpg"]), (many, ["2.jpg"])] {
            #expect(document.count > 2_000_000)
            let references = try finishing(within: 1) { () -> [String] in
                var found: [String] = []
                try EPUBPages.forEachImageReference(in: document) { found.append($0) }
                return found
            }
            #expect(references == expected)
        }
    }

    @Test("An attribute of exactly the name wanted wins over a prefixed one, every time")
    func exactAttributeNamesWin() throws {
        // "a:id" and "a:href" sort before "id" and "href": only the exact name keeps them out.
        let document = Data("""
            <package xmlns="http://www.idpf.org/2007/opf" xmlns:a="urn:example"><manifest>
            <item a:id="prefixed" id="plain" a:href="other.jpg" href="a.jpg" media-type="image/jpeg"/>
            <item id="twice" href="first.jpg" media-type="image/jpeg"/>
            <item id="twice" href="second.jpg" media-type="image/jpeg"/>
            </manifest><spine><itemref idref="plain"/><itemref idref="twice"/></spine></package>
            """.utf8)
        let entries = ["a.jpg": 7, "other.jpg": 8, "first.jpg": 9, "second.jpg": 10]
        for _ in 0..<20 {
            let package = try EPUBPages.Package(document) { href in entries[href].map { ($0, href) } }
            #expect(package.spine == ["plain", "twice"])
            #expect(package.items["plain"]?.entry == 7)
            #expect(package.items["prefixed"] == nil)
            // An id given twice names what it named first.
            #expect(package.items["twice"]?.entry == 9)
        }
    }

    @Test("A package of one tag with a hundred thousand attributes is read in a moment, keeping none of them")
    func readsAPackageOfOneHugeTag() throws {
        // The system's XML parser took time growing with the square of the attribute count.
        let attributes = (0..<100_000).map { " a\($0)=\"\"" }.joined()
        let document = Data(("<package><manifest><item id=\"p\" href=\"a.jpg\" media-type=\"image/jpeg\"\(attributes)/></manifest>"
            + "<spine><itemref idref=\"p\"\(attributes)/></spine></package>").utf8)
        // Linear here: under a second on a debug build, alone. The system parser took nine.
        let package = try finishing(within: 3) { try EPUBPages.Package(document) { $0 == "a.jpg" ? (3, "a.jpg") : nil } }
        #expect(package?.spine == ["p"])
        #expect(package?.items["p"]?.entry == 3)
    }

    @Test("A manifest image is told by its file's own name, whatever its reference carries")
    func manifestImagesByTheirFile() throws {
        let document = Data(#"<package><manifest><item id="i" href="a.jpg?v=1"/><item id="t" href="t.xhtml"/></manifest><spine/></package>"#.utf8)
        let package = try EPUBPages.Package(document) { href in href.hasPrefix("a.jpg") ? (1, "OEBPS/a.jpg") : (2, "OEBPS/t.xhtml") }
        #expect(package.images.keys.sorted() == [1])
    }

    @Test("References resolve against their document's folder, decoded, and never out of the archive")
    func resolvesReferences() {
        #expect(EPUBPages.resolve("../images/a%20b.jpg", from: ["OEBPS", "text"]) == "OEBPS/images/a b.jpg")
        #expect(EPUBPages.resolve("./a.jpg?x=1#top", from: ["OEBPS"]) == "OEBPS/a.jpg")
        #expect(EPUBPages.resolve("/root.jpg", from: ["OEBPS"]) == "root.jpg")
        #expect(EPUBPages.resolve("../../../etc/passwd", from: ["OEBPS"]) == nil)
        #expect(EPUBPages.resolve("%2E%2E/%2E%2E/x.jpg", from: ["OEBPS"]) == nil)
        #expect(EPUBPages.resolve("https://example.com/a.jpg", from: []) == nil)
        #expect(EPUBPages.resolve("data:image/png;base64,AAAA", from: []) == nil)
        #expect(EPUBPages.resolve("", from: ["OEBPS"]) == nil)
        #expect(EPUBPages.resolve("이미지/표지.jpg", from: ["OEBPS"]) == "OEBPS/이미지/표지.jpg")
    }
}
