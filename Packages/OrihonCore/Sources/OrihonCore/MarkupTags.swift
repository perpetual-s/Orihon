import Foundation

/// Finds the start tags in HTML, XHTML or XML without needing it to be well formed: the pages of
/// real EPUBs are often tag soup (an unclosed tag, an unescaped "&", HTML entities XML does not
/// know), and an XML parser stops at the first such slip with everything after it unread.
///
/// Comments, CDATA sections, declarations, processing instructions and end tags are passed
/// over, as is the text inside `script` and `style` (prefixed too, as `svg:style`), so a tag
/// written in them is not taken for one; a self-closing `<script/>` has no text to pass over.
/// Tag and attribute names are lowercased, and a prefixed name (`svg:image`, `xlink:href`) is
/// also found by its local name. Only the attributes asked for are kept, so a tag of millions of
/// attributes costs no memory for them. Attribute values may be quoted either way or not at all,
/// and their character references are decoded.
///
/// One pass over the bytes, read in place, with no backtracking: every search moves on from
/// where the last ended and looks only for markers of a few bytes, so the work is linear in the
/// document whatever it holds. A run of name characters longer than `nameLengthLimit` is text,
/// not a tag. Only the tags asked for are made into strings, so a document of millions of other
/// tags costs no memory for them. Looks for the calling task's cancellation every megabyte, in
/// every search too.
enum MarkupTags {
    /// The longest tag name taken for one, prefix included, in bytes: HTML's longest names have
    /// a dozen letters and XML's a few dozen with their prefix. Longer is text.
    static let nameLengthLimit = 256

    struct Tag: Equatable {
        /// The local name, lowercased: `image` for `<svg:image>`.
        let name: String
        /// Each attribute asked for, by the lowercased name asked for: an attribute of exactly
        /// that name, or else the first whose local name it is (`xlink:href` for `href`).
        let attributes: [String: String]
    }

    /// Calls `visit` with each start tag of `document` whose local name is in `names`
    /// (lowercased), in order, with those of its attributes named in `attributes` (lowercased,
    /// qualified or local). A document in UTF-16, by its byte-order mark or its first
    /// character, is read as such; anything else is read as UTF-8, or as bytes where it is not,
    /// which keeps every ASCII tag and attribute readable. Throws `CancellationError`, or what
    /// `visit` throws.
    static func scan(_ document: Data, names: Set<String>, attributes wantedAttributes: Set<String>, visit: (Tag) throws -> Void) throws {
        try scan(reading: readings(of: document)[0], names: names, attributes: wantedAttributes, visit: visit)
    }

    /// The same for `reading`, one of `readings(of:)`, which is scanned as the bytes it is.
    static func scan(reading: Data, names: Set<String>, attributes wantedAttributes: Set<String>, visit: (Tag) throws -> Void) throws {
        try reading.withUnsafeBytes { raw in
            try scan(raw.bindMemory(to: UInt8.self), names: names, attributes: wantedAttributes, visit: visit)
        }
    }

    private static func scan(
        _ bytes: UnsafeBufferPointer<UInt8>, names: Set<String>, attributes wantedAttributes: Set<String>, visit: (Tag) throws -> Void
    ) throws {
        let count = bytes.count
        var index = 0
        var nextCheck = 1 << 20
        let wantedNames = wantedAttributes.map { ($0, Array($0.utf8)) }

        /// Where `marker`, a few bytes, next starts from `start`, or `nil`.
        func find(_ marker: [UInt8], from start: Int) throws -> Int? {
            guard !marker.isEmpty, marker.count <= count else { return nil }
            var position = start
            var check = start + (1 << 20)
            while position + marker.count <= count {
                if position >= check {
                    try Task.checkCancellation()
                    check = position + (1 << 20)
                }
                if bytes[position] == marker[0], (1..<marker.count).allSatisfy({ bytes[position + $0] == marker[$0] }) {
                    return position
                }
                position += 1
            }
            return nil
        }
        /// Where the end tag of `name` (lowercased bytes) next starts from `start`, in any letter
        /// case, or `nil`: each "</" found is compared with the name in place, which is at most
        /// `nameLengthLimit` bytes.
        func findEndTag(_ name: [UInt8], from start: Int) throws -> Int? {
            var position = start
            while let found = try find([UInt8(ascii: "<"), UInt8(ascii: "/")], from: position) {
                let nameStart = found + 2, nameEnd = nameStart + name.count
                if nameEnd <= count, (0..<name.count).allSatisfy({ lowercased(bytes[nameStart + $0]) == name[$0] }),
                   nameEnd == count || !isNameCharacter(bytes[nameEnd]) {
                    return found
                }
                position = found + 2
            }
            return nil
        }
        func starts(with marker: StaticString, at position: Int) -> Bool {
            let length = marker.utf8CodeUnitCount
            guard position + length <= count else { return false }
            return marker.withUTF8Buffer { marker in (0..<length).allSatisfy { bytes[position + $0] == marker[$0] } }
        }
        func text(_ range: Range<Int>) -> String {
            String(decoding: UnsafeBufferPointer(rebasing: bytes[range]), as: UTF8.self)
        }

        while index < count {
            if index >= nextCheck {
                try Task.checkCancellation()
                nextCheck = index + (1 << 20)
            }
            guard bytes[index] == UInt8(ascii: "<") else {
                index += 1
                continue
            }
            let next = index + 1
            if starts(with: "<!--", at: index) {
                index = (try find(Array("-->".utf8), from: index + 4) ?? count) + 3
                continue
            }
            if starts(with: "<![CDATA[", at: index) {
                index = (try find(Array("]]>".utf8), from: index + 9) ?? count) + 3
                continue
            }
            guard next < count, isNameStart(bytes[next]) else {
                // `</…>`, `<!…>`, `<?…?>`, or a lone "<" in text.
                if next < count, [UInt8(ascii: "/"), UInt8(ascii: "!"), UInt8(ascii: "?")].contains(bytes[next]) {
                    index = (try find([UInt8(ascii: ">")], from: next) ?? count) + 1
                } else {
                    index = next
                }
                continue
            }
            var position = next
            while position < count, isNameCharacter(bytes[position]) { position += 1 }
            guard position - next <= nameLengthLimit else {
                // Too long to be a name: text, passed over whole.
                index = position
                continue
            }
            let qualified = text(next..<position).lowercased()
            let name = localName(of: qualified)
            let wanted = names.contains(name)
            var attributes: [String: String] = [:]
            var locals: [String: String] = [:]
            var closesItself = false
            // Attributes until ">" or the document's end.
            while position < count, bytes[position] != UInt8(ascii: ">") {
                if position >= nextCheck {
                    try Task.checkCancellation()
                    nextCheck = position + (1 << 20)
                }
                if bytes[position] == UInt8(ascii: "/") {
                    closesItself = true
                    position += 1
                    continue
                }
                if isSpace(bytes[position]) {
                    position += 1
                    continue
                }
                closesItself = false
                let nameStart = position
                while position < count, !isSpace(bytes[position]), ![UInt8(ascii: "="), UInt8(ascii: ">"), UInt8(ascii: "/")].contains(bytes[position]) {
                    position += 1
                }
                if position == nameStart {
                    // A stray "=" with no name before it.
                    position += 1
                    continue
                }
                let nameLength = position - nameStart
                while position < count, isSpace(bytes[position]) { position += 1 }
                var valueRange = position..<position
                if position < count, bytes[position] == UInt8(ascii: "=") {
                    position += 1
                    while position < count, isSpace(bytes[position]) { position += 1 }
                    if position < count, bytes[position] == UInt8(ascii: "\"") || bytes[position] == UInt8(ascii: "'") {
                        let valueStart = position + 1
                        let valueEnd = try find([bytes[position]], from: valueStart) ?? count
                        valueRange = valueStart..<valueEnd
                        position = min(count, valueEnd + 1)
                    } else {
                        let valueStart = position
                        while position < count, !isSpace(bytes[position]), bytes[position] != UInt8(ascii: ">") { position += 1 }
                        valueRange = valueStart..<position
                    }
                }
                guard wanted, nameLength <= nameLengthLimit else { continue }
                // Compared in place, so an attribute not asked for makes no string.
                let nameEnd = nameStart + nameLength
                var localStart = nameStart
                for index in nameStart..<nameEnd where bytes[index] == UInt8(ascii: ":") { localStart = index + 1 }
                func matches(_ wanted: [UInt8], from start: Int) -> Bool {
                    nameEnd - start == wanted.count && (0..<wanted.count).allSatisfy { lowercased(bytes[start + $0]) == wanted[$0] }
                }
                var value: String?
                for (name, nameBytes) in wantedNames {
                    if attributes[name] == nil, matches(nameBytes, from: nameStart) {
                        value = value ?? decodeReferences(text(valueRange))
                        attributes[name] = value
                    } else if localStart > nameStart, locals[name] == nil, matches(nameBytes, from: localStart) {
                        value = value ?? decodeReferences(text(valueRange))
                        locals[name] = value
                    }
                }
            }
            if wanted {
                for (local, value) in locals where attributes[local] == nil { attributes[local] = value }
                try visit(Tag(name: name, attributes: attributes))
            }
            index = position + 1
            // A script's or a style's text is not markup, up to its own end tag.
            if (name == "script" || name == "style") && !closesItself {
                index = try findEndTag(Array(qualified.utf8), from: index) ?? count
            }
        }
    }

    /// `text` with its character references decoded: numeric ones, and the five XML names.
    static func decodeReferences(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = ""
        var rest = Substring(text)
        while let ampersand = rest.firstIndex(of: "&") {
            result += rest[..<ampersand]
            let afterAmpersand = rest.index(after: ampersand)
            guard let semicolon = rest[afterAmpersand...].prefix(12).firstIndex(of: ";") else {
                result += "&"
                rest = rest[afterAmpersand...]
                continue
            }
            let reference = rest[afterAmpersand..<semicolon]
            var decoded: String?
            switch reference {
            case "amp": decoded = "&"
            case "lt": decoded = "<"
            case "gt": decoded = ">"
            case "quot": decoded = "\""
            case "apos": decoded = "'"
            default:
                if reference.hasPrefix("#x") || reference.hasPrefix("#X") {
                    decoded = UInt32(reference.dropFirst(2), radix: 16).flatMap(Unicode.Scalar.init).map { String($0) }
                } else if reference.hasPrefix("#") {
                    decoded = UInt32(reference.dropFirst(), radix: 10).flatMap(Unicode.Scalar.init).map { String($0) }
                }
            }
            if let decoded {
                result += decoded
                rest = rest[rest.index(after: semicolon)...]
            } else {
                result += "&"
                rest = rest[afterAmpersand...]
            }
        }
        return result + rest
    }

    /// What `document` may say, as UTF-8, the likeliest first: one reading for nearly every
    /// document, two when its declaration and its bytes allow both and only what it names can
    /// tell them apart. Never empty.
    ///
    /// EPUB allows only UTF-8 and UTF-16, but files made by older tools declare Shift_JIS, EUC-KR
    /// and the like, and `XMLParser`, which read these documents before, honoured that. Read as
    /// UTF-8, such a package document lost every page whose path was not ASCII, and the import
    /// still said it had worked (an independent review, 2026-11-28).
    ///
    /// - A document that is UTF-16, by its byte-order mark or its first character, has that one
    ///   reading; so has one that begins with UTF-8's byte-order mark.
    /// - A declared UTF-16 or UTF-32 is ignored otherwise, since the declaration of a document in
    ///   one of those could not have been read here as ASCII bytes.
    /// - A declared legacy encoding is read as the wider one Windows wrote under that name
    ///   (`widened`), since one character outside the narrow standard would fail the whole
    ///   document. That is the first reading. When the bytes are also valid UTF-8 and would read
    ///   differently, they are the second: an editor re-saves a file as UTF-8 and leaves the old
    ///   declaration, and nothing in the bytes says which happened. Two rules that chose by the
    ///   bytes alone each lost pages: "valid UTF-8 is UTF-8" took an ISO-2022-JP document, which
    ///   is seven-bit and so always valid, and a short EUC-KR one whose only Korean was "1화",
    ///   for UTF-8 (a second review, the same day). So the caller chooses, by which reading's
    ///   references are files the book has.
    /// - A document whose bytes do not fit its declaration is read as it is.
    static func readings(of document: Data) -> [Data] {
        if document.starts(with: [0xFF, 0xFE]) || document.starts(with: [0x3C, 0x00]) {
            return [Data((String(data: document, encoding: .utf16LittleEndian) ?? "").utf8)]
        }
        if document.starts(with: [0xFE, 0xFF]) || document.starts(with: [0x00, 0x3C]) {
            return [Data((String(data: document, encoding: .utf16BigEndian) ?? "").utf8)]
        }
        if document.starts(with: [0xEF, 0xBB, 0xBF]) { return [document] }
        guard let name = declaredEncoding(of: document), let encodings = legacyEncodings(named: name) else { return [document] }
        var declared: Data?
        for encoding in encodings {
            if let text = String(data: document, encoding: encoding) {
                declared = Data(text.utf8)
                break
            }
        }
        // The same bytes either way, as for a document that is all ASCII: nothing to choose.
        guard let declared, declared != document else { return [document] }
        return String(data: document, encoding: .utf8) != nil ? [declared, document] : [declared]
    }

    /// The encodings to try, in order, for a document that declares `name`: the wider encoding
    /// Windows wrote under that name, then the one the name strictly means. `nil` when the name
    /// is unknown, or names UTF-8 or an encoding whose declaration could not be read as ASCII.
    static func legacyEncodings(named name: String) -> [String.Encoding]? {
        let known = CFStringConvertIANACharSetNameToEncoding(name as CFString)
        guard known != kCFStringEncodingInvalidId else { return nil }
        // Every form of Unicode (UTF-7, -8, -16, -32 and their byte orders) is a variant of one
        // base encoding, kept in the low bits.
        guard known & 0xFFFF != CFStringBuiltInEncodings.unicode.rawValue else { return nil }
        return [widened(known), known].reduce(into: [CFStringEncoding]()) { list, encoding in
            if !list.contains(encoding), CFStringIsEncodingAvailable(encoding) { list.append(encoding) }
        }.map { String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding($0)) }
    }

    /// The encoding files labelled `encoding` are really in, when Windows tools wrote them: each
    /// holds every character of the one named and more, and is what a browser reads the label
    /// as (the WHATWG Encoding Standard's labels). "第①話" is not Shift_JIS, for one: the circled
    /// number is code page 932's.
    private static func widened(_ encoding: CFStringEncoding) -> CFStringEncoding {
        func raw(_ encoding: CFStringEncodings) -> CFStringEncoding { CFStringEncoding(encoding.rawValue) }
        switch encoding {
        case raw(.shiftJIS), raw(.shiftJIS_X0213), raw(.shiftJIS_X0213_MenKuTen):
            return raw(.dosJapanese)
        case raw(.EUC_KR), raw(.KSC_5601_87):
            return raw(.dosKorean)
        case raw(.EUC_CN), raw(.GB_2312_80), raw(.GBK_95), raw(.dosChineseSimplif), raw(.HZ_GB_2312):
            return raw(.GB_18030_2000)
        case raw(.big5), raw(.dosChineseTrad):
            return raw(.big5_HKSCS_1999)
        case CFStringBuiltInEncodings.isoLatin1.rawValue, CFStringBuiltInEncodings.ASCII.rawValue:
            return CFStringBuiltInEncodings.windowsLatin1.rawValue
        default:
            return encoding
        }
    }

    /// The encoding the document's XML declaration names (`<?xml version="1.0"
    /// encoding="Shift_JIS"?>`); `nil` when it has no declaration or the declaration names none.
    /// Only the declaration is read, which opens the document and is ASCII in every encoding
    /// that could be named in it this way.
    private static func declaredEncoding(of document: Data) -> String? {
        var head = Array(document.prefix(512))
        if head.starts(with: [0xEF, 0xBB, 0xBF]) { head.removeFirst(3) }
        guard head.starts(with: Array("<?xml".utf8)), let end = head.firstIndex(of: UInt8(ascii: ">")) else { return nil }
        let declaration = String(decoding: head[..<end], as: UTF8.self)
        guard let attribute = declaration.range(of: "encoding") else { return nil }
        let rest = declaration[attribute.upperBound...].drop(while: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" })
        guard rest.first == "=" else { return nil }
        let value = rest.dropFirst().drop(while: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" })
        guard let quote = value.first, quote == "\"" || quote == "'" else { return nil }
        let name = value.dropFirst().prefix(while: { $0 != quote })
        return name.isEmpty ? nil : String(name)
    }

    private static func localName(of name: String) -> String {
        guard let colon = name.unicodeScalars.lastIndex(of: ":") else { return name }
        return String(String.UnicodeScalarView(name.unicodeScalars[name.unicodeScalars.index(after: colon)...]))
    }

    private static func lowercased(_ byte: UInt8) -> UInt8 {
        (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte) ? byte + 32 : byte
    }

    private static func isSpace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D || byte == 0x0C
    }

    private static func isNameStart(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(lowercased(byte)) || byte == UInt8(ascii: "_") || byte >= 0x80
    }

    private static func isNameCharacter(_ byte: UInt8) -> Bool {
        isNameStart(byte) || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
            || byte == UInt8(ascii: ":") || byte == UInt8(ascii: "-") || byte == UInt8(ascii: ".")
    }
}
