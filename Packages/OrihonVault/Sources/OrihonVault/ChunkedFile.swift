import CryptoKit
import Foundation

/// How a file larger than one chunk is sealed: in pieces, so that locking, reading and restoring
/// it never hold more than a chunk or two in memory, whatever its size. There is no largest file.
///
/// ```
/// "ORIHONC1"                                   the marker, 8 bytes
/// box(chunk size ‖ file size)                  two big-endian UInt64
/// box(chunk 0) box(chunk 1) … box(chunk n-1)   the file's bytes, a chunk at a time
/// ```
/// Every box is AES-256-GCM in combined form (nonce ‖ ciphertext ‖ tag) under the item key with a
/// random nonce, the same as a file sealed whole. What each box authenticates binds it to its
/// place: the header to the item and the file's slot, each chunk to the item, the slot and its
/// position in the file. So a chunk cannot be moved, repeated, or taken from another file or item,
/// and nothing sealed whole opens as a chunk or a header. The header gives the file's size, and
/// with it the number of chunks and the length of each, so a file cut short or added to does not
/// open either.
///
/// A file of one chunk or less is still sealed whole, exactly as before chunks existed, and every
/// item locked by an earlier build reads as it did. Which form a sealed file has is told from the
/// file itself: it is chunked if it begins with the marker and its header opens for its slot. A
/// file sealed whole begins with a random nonce, which is the marker once in 2^64 files; its
/// header then does not open, and it is read whole.
enum ChunkedFile {
    static let marker = Data("ORIHONC1".utf8)
    /// The nonce and tag around each box's ciphertext.
    static let boxOverhead = 12 + 16
    static let headerByteCount = marker.count + Header.encodedByteCount + boxOverhead
    /// A chunk is held in memory whole, so no header may name a larger one.
    static let maximumChunkBytes = 64 * 1024 * 1024
    /// The largest sealed file that can be one sealed whole: no build ever sealed a file over
    /// 64 MiB whole (that was the limit before chunks, and is the largest chunk since). A larger
    /// file that does not open as chunked is a chunked file whose start is damaged, and must be
    /// refused without being read: it may be many gigabytes.
    static let maximumWholeSealedBytes = maximumChunkBytes + boxOverhead

    struct Header: Equatable {
        static let encodedByteCount = 16

        let chunkBytes: Int
        let byteCount: Int

        /// Sizes this package writes: a chunk of a size memory can hold and a file that is not
        /// empty. The upper bound on the file is not a limit on what can be locked, only on what
        /// an `Int` can count: past it the arithmetic below would overflow.
        var isValid: Bool {
            (1...ChunkedFile.maximumChunkBytes).contains(chunkBytes) && (1...(Int.max / 32)).contains(byteCount)
        }

        var chunkCount: Int { (byteCount - 1) / chunkBytes + 1 }

        func length(ofChunk index: Int) -> Int {
            index < chunkCount - 1 ? chunkBytes : byteCount - chunkBytes * (chunkCount - 1)
        }

        /// The size of the whole sealed file.
        var sealedByteCount: Int { ChunkedFile.headerByteCount + byteCount + chunkCount * ChunkedFile.boxOverhead }

        var encoded: Data {
            var data = Data()
            for value in [UInt64(chunkBytes), UInt64(byteCount)] {
                withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) }
            }
            return data
        }

        init(chunkBytes: Int, byteCount: Int) {
            self.chunkBytes = chunkBytes
            self.byteCount = byteCount
        }

        init?(encoded: Data) {
            guard encoded.count == Self.encodedByteCount else { return nil }
            let values = stride(from: 0, to: Self.encodedByteCount, by: 8).map { offset in
                encoded.dropFirst(offset).prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            }
            guard let chunkBytes = Int(exactly: values[0]), let byteCount = Int(exactly: values[1]) else { return nil }
            self.init(chunkBytes: chunkBytes, byteCount: byteCount)
        }
    }

    /// Seals the file at `source`, which the scan found to hold `byteCount` bytes, into a new file
    /// at `destination`, and returns the SHA-256 of the bytes that were sealed.
    ///
    /// Throws ``VaultError/verificationFailed`` if the file turns out shorter or longer than
    /// `byteCount`: it changed after it was scanned.
    static func seal(
        _ source: URL, byteCount: Int, to destination: URL, chunkBytes: Int, itemID: UUID, index: Int, key: SymmetricKey
    ) throws -> SHA256Digest {
        let header = Header(chunkBytes: chunkBytes, byteCount: byteCount)
        precondition(header.isValid, "a chunked file needs a valid chunk size and at least one byte")
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        var hasher = SHA256()
        try FileSystem.write(to: destination, protected: true) { output in
            let sealedHeader = try VaultCrypto.seal(
                header.encoded, using: key,
                authenticating: VaultCrypto.chunkedHeaderAuthenticatedData(itemID: itemID, index: index))
            try output.write(contentsOf: marker + sealedHeader)
            for chunk in 0..<header.chunkCount {
                // Each chunk's buffers are let go before the next is read.
                try autoreleasepool {
                    let plaintext = try read(header.length(ofChunk: chunk), from: input)
                    guard plaintext.count == header.length(ofChunk: chunk) else { throw VaultError.verificationFailed }
                    hasher.update(data: plaintext)
                    try output.write(contentsOf: VaultCrypto.seal(
                        plaintext, using: key,
                        authenticating: VaultCrypto.chunkAuthenticatedData(itemID: itemID, index: index, chunk: chunk)))
                }
            }
            guard try read(1, from: input).isEmpty else { throw VaultError.verificationFailed }
        }
        return hasher.finalize()
    }

    /// Opens the sealed file at `url` if it is chunked: hands `accept` its header, then `body` each
    /// chunk's plaintext in order, and returns the header. Returns `nil`, having called neither,
    /// if the file is not chunked and is to be opened whole.
    ///
    /// Throws ``VaultError/corruptedData`` for a chunked file that is not as it was written: a
    /// wrong size, a chunk that does not open for its place, a header naming sizes this package
    /// never writes. `accept` may throw to refuse the file before any of it is handed over.
    @discardableResult
    static func open(
        _ url: URL, itemID: UUID, index: Int, key: SymmetricKey,
        accept: (Header) throws -> Void = { _ in }, _ body: (Data) throws -> Void
    ) throws -> Header? {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let start = try read(headerByteCount, from: handle)
        guard start.count == headerByteCount, start.prefix(marker.count) == marker,
              let encoded = try? VaultCrypto.open(
                  Data(start.dropFirst(marker.count)), using: key,
                  authenticating: VaultCrypto.chunkedHeaderAuthenticatedData(itemID: itemID, index: index))
        else { return nil }
        guard let header = Header(encoded: encoded), header.isValid,
              try handle.seekToEnd() == UInt64(header.sealedByteCount)
        else { throw VaultError.corruptedData }
        try handle.seek(toOffset: UInt64(headerByteCount))
        try accept(header)
        for chunk in 0..<header.chunkCount {
            try autoreleasepool {
                let length = header.length(ofChunk: chunk)
                let sealed = try read(length + boxOverhead, from: handle)
                guard sealed.count == length + boxOverhead else { throw VaultError.corruptedData }
                let plaintext = try VaultCrypto.open(
                    sealed, using: key,
                    authenticating: VaultCrypto.chunkAuthenticatedData(itemID: itemID, index: index, chunk: chunk))
                guard plaintext.count == length else { throw VaultError.corruptedData }
                try body(plaintext)
            }
        }
        return header
    }

    /// Up to `count` bytes from where `handle` stands: fewer only at the end of the file.
    private static func read(_ count: Int, from handle: FileHandle) throws -> Data {
        var data = Data()
        while data.count < count, let more = try handle.read(upToCount: count - data.count), !more.isEmpty {
            data.append(more)
        }
        return data
    }
}
