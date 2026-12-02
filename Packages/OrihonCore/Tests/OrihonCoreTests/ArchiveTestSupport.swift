import Foundation
import zlib

/// Writes ZIP archives for tests, with every field the reader looks at open to be set wrong on
/// purpose. Names are UTF-8 with the UTF-8 flag unless given as raw bytes.
struct TestZip {
    struct Entry {
        var name: [UInt8]
        var data: Data
        /// 0 stored, 8 deflated; anything else is written as stored bytes under that number.
        var method: UInt16 = 8
        var flags: UInt16 = 0
        var hostSystem: UInt8 = 3
        /// The Unix mode for the external attributes' high half; a regular file's by default.
        var unixMode: UInt32 = 0o100644
        /// Extra field bytes, in the local and the central header alike.
        var extra: [UInt8] = []
        /// Values written instead of the true ones.
        var crc: UInt32?
        var uncompressedSize: UInt64?
        var compressedSize: UInt64?
        /// The data as written, instead of what `method` makes of `data`.
        var payload: Data?
        /// Sizes and offset in a ZIP64 extra field, the header fields saturated.
        var zip64 = false
        /// Where the central directory says the local header is, instead of where it is.
        var localHeaderOffset: UInt64?
        /// Sizes and CRC left out of the local header and written after the data, as a writer that
        /// streams does (general purpose bit 3).
        var dataDescriptor = false {
            didSet { if dataDescriptor { flags |= 0x0008 } else { flags &= ~0x0008 } }
        }

        init(name: String, data: Data, method: UInt16 = 8) {
            self.name = Array(name.utf8)
            self.data = data
            self.method = method
            if name.utf8.contains(where: { $0 >= 0x80 }) { flags |= 0x0800 }
        }

        init(rawName: [UInt8], data: Data, method: UInt16 = 0) {
            name = rawName
            self.data = data
            self.method = method
        }

        static func file(_ name: String, _ text: String, method: UInt16 = 8) -> Entry {
            Entry(name: name, data: Data(text.utf8), method: method)
        }

        static func folder(_ name: String) -> Entry {
            var entry = Entry(name: name.hasSuffix("/") ? name : name + "/", data: Data(), method: 0)
            entry.unixMode = 0o040755
            return entry
        }

        static func link(_ name: String, to target: String) -> Entry {
            var entry = Entry(name: name, data: Data(target.utf8), method: 0)
            entry.unixMode = 0o120777
            return entry
        }
    }

    var entries: [Entry]
    var comment = Data()
    /// Bytes before the archive, as a self-extracting stub puts there.
    var prefix = Data()
    /// Bytes after the archive's end record.
    var suffix = Data()
    /// Bytes at the end of the central directory and counted in its size: a digital signature
    /// record, or a writer's padding.
    var directoryTail = Data()
    /// A ZIP64 end record and locator, with the end record's fields saturated.
    var zip64End = false
    /// Values written into the end records instead of the true ones.
    var declaredCount: UInt64?
    var disk: UInt16 = 0

    init(_ entries: [Entry]) {
        self.entries = entries
    }

    func data() -> Data {
        var out = prefix
        var central = Data()
        for entry in entries {
            let payload = entry.payload ?? (entry.method == 8 ? deflate(entry.data) : entry.data)
            let crc = entry.crc ?? crc32(of: entry.data)
            let uncompressed = entry.uncompressedSize ?? UInt64(entry.data.count)
            let compressed = entry.compressedSize ?? UInt64(payload.count)
            let offset = UInt64(out.count - prefix.count)
            var extra = entry.extra
            if entry.zip64 {
                var field = Data()
                field.append(le16(0x0001))
                field.append(le16(24))
                field.append(le64(uncompressed))
                field.append(le64(compressed))
                field.append(le64(entry.localHeaderOffset ?? offset))
                extra = Array(field) + extra
            }
            let size32 = { (value: UInt64) in entry.zip64 ? UInt32.max : UInt32(truncatingIfNeeded: value) }
            // Local header.
            out.append(le32(0x0403_4B50))
            out.append(le16(entry.zip64 ? 45 : 20))
            out.append(le16(entry.flags))
            out.append(le16(entry.method))
            out.append(le16(0))
            out.append(le16(0x21))
            out.append(le32(entry.dataDescriptor ? 0 : crc))
            out.append(le32(entry.dataDescriptor ? 0 : size32(compressed)))
            out.append(le32(entry.dataDescriptor ? 0 : size32(uncompressed)))
            out.append(le16(UInt16(entry.name.count)))
            out.append(le16(UInt16(extra.count)))
            out.append(contentsOf: entry.name)
            out.append(contentsOf: extra)
            out.append(payload)
            if entry.dataDescriptor {
                out.append(le32(0x0807_4B50))
                out.append(le32(crc))
                out.append(le32(UInt32(truncatingIfNeeded: compressed)))
                out.append(le32(UInt32(truncatingIfNeeded: uncompressed)))
            }
            // Central header.
            central.append(le32(0x0201_4B50))
            central.append(le16(UInt16(entry.hostSystem) << 8 | 63))
            central.append(le16(entry.zip64 ? 45 : 20))
            central.append(le16(entry.flags))
            central.append(le16(entry.method))
            central.append(le16(0))
            central.append(le16(0x21))
            central.append(le32(crc))
            central.append(le32(size32(compressed)))
            central.append(le32(size32(uncompressed)))
            central.append(le16(UInt16(entry.name.count)))
            central.append(le16(UInt16(extra.count)))
            central.append(le16(0))
            central.append(le16(0))
            central.append(le16(0))
            central.append(le32(entry.unixMode << 16))
            central.append(le32(entry.zip64 ? UInt32.max : UInt32(truncatingIfNeeded: entry.localHeaderOffset ?? offset)))
            central.append(contentsOf: entry.name)
            central.append(contentsOf: extra)
        }
        central.append(directoryTail)
        let directoryOffset = UInt64(out.count - prefix.count)
        out.append(central)
        let count = declaredCount ?? UInt64(entries.count)
        if zip64End {
            let recordOffset = UInt64(out.count - prefix.count)
            out.append(le32(0x0606_4B50))
            out.append(le64(44))
            out.append(le16(45))
            out.append(le16(45))
            out.append(le32(UInt32(disk)))
            out.append(le32(UInt32(disk)))
            out.append(le64(count))
            out.append(le64(count))
            out.append(le64(UInt64(central.count)))
            out.append(le64(directoryOffset))
            out.append(le32(0x0706_4B50))
            out.append(le32(0))
            out.append(le64(recordOffset))
            out.append(le32(1))
        }
        out.append(le32(0x0605_4B50))
        out.append(le16(zip64End ? 0xFFFF : disk))
        out.append(le16(zip64End ? 0xFFFF : disk))
        out.append(le16(zip64End ? 0xFFFF : UInt16(truncatingIfNeeded: count)))
        out.append(le16(zip64End ? 0xFFFF : UInt16(truncatingIfNeeded: count)))
        out.append(le32(zip64End ? UInt32.max : UInt32(central.count)))
        out.append(le32(zip64End ? UInt32.max : UInt32(directoryOffset)))
        out.append(le16(UInt16(comment.count)))
        out.append(comment)
        out.append(suffix)
        return out
    }
}

/// Raw deflate, which is what ZIP's method 8 holds.
func deflate(_ data: Data) -> Data {
    guard !data.isEmpty else { return Data([0x03, 0x00]) }
    return try! (data as NSData).compressed(using: .zlib) as Data
}

func crc32(of data: Data) -> UInt32 {
    UInt32(data.withUnsafeBytes { zlib.crc32(0, $0.baseAddress?.assumingMemoryBound(to: Bytef.self), uInt($0.count)) })
}

func le16(_ value: UInt16) -> Data { Data([UInt8(value & 0xFF), UInt8(value >> 8)]) }
func le32(_ value: UInt32) -> Data { Data((0..<4).map { UInt8((value >> (8 * $0)) & 0xFF) }) }
func le64(_ value: UInt64) -> Data { Data((0..<8).map { UInt8((value >> (8 * UInt64($0))) & 0xFF) }) }

/// Bytes that are not the same from one test run to the next only by chance: a fixed sequence
/// that deflate cannot shrink much, so a file of it is about as large compressed.
func noise(_ count: Int, seed: UInt64 = 1) -> Data {
    var state = seed &* 0x9E37_79B9_7F4A_7C15 | 1
    var bytes = [UInt8](repeating: 0, count: count)
    for index in bytes.indices {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        bytes[index] = UInt8(truncatingIfNeeded: state)
    }
    return Data(bytes)
}

/// Writes PDFs by hand for tests, object by object, so a page can be exactly what a test needs:
/// one JPEG filling it, a rotation, invisible text, a CMYK image.
struct TestPDF {
    struct Page {
        var mediaBox: (width: Double, height: Double)
        var content: String
        /// Image XObjects by resource name: the stream's dictionary entries and its data.
        var images: [String: (dictionary: String, data: Data)] = [:]
        var rotate: Int?
        var extraResources = ""
        /// `[x0 y0 x1 y1]`, when the page has a crop box.
        var cropBox: String?
        /// An ICC profile written as a stream of `iccComponents` components, which image
        /// dictionaries refer to as `ICCREF`.
        var iccProfile: Data?
        var iccComponents = 3
    }

    var pages: [Page]

    init(_ pages: [Page]) {
        self.pages = pages
    }

    /// A page that draws `jpeg`, `pixelWidth` x `pixelHeight` and of `colorSpace`, filling a
    /// media box of `width` x `height` points.
    static func jpegPage(
        _ jpeg: Data, pixelWidth: Int, pixelHeight: Int, width: Double, height: Double, colorSpace: String = "/DeviceRGB",
        rotate: Int? = nil, before: String = "", after: String = "", extraDictionary: String = ""
    ) -> Page {
        Page(
            mediaBox: (width, height),
            content: "\(before)q \(width) 0 0 \(height) 0 0 cm /Im0 Do Q\(after)",
            images: ["Im0": (
                "/Type /XObject /Subtype /Image /Width \(pixelWidth) /Height \(pixelHeight) /ColorSpace \(colorSpace) /BitsPerComponent 8 /Filter /DCTDecode\(extraDictionary)",
                jpeg)],
            rotate: rotate)
    }

    func data() -> Data {
        var objects: [Data] = []
        func add(_ body: Data) -> Int {
            objects.append(body)
            return objects.count
        }
        func text(_ string: String) -> Data { Data(string.utf8) }
        func stream(_ dictionary: String, _ data: Data) -> Data {
            text("<< \(dictionary) /Length \(data.count) >>\nstream\n") + data + text("\nendstream")
        }
        // 1 catalog, 2 pages; the rest follow.
        objects = [Data(), Data()]
        var kids: [Int] = []
        for page in pages {
            var xobjects = ""
            let profile = page.iccProfile.map { add(stream("/N \(page.iccComponents)", $0)) }
            for (name, image) in page.images.sorted(by: { $0.key < $1.key }) {
                let dictionary = profile.map { image.dictionary.replacingOccurrences(of: "ICCREF", with: "\($0) 0 R") } ?? image.dictionary
                let number = add(stream(dictionary, image.data))
                xobjects += "/\(name) \(number) 0 R "
            }
            let font = add(text("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"))
            let content = add(stream("", text(page.content)))
            let rotate = (page.rotate.map { " /Rotate \($0)" } ?? "") + (page.cropBox.map { " /CropBox \($0)" } ?? "")
            let pageObject = add(text(
                "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 \(page.mediaBox.width) \(page.mediaBox.height)]\(rotate) "
                    + "/Resources << /XObject << \(xobjects)>> /Font << /F1 \(font) 0 R >> \(page.extraResources)>> /Contents \(content) 0 R >>"))
            kids.append(pageObject)
        }
        objects[0] = text("<< /Type /Catalog /Pages 2 0 R >>")
        objects[1] = text("<< /Type /Pages /Kids [\(kids.map { "\($0) 0 R" }.joined(separator: " "))] /Count \(kids.count) >>")

        var out = text("%PDF-1.4\n%\u{E2}\u{E3}\u{CF}\u{D3}\n")
        var offsets: [Int] = []
        for (index, body) in objects.enumerated() {
            offsets.append(out.count)
            out += text("\(index + 1) 0 obj\n") + body + text("\nendobj\n")
        }
        let xref = out.count
        out += text("xref\n0 \(objects.count + 1)\n0000000000 65535 f \n")
        for offset in offsets { out += text(String(format: "%010d 00000 n \n", offset)) }
        out += text("trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n")
        return out
    }
}
