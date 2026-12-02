import Foundation

/// How a ZIP archive's entry names are read as text.
///
/// The format kept no encoding for names until it added a flag for UTF-8 (bit 11) and a field
/// for a UTF-8 copy of the name (Info-ZIP's Unicode Path, 0x7075); before that, and in what old
/// Windows tools still write, a name is in whatever code page the computer that made it used.
/// So a name flagged UTF-8 is read as UTF-8, a Unicode Path field whose checksum matches the
/// stored name is used in its place, and any other name is read as UTF-8 when it is valid UTF-8
/// (plain ASCII included). What remains is read in one encoding for the whole archive, since
/// one tool made it: the first of these that reads every remaining name, in this order:
///
/// 1. Korean in the strict EUC-KR set (KS X 1001), which covers the syllables names use;
/// 2. Japanese Shift-JIS (code page 932), when it reads every name without half-width katakana,
///    which is what a Korean name read as Shift-JIS turns into;
/// 3. Korean code page 949, EUC-KR with the rest of the syllables;
/// 4. Shift-JIS with half-width katakana;
/// 5. Chinese GB 18030, then Big5;
/// 6. code page 437, the specification's own, which reads any bytes.
///
/// A wrong guess gives odd names and never a failure: every byte string reads as something.
enum ZipNames {
    /// One stored name, as the archive gives it.
    struct Stored {
        let bytes: [UInt8]
        /// The UTF-8 flag (general purpose bit 11).
        let isFlaggedUTF8: Bool
        /// The name from a Unicode Path field whose checksum matched `bytes`.
        let unicodePath: String?
    }

    /// The names decoded, in order. Throws only `CancellationError`, looked for every few
    /// thousand names.
    static func decode(_ names: [Stored]) throws -> [String] {
        var decoded: [String?] = names.map { name in
            if let unicodePath = name.unicodePath { return unicodePath }
            if name.isFlaggedUTF8 { return String(decoding: name.bytes, as: UTF8.self) }
            return String(bytes: name.bytes, encoding: .utf8)
        }
        let undecided = decoded.indices.filter { decoded[$0] == nil }
        guard !undecided.isEmpty else { return decoded.map { $0! } }
        let encoding = try guess(for: undecided.map { names[$0].bytes })
        for (count, index) in undecided.enumerated() {
            if count % 4096 == 0 { try Task.checkCancellation() }
            decoded[index] = String(bytes: names[index].bytes, encoding: encoding)
                ?? String(bytes: names[index].bytes, encoding: codePage437)
                ?? String(decoding: names[index].bytes, as: UTF8.self)
        }
        return decoded.map { $0! }
    }

    /// The one encoding that the names not in UTF-8 are read in.
    static func guess(for names: [[UInt8]]) throws -> String.Encoding {
        func readsAll(_ encoding: String.Encoding, unless refused: ((String) -> Bool)? = nil) throws -> Bool {
            for (count, bytes) in names.enumerated() {
                if count % 4096 == 0 { try Task.checkCancellation() }
                guard let text = String(bytes: bytes, encoding: encoding) else { return false }
                if let refused, refused(text) { return false }
            }
            return true
        }
        let hasHalfWidthKatakana: (String) -> Bool = { text in
            text.unicodeScalars.contains { (0xFF61...0xFF9F).contains($0.value) }
        }
        if try readsAll(eucKR) { return codePage949 }
        if try readsAll(codePage932, unless: hasHalfWidthKatakana) { return codePage932 }
        for encoding in [codePage949, codePage932, gb18030, big5] where try readsAll(encoding) {
            return encoding
        }
        return codePage437
    }

    private static func encoding(_ encoding: CFStringEncodings) -> String.Encoding {
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(encoding.rawValue)))
    }

    static let eucKR = encoding(.EUC_KR)
    static let codePage949 = encoding(.dosKorean)
    static let codePage932 = encoding(.dosJapanese)
    static let gb18030 = encoding(.GB_18030_2000)
    static let big5 = encoding(.big5)
    static let codePage437 = encoding(.dosLatinUS)
}
