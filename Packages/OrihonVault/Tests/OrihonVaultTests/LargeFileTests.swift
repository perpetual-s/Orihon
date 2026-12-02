import CryptoKit
import Foundation
import Testing
@testable import OrihonVault

/// Files larger than one chunk are sealed in chunks, so there is no largest file. The vault once
/// refused anything over 64 MiB because every file was sealed whole, in memory.
@Suite("Large files")
final class LargeFileTests {
    let sandbox: Sandbox
    /// Small chunks, so a few kilobytes exercise every boundary.
    let smallChunks = VaultConfiguration(kdfIterations: 1_000, chunkBytes: 1_024)

    init() throws {
        sandbox = try Sandbox()
    }

    deinit {
        sandbox.removeAll()
    }

    /// Bytes that differ from place to place, so a chunk in the wrong place is a different file.
    private func bytes(_ count: Int, seed: UInt8 = 0) -> Data {
        Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 / 251 &+ Int(seed)) })
    }

    private func isChunked(_ url: URL) throws -> Bool {
        try Data(contentsOf: url).prefix(ChunkedFile.marker.count) == ChunkedFile.marker
    }

    @Test func filesOfEverySizeAroundAChunkLockReadAndRestoreExactly() throws {
        let vault = try sandbox.unlockedVault(configuration: smallChunks)
        let sizes = [0, 1, 1_023, 1_024, 1_025, 2_047, 2_048, 2_049, 5_000, 10_240]
        var files: [String: Data] = [:]
        for size in sizes { files[String(format: "%05d.bin", size)] = bytes(size, seed: UInt8(size % 200)) }
        let item = try vault.addFolder(at: sandbox.makeFolder("Sizes", files))

        #expect(item.files.map(\.byteCount) == sizes)
        for (index, size) in sizes.enumerated() {
            #expect(try vault.data(forFile: index, inItem: item.id) == files[String(format: "%05d.bin", size)])
            let sealed = sandbox.sealedFile(index, of: item.id)
            let sealedSize = try #require(try FileManager.default.attributesOfItem(atPath: sealed.path)[.size] as? Int)
            if size <= 1_024 {
                // Whole, exactly as before chunks existed: nonce, the bytes, tag.
                #expect(sealedSize == size + 28)
                #expect(try !isChunked(sealed))
            } else {
                let chunks = (size + 1_023) / 1_024
                #expect(sealedSize == 8 + 16 + 28 + size + 28 * chunks)
                #expect(try isChunked(sealed))
            }
        }

        let restored = try vault.restoreItem(item.id, into: sandbox.documents)
        #expect(try readTree(restored) == files)
        #expect(try vault.items().isEmpty)
    }

    /// 70 MiB, over the old limit of 64, with the default configuration the app uses.
    @Test func aFileOverTheOldLimitLocksAndRestores() throws {
        let vault = try sandbox.unlockedVault()
        let size = 70 * 1024 * 1024
        var big = Data(count: size)
        big.withUnsafeMutableBytes { buffer in
            for offset in stride(from: 0, to: size, by: 4_093) { buffer[offset] = UInt8(truncatingIfNeeded: offset / 4_093) }
        }
        let digest = SHA256.hash(data: big)
        let source = try sandbox.makeFolder("Big", ["volume.bin": big, "001.png": makePNG(width: 40, height: 60, shade: 1)])
        big = Data()

        let item = try vault.addFolder(at: source)
        #expect(item.files.map(\.byteCount).sorted() == [item.files.map(\.byteCount).min() ?? 0, size])
        #expect(!FileManager.default.fileExists(atPath: source.path))

        let restored = try vault.restoreItem(item.id, into: sandbox.documents)
        #expect(try FileSystem.sha256(ofFileAt: restored.appendingPathComponent("volume.bin")) == digest)
        #expect(try Data(contentsOf: restored.appendingPathComponent("001.png")) == makePNG(width: 40, height: 60, shade: 1))
    }

    @Test func aLargeImageIsStillAPageWithItsSize() throws {
        // Chunks far smaller than the image, so it is sealed in many.
        let vault = try sandbox.unlockedVault(configuration: VaultConfiguration(kdfIterations: 1_000, chunkBytes: 16))
        let page = makePNG(width: 40, height: 60, shade: 3)
        let turned = makeJPEG(width: 30, height: 20, orientation: 6)
        #expect(page.count > 16 && turned.count > 16)
        let item = try vault.addFolder(at: sandbox.makeFolder("Pages", ["1.png": page, "2.jpg": turned, "notes.txt": bytes(100)]))

        #expect(item.files.map(\.pixelWidth) == [40, 20, nil])
        #expect(item.files.map(\.pixelHeight) == [60, 30, nil])
        #expect(item.files.map(\.isPage) == [true, true, false])
        #expect(try vault.data(forFile: 0, inItem: item.id) == page)
        #expect(try isChunked(sandbox.sealedFile(0, of: item.id)))
    }

    /// The form of a sealed file is its own, not the vault's setting: what one build locked whole
    /// another reads whole, and the other way round.
    @Test func itemsLockedWithOtherChunkSizesStillOpen() throws {
        let files = ["a.bin": bytes(5_000, seed: 1), "b.bin": bytes(300, seed: 2)]
        // As a build from before chunks existed: everything whole.
        let first = try sandbox.unlockedVault(configuration: VaultConfiguration(kdfIterations: 1_000, chunkBytes: 64 * 1024 * 1024))
        let whole = try first.addFolder(at: sandbox.makeFolder("Whole", files))
        #expect(try !isChunked(sandbox.sealedFile(0, of: whole.id)))
        first.lock()

        let second = try sandbox.openVault(configuration: smallChunks)
        try second.unlock(passcode: testPasscode)
        #expect(try second.data(forFile: 0, inItem: whole.id) == files["a.bin"])
        let chunked = try second.addFolder(at: sandbox.makeFolder("Chunked", files))
        #expect(try isChunked(sandbox.sealedFile(0, of: chunked.id)))
        #expect(try readTree(second.restoreItem(whole.id, into: sandbox.documents)) == files)
        second.lock()

        // And chunks of one size read under a vault set to another.
        let third = try sandbox.openVault(configuration: VaultConfiguration(kdfIterations: 1_000, chunkBytes: 4_096))
        try third.unlock(passcode: testPasscode)
        #expect(try third.data(forFile: 0, inItem: chunked.id) == files["a.bin"])
        #expect(try readTree(third.restoreItem(chunked.id, into: sandbox.documents)) == files)
    }

    // MARK: Damage and tampering

    /// 5,000 bytes in chunks of 1,024: four full chunks and one of 904.
    private func lockedLargeFile(_ vault: Vault, title: String = "Large") throws -> (item: VaultItemInfo, plaintext: Data, sealed: URL) {
        let plaintext = bytes(5_000, seed: 9)
        let item = try vault.addFolder(at: sandbox.makeFolder(title, ["big.bin": plaintext, "small.bin": bytes(10)]))
        return (item, plaintext, sandbox.sealedFile(0, of: item.id))
    }

    private static let headerBytes = 8 + 16 + 28
    private static let sealedChunkBytes = 1_024 + 28

    private func chunkRange(_ index: Int) -> Range<Int> {
        let start = Self.headerBytes + index * Self.sealedChunkBytes
        return start..<(start + Self.sealedChunkBytes)
    }

    /// Every way of spoiling the sealed file must be refused, on reading and on restoring, and
    /// must cost nothing: the item stays, and no part of a folder appears.
    @Test func aSpoiledChunkedFileIsRefusedEveryWay() throws {
        let vault = try sandbox.unlockedVault(configuration: smallChunks)
        let (item, plaintext, sealed) = try lockedLargeFile(vault)
        let original = try Data(contentsOf: sealed)
        #expect(original.count == Self.headerBytes + 5_000 + 5 * 28)

        var spoiled: [(String, Data)] = []
        func change(_ name: String, _ edit: (inout Data) -> Void) {
            var copy = original
            edit(&copy)
            spoiled.append((name, copy))
        }
        change("a byte of a chunk flipped") { $0[self.chunkRange(2).lowerBound + 40] ^= 0x01 }
        change("a byte of a chunk's tag flipped") { $0[self.chunkRange(1).upperBound - 1] ^= 0x80 }
        change("a byte of the last chunk flipped") { $0[$0.count - 20] ^= 0x01 }
        change("cut short by ten bytes") { $0.removeLast(10) }
        change("the last chunk removed") { $0.removeLast(904 + 28) }
        change("only the header left") { $0 = $0.prefix(Self.headerBytes) }
        change("bytes added at the end") { $0.append(Data(repeating: 7, count: 33)) }
        change("a whole chunk added at the end") { $0.append($0.subdata(in: self.chunkRange(0))) }
        change("two chunks exchanged") {
            let first = $0.subdata(in: self.chunkRange(0)), second = $0.subdata(in: self.chunkRange(1))
            $0.replaceSubrange(self.chunkRange(0), with: second)
            $0.replaceSubrange(self.chunkRange(1), with: first)
        }
        change("a chunk repeated in place of the next") {
            $0.replaceSubrange(self.chunkRange(1), with: $0.subdata(in: self.chunkRange(0)))
        }
        change("a chunk removed from the middle") { $0.removeSubrange(self.chunkRange(2)) }
        change("a byte of the header flipped") { $0[20] ^= 0x01 }
        change("a byte of the marker flipped") { $0[3] ^= 0x01 }
        change("the marker removed") { $0.removeFirst(8) }
        change("emptied") { $0 = Data() }

        for (name, data) in spoiled {
            try data.write(to: sealed)
            #expect(throws: VaultError.corruptedData, "\(name)") { try vault.data(forFile: 0, inItem: item.id) }
            #expect(throws: VaultError.corruptedData, "\(name)") { try vault.restoreItem(item.id, into: self.sandbox.documents) }
            #expect(try sandbox.documentsEntries().isEmpty, "\(name)")
            #expect(try vault.items().map(\.id) == [item.id], "\(name)")
        }

        // Put back as it was, it opens again: nothing above changed anything else.
        try original.write(to: sealed)
        #expect(try vault.data(forFile: 0, inItem: item.id) == plaintext)
    }

    /// Each sealed file belongs to its slot and its item; a chunked file put in another's place
    /// does not open there.
    @Test func aChunkedFileOpensOnlyInItsOwnSlot() throws {
        let vault = try sandbox.unlockedVault(configuration: smallChunks)
        let first = try vault.addFolder(at: sandbox.makeFolder("One", ["a.bin": bytes(5_000, seed: 1), "b.bin": bytes(5_000, seed: 2)]))
        let second = try vault.addFolder(at: sandbox.makeFolder("Two", ["a.bin": bytes(5_000, seed: 3)]))
        let slotA = sandbox.sealedFile(0, of: first.id), slotB = sandbox.sealedFile(1, of: first.id)
        let other = sandbox.sealedFile(0, of: second.id)
        let a = try Data(contentsOf: slotA), b = try Data(contentsOf: slotB), foreign = try Data(contentsOf: other)

        // The neighbour's file, then another item's file of the same slot and size.
        for replacement in [b, foreign] {
            try replacement.write(to: slotA)
            #expect(throws: VaultError.corruptedData) { try vault.data(forFile: 0, inItem: first.id) }
        }
        // Its own header and first chunk with the neighbour's later chunks.
        let headerAndFirst = Self.headerBytes + Self.sealedChunkBytes
        try (a.prefix(headerAndFirst) + b.dropFirst(headerAndFirst)).write(to: slotA)
        #expect(throws: VaultError.corruptedData) { try vault.data(forFile: 0, inItem: first.id) }
        // The neighbour's header on its own chunks.
        try (b.prefix(Self.headerBytes) + a.dropFirst(Self.headerBytes)).write(to: slotA)
        #expect(throws: VaultError.corruptedData) { try vault.data(forFile: 0, inItem: first.id) }

        try a.write(to: slotA)
        #expect(try vault.data(forFile: 0, inItem: first.id) == bytes(5_000, seed: 1))
        #expect(try vault.data(forFile: 1, inItem: first.id) == bytes(5_000, seed: 2))
    }

    /// The manifest says how large each file is; a chunked file of another size, however well
    /// formed, is not that file.
    @Test func restoreRefusesAChunkedFileWhoseSizeIsNotTheManifests() throws {
        let key = SymmetricKey(size: .bits256)
        let itemID = UUID()
        let store = ItemStore(directory: sandbox.root.appendingPathComponent("items", isDirectory: true))
        try FileManager.default.createDirectory(at: ItemStore.filesDirectory(in: store.itemDirectory(itemID)), withIntermediateDirectories: true)
        let source = sandbox.root.appendingPathComponent("source.bin")
        try bytes(3_000).write(to: source)
        _ = try ChunkedFile.seal(
            source, byteCount: 3_000, to: ItemStore.fileURL(in: store.itemDirectory(itemID), index: 0),
            chunkBytes: 1_024, itemID: itemID, index: 0, key: key)

        let wrong = sandbox.root.appendingPathComponent("wrong.bin")
        #expect(throws: VaultError.corruptedData) {
            _ = try store.writeFile(index: 0, of: itemID, key: key, byteCount: 2_999, to: wrong)
        }
        // Refused before any of it was written.
        #expect(try Data(contentsOf: wrong).isEmpty)

        let right = sandbox.root.appendingPathComponent("right.bin")
        let digest = try store.writeFile(index: 0, of: itemID, key: key, byteCount: 3_000, to: right)
        #expect(try Data(contentsOf: right) == bytes(3_000))
        #expect(digest == SHA256.hash(data: bytes(3_000)))
    }

    /// A file sealed whole begins with a random nonce. Once in 2^64 files that nonce begins with
    /// the marker; the file must still open whole.
    @Test func aWholeSealedFileThatBeginsWithTheMarkerStillOpens() throws {
        let key = SymmetricKey(size: .bits256)
        let itemID = UUID()
        let store = ItemStore(directory: sandbox.root.appendingPathComponent("items", isDirectory: true))
        let sealedURL = ItemStore.fileURL(in: store.itemDirectory(itemID), index: 3)
        try FileManager.default.createDirectory(at: sealedURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Long enough that the whole header's worth of bytes is there to be misread.
        let plaintext = bytes(500, seed: 4)
        let nonce = try AES.GCM.Nonce(data: ChunkedFile.marker + Data([1, 2, 3, 4]))
        let box = try AES.GCM.seal(
            plaintext, using: key, nonce: nonce, authenticating: VaultCrypto.fileAuthenticatedData(itemID: itemID, index: 3))
        try #require(box.combined).write(to: sealedURL)
        #expect(try isChunked(sealedURL))

        #expect(try store.fileData(index: 3, of: itemID, key: key) == plaintext)
        let restored = sandbox.root.appendingPathComponent("restored.bin")
        _ = try store.writeFile(index: 3, of: itemID, key: key, byteCount: 500, to: restored)
        #expect(try Data(contentsOf: restored) == plaintext)
    }

    /// A file that is not the size the scan found has changed since: sealing it stops, and the
    /// lock is abandoned with the original untouched.
    @Test func sealingStopsWhenTheFileIsNotTheSizeThatWasScanned() throws {
        let key = SymmetricKey(size: .bits256)
        let itemID = UUID()
        let source = sandbox.root.appendingPathComponent("source.bin")
        try bytes(3_000).write(to: source)
        for (stated, name) in [(3_001, "shorter than scanned"), (2_999, "longer than scanned"), (2_048, "longer by a chunk")] {
            let destination = sandbox.root.appendingPathComponent("sealed-\(stated)")
            #expect(throws: VaultError.verificationFailed, "\(name)") {
                _ = try ChunkedFile.seal(source, byteCount: stated, to: destination, chunkBytes: 1_024, itemID: itemID, index: 0, key: key)
            }
        }
        #expect(try Data(contentsOf: source) == bytes(3_000))
    }

    /// The lock reads every sealed file back before the original may go. That check fails only
    /// when storage or the sealing went wrong, so it is tried here on its own: a sealed copy that
    /// is not what was sealed must stop the lock, whole or in chunks.
    @Test func theLocksCheckRefusesASealedCopyThatIsNotWhatWasSealed() throws {
        let key = SymmetricKey(size: .bits256)
        let itemID = UUID()
        let locker = FolderLocker(store: ItemStore(directory: sandbox.root.appendingPathComponent("items")), chunkBytes: 1_024)
        for (size, chunked) in [(5_000, true), (700, false)] {
            let source = sandbox.root.appendingPathComponent("source-\(size).bin")
            try bytes(size, seed: 5).write(to: source)
            let file = SourceFile(url: source, relativePath: "f.bin", byteCount: size, modificationDate: nil)
            let sealedURL = sandbox.root.appendingPathComponent("sealed-\(size)")
            let sealed = try locker.seal(file, index: 2, to: sealedURL, itemID: itemID, itemKey: key)
            #expect(sealed.isChunked == chunked)
            #expect(sealed.digest == SHA256.hash(data: bytes(size, seed: 5)))
            try locker.verify(sealedURL, matches: sealed, index: 2, itemID: itemID, itemKey: key)

            // In another slot it is not this file.
            #expect(throws: VaultError.verificationFailed) {
                try locker.verify(sealedURL, matches: sealed, index: 3, itemID: itemID, itemKey: key)
            }
            // A byte went wrong on its way to storage.
            let good = try Data(contentsOf: sealedURL)
            var bad = good
            bad[bad.count / 2] ^= 0x04
            try bad.write(to: sealedURL)
            #expect(throws: VaultError.verificationFailed) {
                try locker.verify(sealedURL, matches: sealed, index: 2, itemID: itemID, itemKey: key)
            }
            // It opens, but is another file's bytes.
            let otherSource = sandbox.root.appendingPathComponent("other-\(size).bin")
            try bytes(size, seed: 6).write(to: otherSource)
            let otherURL = sandbox.root.appendingPathComponent("sealed-other-\(size)")
            _ = try locker.seal(
                SourceFile(url: otherSource, relativePath: "f.bin", byteCount: size, modificationDate: nil),
                index: 2, to: otherURL, itemID: itemID, itemKey: key)
            #expect(throws: VaultError.verificationFailed) {
                try locker.verify(otherURL, matches: sealed, index: 2, itemID: itemID, itemKey: key)
            }
        }
    }

    /// A header and a file sealed whole authenticate different things, so the one never opens as
    /// the other: a small whole-sealed file with the marker put in front is not a chunked file,
    /// even when its sixteen bytes read as plausible sizes.
    @Test func aWholeSealedFileIsNeverAHeader() throws {
        let key = SymmetricKey(size: .bits256)
        let itemID = UUID()
        let plausible = ChunkedFile.Header(chunkBytes: 1_024, byteCount: 100).encoded
        let wholeBox = try VaultCrypto.seal(plausible, using: key, authenticating: VaultCrypto.fileAuthenticatedData(itemID: itemID, index: 0))
        let forged = sandbox.root.appendingPathComponent("forged")
        try (ChunkedFile.marker + wholeBox + Data(repeating: 9, count: 100 + 28)).write(to: forged)

        var handed = 0
        let header = try ChunkedFile.open(forged, itemID: itemID, index: 0, key: key) { _ in handed += 1 }
        #expect(header == nil)
        #expect(handed == 0)
        // Nor does a chunk open as a whole file, or a whole file as a chunk.
        let chunkBox = try VaultCrypto.seal(plausible, using: key, authenticating: VaultCrypto.chunkAuthenticatedData(itemID: itemID, index: 0, chunk: 0))
        #expect(throws: VaultError.corruptedData) {
            _ = try VaultCrypto.open(chunkBox, using: key, authenticating: VaultCrypto.fileAuthenticatedData(itemID: itemID, index: 0))
        }
        #expect(throws: VaultError.corruptedData) {
            _ = try VaultCrypto.open(wholeBox, using: key, authenticating: VaultCrypto.chunkAuthenticatedData(itemID: itemID, index: 0, chunk: 0))
        }
    }

    @Test func aFilesDigestIsTheSameReadInPieces() throws {
        for size in [0, 1, (1 << 20) - 1, 1 << 20, (1 << 20) + 1, 3 * (1 << 20) + 17] {
            let url = sandbox.root.appendingPathComponent("digest-\(size)")
            let data = bytes(size, seed: 3)
            try data.write(to: url)
            #expect(try FileSystem.sha256(ofFileAt: url) == SHA256.hash(data: data))
        }
    }

    /// A store over a scratch directory with one item's folders made, for placing sealed files by hand.
    private func scratchStore(_ itemID: UUID) throws -> ItemStore {
        let store = ItemStore(directory: sandbox.root.appendingPathComponent("items-\(UUID().uuidString)", isDirectory: true))
        try FileManager.default.createDirectory(at: ItemStore.filesDirectory(in: store.itemDirectory(itemID)), withIntermediateDirectories: true)
        return store
    }

    /// A file of `size` bytes that takes no room on disk and no time to make.
    private func makeSparseFile(at url: URL, size: Int, startingWith start: Data = Data()) throws {
        try start.write(to: url)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.truncate(atOffset: UInt64(size))
    }

    /// No build ever sealed more than 64 MiB whole. A larger sealed file that is not chunked is a
    /// chunked file with a damaged start; it is refused without being read, where reading it
    /// whole to find out could take more memory than the phone has (an independent review
    /// measured 825 MiB for a 256 MiB file, and the app would be killed for a larger one).
    @Test func aLargeSealedFileThatIsNotChunkedIsRefusedUnread() throws {
        let key = SymmetricKey(size: .bits256)
        let itemID = UUID()
        let store = try scratchStore(itemID)
        let sealed = ItemStore.fileURL(in: store.itemDirectory(itemID), index: 0)
        // Eight gigabytes: read whole, this test would not finish.
        try makeSparseFile(at: sealed, size: 8 << 30)

        #expect(throws: VaultError.corruptedData) { _ = try store.fileData(index: 0, of: itemID, key: key) }
        let restored = sandbox.root.appendingPathComponent("restored-large.bin")
        #expect(throws: VaultError.corruptedData) {
            _ = try store.writeFile(index: 0, of: itemID, key: key, byteCount: 8 << 30, to: restored)
        }

        // One byte over the largest file ever sealed whole is refused.
        try FileManager.default.removeItem(at: sealed)
        try makeSparseFile(at: sealed, size: ChunkedFile.maximumWholeSealedBytes + 1)
        #expect(throws: VaultError.corruptedData) { _ = try store.fileData(index: 0, of: itemID, key: key) }
    }

    /// The largest file an earlier build could seal whole, 64 MiB to the byte, must still open:
    /// the refusal above stops one byte past it and not at it.
    @Test func theLargestFileEverSealedWholeStillOpens() throws {
        let key = SymmetricKey(size: .bits256)
        let itemID = UUID()
        let store = try scratchStore(itemID)
        let sealedURL = ItemStore.fileURL(in: store.itemDirectory(itemID), index: 0)
        let size = 64 * 1024 * 1024
        var plaintext = Data(count: size)
        plaintext.withUnsafeMutableBytes { buffer in
            for offset in stride(from: 0, to: size, by: 4_099) { buffer[offset] = UInt8(truncatingIfNeeded: offset) }
        }
        let digest = SHA256.hash(data: plaintext)
        try VaultCrypto.seal(plaintext, using: key, authenticating: VaultCrypto.fileAuthenticatedData(itemID: itemID, index: 0))
            .write(to: sealedURL)
        plaintext = Data()
        #expect(try FileManager.default.attributesOfItem(atPath: sealedURL.path)[.size] as? Int == ChunkedFile.maximumWholeSealedBytes)

        #expect(SHA256.hash(data: try store.fileData(index: 0, of: itemID, key: key)) == digest)
        let restored = sandbox.root.appendingPathComponent("largest-whole.bin")
        #expect(try store.writeFile(index: 0, of: itemID, key: key, byteCount: size, to: restored) == digest)
        #expect(try FileSystem.sha256(ofFileAt: restored) == digest)
    }

    /// Neither reading nor restoring refuses a file for being large. A sealed file whose true
    /// header says 300 GiB is taken at its word and opened: here its chunks are empty space, so
    /// it fails as damaged at the first one, and not at any gate on size.
    @Test func noSizeIsRefusedForBeingLarge() throws {
        let key = SymmetricKey(size: .bits256)
        let itemID = UUID()
        let store = try scratchStore(itemID)
        let sealed = ItemStore.fileURL(in: store.itemDirectory(itemID), index: 0)
        let header = ChunkedFile.Header(chunkBytes: 4 << 20, byteCount: 300 << 30)
        #expect(header.isValid)
        let sealedHeader = try VaultCrypto.seal(
            header.encoded, using: key, authenticating: VaultCrypto.chunkedHeaderAuthenticatedData(itemID: itemID, index: 0))
        try makeSparseFile(at: sealed, size: header.sealedByteCount, startingWith: ChunkedFile.marker + sealedHeader)

        var accepted: ChunkedFile.Header?
        #expect(throws: VaultError.corruptedData) {
            _ = try ChunkedFile.open(sealed, itemID: itemID, index: 0, key: key, accept: { accepted = $0 }) { _ in }
        }
        // It got as far as the chunks: the header and the size were accepted.
        #expect(accepted == header)
        let restored = sandbox.root.appendingPathComponent("huge.bin")
        #expect(throws: VaultError.corruptedData) {
            _ = try store.writeFile(index: 0, of: itemID, key: key, byteCount: 300 << 30, to: restored)
        }
    }

    // MARK: The checks, from end to end

    private func spoil(_ url: URL) {
        guard var bytes = try? Data(contentsOf: url), !bytes.isEmpty else { return }
        bytes[bytes.count / 2] ^= 0x20
        try? bytes.write(to: url)
    }

    /// The promise the lock rests on: the original is deleted only after the sealed copy has
    /// been read back and found right. Here storage spoils one sealed file, whole or chunked,
    /// between its writing and its reading back; the lock must stop, keep the folder exactly as
    /// it was, and leave nothing in the vault.
    @Test func aLockWhoseSealedCopyGoesBadKeepsTheOriginalAndLeavesNoItem() throws {
        let files = ["1.bin": bytes(700, seed: 1), "2.bin": bytes(5_000, seed: 2), "3.bin": bytes(300, seed: 3)]
        for spoiledIndex in [0, 1] {   // a file sealed whole, then one sealed in chunks
            let store = ItemStore(directory: sandbox.root.appendingPathComponent("vault-\(spoiledIndex)/items", isDirectory: true))
            let source = try sandbox.makeFolder("Kept \(spoiledIndex)", files)
            var locker = FolderLocker(store: store, chunkBytes: 1_024)
            let recorder = Recorder<String>()
            locker.sealedFileWritten = { url in
                recorder.record(url.lastPathComponent)
                if url.lastPathComponent == String(spoiledIndex) { self.spoil(url) }
            }

            #expect(throws: VaultError.verificationFailed) {
                _ = try locker.lock(source, masterKey: SymmetricKey(size: .bits256), progress: nil)
            }

            // It stopped at the spoiled file, and the check ran for each file before it.
            #expect(recorder.values == (0...spoiledIndex).map(String.init))
            #expect(try readTree(source) == files)
            #expect(try store.itemIDs().isEmpty)
            #expect(try FileManager.default.contentsOfDirectory(atPath: store.directory.path).isEmpty)
        }
    }

    /// The same for removing a lock: the vault's copy goes only after every restored file has
    /// been read back and found right.
    @Test func aRestoreWhoseFileGoesBadKeepsTheItemAndShowsNoFolder() throws {
        let files = ["1.bin": bytes(700, seed: 1), "2.bin": bytes(5_000, seed: 2)]
        let masterKey = SymmetricKey(size: .bits256)
        let store = ItemStore(directory: sandbox.root.appendingPathComponent("vault-restore/items", isDirectory: true))
        let item = try FolderLocker(store: store, chunkBytes: 1_024)
            .lock(sandbox.makeFolder("Locked", files), masterKey: masterKey, progress: nil)
        let itemKey = VaultCrypto.itemKey(masterKey: masterKey, itemID: item.id)
        #expect(try sandbox.documentsEntries().isEmpty)

        for spoiledName in ["1.bin", "2.bin"] {
            var restorer = FolderRestorer(store: store)
            let seen = Recorder<String>()
            restorer.restoredFileWritten = { url in
                seen.record(url.lastPathComponent)
                if url.lastPathComponent == spoiledName { self.spoil(url) }
            }
            let documents = sandbox.documents
            #expect(throws: VaultError.verificationFailed) {
                _ = try restorer.restore(item.id, stagedIn: documents, placedIn: { documents }, itemKey: itemKey, progress: nil)
            }
            #expect(seen.values.last == spoiledName)
            #expect(try sandbox.documentsEntries().isEmpty)
            #expect(try store.itemIDs() == [item.id])
        }

        // Left alone, it restores exactly.
        let documents = sandbox.documents
        let restored = try FolderRestorer(store: store).restore(
            item.id, stagedIn: documents, placedIn: { documents }, itemKey: itemKey, progress: nil)
        #expect(try readTree(restored) == files)
        #expect(try store.itemIDs().isEmpty)
    }

    /// Removing a lock reads every restored file back before the vault's copy may go. That check
    /// fails only when storage went wrong, so it is tried here on its own.
    @Test func theRestoresCheckRefusesAFileThatIsNotWhatWasDecrypted() throws {
        let restorer = FolderRestorer(store: ItemStore(directory: sandbox.root.appendingPathComponent("items")))
        let restored = sandbox.root.appendingPathComponent("restored.bin")
        let plaintext = bytes(3 * (1 << 20) + 5, seed: 8)
        try plaintext.write(to: restored)
        let digest = SHA256.hash(data: plaintext)

        try restorer.check(restored, holds: digest)

        var changed = plaintext
        changed[changed.count - 3] ^= 0x10
        try changed.write(to: restored)
        #expect(throws: VaultError.verificationFailed) { try restorer.check(restored, holds: digest) }
        try plaintext.dropLast().write(to: restored)
        #expect(throws: VaultError.verificationFailed) { try restorer.check(restored, holds: digest) }
        try FileManager.default.removeItem(at: restored)
        #expect(throws: VaultError.verificationFailed) { try restorer.check(restored, holds: digest) }
    }

    /// Bytes sealed on 2026-11-27 the way every build has sealed a small file: AES-256-GCM in
    /// combined form, authenticating the item's ID and the file's index. Made outside this
    /// package and kept here as they are, so that a change to how a whole file is opened, or to
    /// what it authenticates, fails this test instead of making locked folders unreadable.
    @Test func aFileSealedByAnEarlierBuildOpens() throws {
        let key = SymmetricKey(data: Data((0..<32).map { UInt8($0) }))
        let itemID = try #require(UUID(uuidString: "0F1E2D3C-4B5A-4978-8695-A4B3C2D1E0F9"))
        let hex = "6465666768696a6b6c6d6e6f0769b70e168776e9560d338df703039127e26063f3188600c2fd8c3b9ec2c92df0c972f07e24b635ccde4a0889975103d10354fb658b62914c1e9d85"
        let sealedBytes = Data(stride(from: 0, to: hex.count, by: 2).map { offset in
            UInt8(hex.dropFirst(offset).prefix(2), radix: 16)!
        })
        let plaintext = Data("Orihon whole-file fixture, sealed 2026-11-27".utf8)
        let store = try scratchStore(itemID)
        try sealedBytes.write(to: ItemStore.fileURL(in: store.itemDirectory(itemID), index: 7))

        #expect(try store.fileData(index: 7, of: itemID, key: key) == plaintext)
        let restored = sandbox.root.appendingPathComponent("fixture.bin")
        let digest = try store.writeFile(index: 7, of: itemID, key: key, byteCount: plaintext.count, to: restored)
        #expect(try Data(contentsOf: restored) == plaintext)
        #expect(digest == SHA256.hash(data: plaintext))
        // In another slot, or under another key, it does not open.
        try sealedBytes.write(to: ItemStore.fileURL(in: store.itemDirectory(itemID), index: 6))
        #expect(throws: VaultError.corruptedData) { _ = try store.fileData(index: 6, of: itemID, key: key) }
        #expect(throws: VaultError.corruptedData) { _ = try store.fileData(index: 7, of: itemID, key: SymmetricKey(size: .bits256)) }
    }

    /// The scan is taken again before the original is deleted. Sealing a large file takes long
    /// enough for a file to be swapped or rewritten meanwhile, and a copy from Finder keeps the
    /// size and puts the date back; the second scan must still differ.
    @Test func theSecondScanNoticesAFileReplacedOrRewrittenWithTheSameSizeAndDate() throws {
        let folder = try sandbox.makeFolder("Scanned", ["a.bin": bytes(2_000, seed: 1), "b.bin": bytes(500, seed: 2)])
        let file = folder.appendingPathComponent("a.bin")
        let date = Date(timeIntervalSince1970: 1_500_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        let first = try SourceScanner.scan(folder)
        #expect(first.allSatisfy { $0.identity != nil })

        // Only read: nothing differs, or every lock would fail.
        _ = try Data(contentsOf: file)
        _ = ImageMetadata.pixelSize(ofFileAt: file)
        #expect(try SourceScanner.scan(folder) == first)

        // Rewritten in place, same size, date put back.
        let handle = try FileHandle(forWritingTo: file)
        try handle.write(contentsOf: bytes(2_000, seed: 9))
        try handle.close()
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        let second = try SourceScanner.scan(folder)
        #expect(second.map(\.byteCount) == first.map(\.byteCount))
        #expect(second.map(\.modificationDate) == first.map(\.modificationDate))
        #expect(second != first)

        // Replaced by another file of the same size and date.
        let replacement = folder.appendingPathComponent("a.new")
        try bytes(2_000, seed: 7).write(to: replacement)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: replacement.path)
        _ = try FileManager.default.replaceItemAt(file, withItemAt: replacement)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        let third = try SourceScanner.scan(folder)
        #expect(third.map(\.relativePath) == first.map(\.relativePath))
        #expect(third != second && third != first)
    }

    @Test func headerSizes() {
        let header = ChunkedFile.Header(chunkBytes: 1_024, byteCount: 5_000)
        #expect(header.chunkCount == 5)
        #expect((0..<5).map(header.length(ofChunk:)) == [1_024, 1_024, 1_024, 1_024, 904])
        #expect(ChunkedFile.Header(encoded: header.encoded) == header)
        #expect(ChunkedFile.Header(chunkBytes: 1_024, byteCount: 2_048).chunkCount == 2)
        #expect(ChunkedFile.Header(chunkBytes: 1_024, byteCount: 2_049).chunkCount == 3)
        #expect(ChunkedFile.Header(chunkBytes: 1_024, byteCount: 1).chunkCount == 1)
        // Sizes this package never writes.
        #expect(!ChunkedFile.Header(chunkBytes: 0, byteCount: 10).isValid)
        #expect(!ChunkedFile.Header(chunkBytes: ChunkedFile.maximumChunkBytes + 1, byteCount: 10).isValid)
        #expect(!ChunkedFile.Header(chunkBytes: 1_024, byteCount: 0).isValid)
        #expect(!ChunkedFile.Header(chunkBytes: 1_024, byteCount: Int.max).isValid)
        // No size a disk could hold is refused: a petabyte file in the default chunks is valid.
        #expect(ChunkedFile.Header(chunkBytes: 4 << 20, byteCount: 1 << 50).isValid)
        #expect(ChunkedFile.Header(chunkBytes: 4 << 20, byteCount: 200 << 30).chunkCount == 51_200)
        #expect(ChunkedFile.Header(encoded: Data(repeating: 0xFF, count: 16)) == nil)
        #expect(ChunkedFile.Header(encoded: Data(count: 15)) == nil)
    }
}
