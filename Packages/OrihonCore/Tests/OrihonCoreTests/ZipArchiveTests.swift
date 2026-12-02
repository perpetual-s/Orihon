import Foundation
import Testing
@testable import OrihonCore

@Suite("ZIP archive")
struct ZipArchiveTests {
    private func archive(_ zip: TestZip, in root: URL) throws -> ZipArchive {
        try archive(zip.data(), in: root)
    }

    private func archive(_ data: Data, in root: URL) throws -> ZipArchive {
        let url = root.appendingPathComponent("archive-\(UUID().uuidString).zip")
        try data.write(to: url)
        return try ZipArchive(file: ReadOnlyFile(path: url.path))
    }

    /// The contents of every entry of `zip`, read into memory.
    private func readAll(_ zip: TestZip, in root: URL) throws -> [String: Data] {
        try contents(archive(zip, in: root))
    }

    /// The decoded path of every entry of `zip`.
    private func entryPaths(_ zip: TestZip, in root: URL) throws -> [String] {
        try archive(zip, in: root).entries.map(\.path)
    }

    /// The contents of every entry, read into memory.
    private func contents(_ archive: ZipArchive) throws -> [String: Data] {
        var found: [String: Data] = [:]
        for entry in archive.entries where !entry.isDirectory {
            found[entry.path] = try archive.contents(of: entry, upTo: .max)
        }
        return found
    }

    private func failure(_ zip: TestZip, in root: URL, reading: Bool = true) -> ComicFileImporter.Failure? {
        failure(zip.data(), in: root, reading: reading)
    }

    private func failure(_ data: Data, in root: URL, reading: Bool = true) -> ComicFileImporter.Failure? {
        do {
            let archive = try archive(data, in: root)
            if reading { _ = try contents(archive) }
            return nil
        } catch {
            return error as? ComicFileImporter.Failure
        }
    }

    @Test("Stored and deflated entries read back exactly, empty ones and ones larger than a chunk included")
    func roundTrips() throws {
        try withTemporaryDirectory { root in
            let large = noise(ZipArchive.chunkSize * 3 + 12345)
            let repetitive = Data(repeating: 0x41, count: ZipArchive.chunkSize * 5)
            let zip = TestZip([
                .file("stored.txt", "plain", method: 0),
                .file("deflated.txt", String(repeating: "compress me ", count: 500)),
                TestZip.Entry(name: "empty-stored", data: Data(), method: 0),
                TestZip.Entry(name: "empty-deflated", data: Data()),
                TestZip.Entry(name: "large-stored.bin", data: large, method: 0),
                TestZip.Entry(name: "large-deflated.bin", data: large),
                TestZip.Entry(name: "repetitive.bin", data: repetitive),
            ])
            let read = try contents(try archive(zip, in: root))
            #expect(read["stored.txt"] == Data("plain".utf8))
            #expect(read["deflated.txt"] == Data(String(repeating: "compress me ", count: 500).utf8))
            #expect(read["empty-stored"] == Data())
            #expect(read["empty-deflated"] == Data())
            #expect(read["large-stored.bin"] == large)
            #expect(read["large-deflated.bin"] == large)
            #expect(read["repetitive.bin"] == repetitive)

            // An empty file deflated to nothing at all, as some writers do.
            var nothing = TestZip.Entry(name: "nothing", data: Data())
            nothing.payload = Data()
            #expect(try readAll(TestZip([nothing]), in: root)["nothing"] == Data())
        }
    }

    @Test("Entries whose sizes and CRC follow their data, as a streaming writer leaves them, read back")
    func readsDataDescriptors() throws {
        try withTemporaryDirectory { root in
            var streamed = TestZip.Entry(name: "001.jpg", data: noise(ZipArchive.chunkSize + 10))
            streamed.dataDescriptor = true
            var stored = TestZip.Entry(name: "002.jpg", data: Data("stored".utf8), method: 0)
            stored.dataDescriptor = true
            let read = try readAll(TestZip([streamed, stored, .file("003.jpg", "plain")]), in: root)
            #expect(read == ["001.jpg": noise(ZipArchive.chunkSize + 10), "002.jpg": Data("stored".utf8), "003.jpg": Data("plain".utf8)])
        }
    }

    @Test("Streams an entry to a file a chunk at a time")
    func streamsToAFile() throws {
        try withTemporaryDirectory { root in
            let large = noise(ZipArchive.chunkSize * 2 + 7)
            let read = try archive(TestZip([TestZip.Entry(name: "page.png", data: large)]), in: root)
            let target = root.path + "/out.png"
            let output = try StagedFile(creatingAtPath: target)
            try read.extract(read.entries[0], to: output)
            try output.close()
            #expect(try Data(contentsOf: URL(fileURLWithPath: target)) == large)
        }
    }

    @Test("Finds the directory through a trailing comment, after bytes put before the archive, and with bytes after it")
    func findsTheDirectory() throws {
        try withTemporaryDirectory { (root: URL) throws in
            var commented = TestZip([.file("a.txt", "a")])
            // A comment that itself holds an end record's signature.
            commented.comment = Data([0x50, 0x4B, 0x05, 0x06]) + Data(repeating: 0x20, count: 40_000)
            #expect(try readAll(commented, in: root) == ["a.txt": Data("a".utf8)])

            var stub = TestZip([.file("a.txt", "a"), .file("b.txt", "b")])
            stub.prefix = Data(repeating: 0x90, count: 5000)
            #expect(try readAll(stub, in: root) == ["a.txt": Data("a".utf8), "b.txt": Data("b".utf8)])

            var trailing = TestZip([.file("a.txt", "a")])
            trailing.suffix = Data(repeating: 0, count: 100)
            #expect(try readAll(trailing, in: root) == ["a.txt": Data("a".utf8)])

            // A digital signature record closing the directory, and padding after it.
            var signed = TestZip([.file("a.txt", "a"), .file("b.txt", "b")])
            signed.directoryTail = le32(0x0505_4B50) + le16(4) + Data("sign".utf8) + Data(repeating: 0, count: 60)
            #expect(try readAll(signed, in: root) == ["a.txt": Data("a".utf8), "b.txt": Data("b".utf8)])

            // An entry's header garbled in the middle of the directory: entries go missing,
            // which the count shows.
            var garbled = TestZip([.file("a.txt", "a"), .file("b.txt", "b"), .file("c.txt", "c")]).data()
            let second = try #require(garbled.indices.dropLast(4).filter { garbled[$0..<($0 + 4)] == le32(0x0201_4B50) }.dropFirst().first)
            garbled[second] = 0
            #expect(failure(garbled, in: root, reading: false) == .damaged)
        }
    }

    @Test("Reads ZIP64: its end record and locator, and sizes and offsets from each entry's extra field")
    func readsZip64() throws {
        try withTemporaryDirectory { root in
            var first = TestZip.Entry(name: "001.jpg", data: noise(3000))
            first.zip64 = true
            var second = TestZip.Entry(name: "002.jpg", data: Data("second".utf8), method: 0)
            second.zip64 = true
            var zip = TestZip([first, second, .file("plain.txt", "not zip64")])
            zip.zip64End = true
            let read = try archive(zip, in: root)
            #expect(read.entries.map(\.path) == ["001.jpg", "002.jpg", "plain.txt"])
            #expect(read.entries.map(\.uncompressedSize) == [3000, 6, 9])
            #expect(try contents(read) == ["001.jpg": noise(3000), "002.jpg": Data("second".utf8), "plain.txt": Data("not zip64".utf8)])

            // With bytes before it, the ZIP64 record is found beside its locator.
            zip.prefix = Data(repeating: 1, count: 333)
            #expect(try readAll(zip, in: root).count == 3)

            // A field saturated with no ZIP64 field to give its value.
            var missing = TestZip.Entry(name: "x", data: Data("x".utf8), method: 0)
            missing.uncompressedSize = 0xFFFF_FFFF
            #expect(failure(TestZip([missing]), in: root, reading: false) == .damaged)
        }
    }

    @Test("A count of entries the file cannot hold fails at once, without allocating for it")
    func refusesAnAbsurdCount() throws {
        try withTemporaryDirectory { root in
            var zip = TestZip([.file("a.txt", "a")])
            zip.zip64End = true
            zip.declaredCount = 4_000_000_000
            let start = Date()
            #expect(failure(zip, in: root, reading: false) == .damaged)
            var plain = TestZip([.file("a.txt", "a")])
            plain.declaredCount = 60_000
            #expect(failure(plain, in: root, reading: false) == .damaged)
            #expect(Date().timeIntervalSince(start) < 1)
        }
    }

    @Test("An entry that inflates past its declared size stops there, with nothing more written")
    func stopsAtTheDeclaredSize() throws {
        try withTemporaryDirectory { root in
            // A megabyte of one byte deflates to about a kilobyte; the directory claims ten bytes.
            var bomb = TestZip.Entry(name: "page.png", data: Data(repeating: 0x41, count: 1 << 20))
            bomb.uncompressedSize = 10
            let read = try archive(TestZip([bomb]), in: root)
            let target = root.path + "/out.png"
            #expect(throws: ComicFileImporter.Failure.damaged) {
                try read.extract(read.entries[0], to: try StagedFile(creatingAtPath: target))
            }
            #expect(try Data(contentsOf: URL(fileURLWithPath: target)).count <= 10)
        }
    }

    @Test("Damage is a typed failure: CRC, truncation, sizes that do not match the data, shared data, a bad header")
    func damage() throws {
        try withTemporaryDirectory { root in
            let data = noise(5000)
            func entry(_ change: (inout TestZip.Entry) -> Void) -> TestZip {
                var entry = TestZip.Entry(name: "page.png", data: data)
                change(&entry)
                return TestZip([entry])
            }
            #expect(failure(entry { $0.crc = 0xDEAD_BEEF }, in: root) == .damaged)
            #expect(failure(entry { $0.uncompressedSize = 4000 }, in: root) == .damaged)
            #expect(failure(entry { $0.uncompressedSize = 6000 }, in: root) == .damaged)
            #expect(failure(entry { $0.method = 0; $0.uncompressedSize = 4999 }, in: root) == .damaged)
            // Deflate data cut short, though the sizes say it is all there.
            let deflated = deflate(data)
            #expect(failure(entry { $0.payload = deflated.prefix(deflated.count / 2); $0.compressedSize = UInt64(deflated.count / 2) }, in: root) == .damaged)
            // Garbage where deflate data should be.
            #expect(failure(entry { $0.payload = noise(800, seed: 9) }, in: root) == .damaged)
            // A compressed size reaching past the next header or the directory.
            #expect(failure(entry { $0.compressedSize = UInt64(deflated.count + 40) }, in: root) == .damaged)
            // A local header that is not one.
            #expect(failure(entry { $0.localHeaderOffset = 7 }, in: root) == .damaged)

            // Two entries that share one header's data: what makes a few kilobytes unpack into
            // terabytes.
            var shared = TestZip([.file("a.png", "aaaa"), .file("b.png", "bbbb")])
            shared.entries[1].localHeaderOffset = 0
            shared.entries[1].crc = crc32(of: Data("aaaa".utf8))
            #expect(failure(shared, in: root, reading: false) == .damaged)

            // Cut anywhere: always a typed failure, never a crash.
            let whole = TestZip([.file("a.txt", "aaaa"), TestZip.Entry(name: "b.bin", data: data)]).data()
            for length in [0, 10, 21, 22, 100, whole.count / 2, whole.count - 23, whole.count - 1] {
                #expect(failure(whole.prefix(length), in: root) != nil, "cut at \(length)")
            }
        }
    }

    @Test("An encrypted entry needs a password; a method not read is unsupported; split archives are refused")
    func refusals() throws {
        try withTemporaryDirectory { root in
            var encrypted = TestZip.Entry(name: "page.png", data: Data("x".utf8), method: 0)
            encrypted.flags |= 0x0001
            #expect(failure(TestZip([encrypted]), in: root) == .passwordProtected)
            var aes = TestZip.Entry(name: "page.png", data: Data("x".utf8))
            aes.method = 99
            aes.payload = Data("x".utf8)
            #expect(failure(TestZip([aes]), in: root) == .passwordProtected)
            for method: UInt16 in [9, 12, 14, 93, 95, 98] {
                var entry = TestZip.Entry(name: "page.png", data: Data("x".utf8))
                entry.method = method
                entry.payload = Data("x".utf8)
                #expect(failure(TestZip([entry]), in: root) == .unsupportedCompression, "method \(method)")
            }
            var split = TestZip([.file("a.txt", "a")])
            split.disk = 1
            #expect(failure(split, in: root, reading: false) == .partOfSplitArchive)
        }
    }

    @Test("Tells directories, links and special files apart")
    func entryKinds() throws {
        try withTemporaryDirectory { root in
            var fifo = TestZip.Entry(name: "pipe", data: Data(), method: 0)
            fifo.unixMode = 0o010644
            var windowsFolder = TestZip.Entry(name: "Folder", data: Data(), method: 0)
            windowsFolder.hostSystem = 0
            windowsFolder.unixMode = 0
            windowsFolder.extra = []
            let zip = TestZip([.folder("Chapter"), .link("Chapter/link.png", to: "../../etc/passwd"), fifo, .file("Chapter/1.png", "one")])
            let read = try archive(zip, in: root)
            #expect(read.entries.map(\.isDirectory) == [true, false, false, false])
            #expect(read.entries.map(\.isSymbolicLink) == [false, true, false, false])
            #expect(read.entries.map(\.isSpecial) == [false, false, true, false])
        }
    }

    // MARK: Names

    @Test("Names: the UTF-8 flag, the Unicode Path field, plain UTF-8, and one guess for the rest")
    func decodesNames() throws {
        try withTemporaryDirectory { root in
            let korean = "별빛 1권/001.jpg"
            var unicodePath = TestZip.Entry(rawName: Array("garbled.jpg".utf8), data: Data("u".utf8))
            let fieldName = Array("유니코드.jpg".utf8)
            unicodePath.extra = Array(le16(0x7075) + le16(UInt16(5 + fieldName.count)) + Data([1]) + le32(crc32(of: Data("garbled.jpg".utf8)))) + fieldName
            var staleField = TestZip.Entry(rawName: Array("kept.jpg".utf8), data: Data("s".utf8))
            staleField.extra = Array(le16(0x7075) + le16(UInt16(5 + fieldName.count)) + Data([1]) + le32(0x1234_5678)) + fieldName
            let unflagged = TestZip.Entry(rawName: Array("플래그없음.jpg".utf8), data: Data("p".utf8))
            let read = try archive(TestZip([TestZip.Entry(name: korean, data: Data("k".utf8)), unicodePath, staleField, unflagged]), in: root)
            #expect(read.entries.map(\.path) == [korean, "유니코드.jpg", "kept.jpg", "플래그없음.jpg"])
        }
    }

    @Test("Names in Korean code page 949, including a syllable outside EUC-KR, and in Shift-JIS are guessed right")
    func guessesLegacyEncodings() throws {
        try withTemporaryDirectory { root in
            func bytes(_ text: String, _ encoding: String.Encoding) throws -> [UInt8] {
                try #require(text.data(using: encoding)).map { $0 }
            }
            // "똠" is in code page 949 but not in EUC-KR's set.
            let korean = ["만화/제1권/001.jpg", "만화/똠방각하.jpg"]
            let koreanZip = TestZip(try korean.map { TestZip.Entry(rawName: try bytes($0, ZipNames.codePage949), data: Data("k".utf8)) })
            #expect(try entryPaths(koreanZip, in: root) == korean)

            let strictKorean = ["별빛/001.jpg", "별빛/표지.jpg"]
            let strictZip = TestZip(try strictKorean.map { TestZip.Entry(rawName: try bytes($0, ZipNames.eucKR), data: Data("k".utf8)) })
            #expect(try entryPaths(strictZip, in: root) == strictKorean)

            let japanese = ["漫画/第1巻/表紙.jpg", "漫画/ソードの物語.jpg"]
            let japaneseZip = TestZip(try japanese.map { TestZip.Entry(rawName: try bytes($0, ZipNames.codePage932), data: Data("j".utf8)) })
            #expect(try entryPaths(japaneseZip, in: root) == japanese)

            // Kana alone are also valid code page 949, as Hangul nobody writes; Shift-JIS without
            // half-width katakana is tried first.
            let kana = ["まんが/のはら.jpg"]
            let kanaZip = TestZip(try kana.map { TestZip.Entry(rawName: try bytes($0, ZipNames.codePage932), data: Data("j".utf8)) })
            #expect(String(bytes: try bytes(kana[0], ZipNames.codePage932), encoding: ZipNames.codePage949) != nil)
            #expect(try entryPaths(kanaZip, in: root) == kana)

            // Korean Hanja whose bytes are also Shift-JIS kanji: Korean is tried first.
            let hanja = try #require(String(bytes: [0xE0, 0xA1, 0xE5, 0xB0, 0x2E, 0x6A, 0x70, 0x67], encoding: ZipNames.eucKR))
            #expect(String(bytes: [0xE0, 0xA1, 0xE5, 0xB0], encoding: ZipNames.codePage932) != nil)
            let hanjaZip = TestZip([TestZip.Entry(rawName: [0xE0, 0xA1, 0xE5, 0xB0, 0x2E, 0x6A, 0x70, 0x67], data: Data("h".utf8))])
            #expect(try entryPaths(hanjaZip, in: root) == [hanja])

            // Bytes no Asian code page reads are code page 437's, and a guess never fails.
            let odd = TestZip([TestZip.Entry(rawName: [0x80, 0xFF, 0x41], data: Data("o".utf8))])
            #expect(try entryPaths(odd, in: root) == ["\u{C7}\u{A0}A"])
        }
    }

    @Test("A wrong guess still reads every name")
    func anyBytesDecode() throws {
        for seed in 1...200 {
            let bytes = [UInt8](noise(Int(seed % 40) + 1, seed: UInt64(seed)))
            let names = try ZipNames.decode([ZipNames.Stored(bytes: bytes, isFlaggedUTF8: false, unicodePath: nil)])
            #expect(names.count == 1 && !names[0].isEmpty)
        }
    }
}
