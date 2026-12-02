/// Which kind of file a comic file is, told from its first bytes and never from its name: a
/// `.cbr` that is really a ZIP is read as a ZIP, and a `.cbz` that is really a RAR is refused as a
/// RAR.
enum ComicFileKind: Equatable {
    /// A ZIP archive: a CBZ, or an EPUB, which is a ZIP holding a book.
    case zip
    case pdf
    /// Formats recognised only to say they are not read.
    case rar
    case sevenZip

    /// How many bytes from the start `detect` looks at: a PDF's header may come after other
    /// bytes, within the first 1024, as readers allow.
    static let headLength = 1024

    /// The kind of a file whose first bytes are `head` (up to `headLength` of them), or `nil` for
    /// none of these.
    static func detect(_ head: [UInt8]) -> ComicFileKind? {
        func starts(with signature: [UInt8]) -> Bool { head.starts(with: signature) }
        // A local file header, the end of an empty archive's directory, or a spanned archive's
        // marker before its first header.
        if starts(with: [0x50, 0x4B, 0x03, 0x04]) || starts(with: [0x50, 0x4B, 0x05, 0x06]) || starts(with: [0x50, 0x4B, 0x07, 0x08]) {
            return .zip
        }
        // RAR 1.5 to 4 ends its marker with 0x00, RAR 5 with 0x01 0x00.
        if starts(with: [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07]) { return .rar }
        if starts(with: [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]) { return .sevenZip }
        let marker: [UInt8] = Array("%PDF-".utf8)
        let window = head.prefix(headLength)
        if window.count >= marker.count {
            for start in window.startIndex...(window.endIndex - marker.count) where window[start..<(start + marker.count)].elementsEqual(marker) {
                return .pdf
            }
        }
        return nil
    }
}
