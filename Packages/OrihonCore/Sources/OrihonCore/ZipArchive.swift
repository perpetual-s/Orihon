import Compression
import Foundation
import zlib

/// A ZIP archive (a CBZ, or the container of an EPUB): its directory, and its entries read out
/// one at a time, each streamed to a file without being held whole, or read into memory when it
/// is a small document.
///
/// Written for files from anywhere, so every size, count and offset the file gives is checked
/// against the file before it is used, and arithmetic on them reports overflow instead of
/// wrapping: whatever the bytes, reading ends in an entry or in
/// `ComicFileImporter.Failure.damaged`, never in a read past the file or an allocation the file
/// does not justify. The file is read at explicit offsets and never mapped or read whole.
///
/// - The directory is found from its end record, searched for backwards through a trailing
///   comment; ZIP64's locator, end record and per-entry fields give sizes and offsets past 4 GB
///   and counts past 65,535. Bytes put before the archive (a self-extracting stub) are allowed
///   for, as other readers allow them.
/// - The central directory is trusted for sizes, checksums and flags; an entry's local header is
///   read only to find where its data starts. No entry's data may reach into the next entry or
///   the directory, so entries that share their data, the trick of a "zip bomb" that unpacks a
///   few kilobytes into terabytes, are refused.
/// - Stored (0) and deflated (8) entries are read, deflate through the system's Compression
///   framework; what comes out is checked against the declared size, never allowed past it, and
///   against the CRC-32.
final class ZipArchive {
    struct Entry {
        /// The name decoded (`ZipNames`), a path with "/" between its names.
        let path: String
        let isDirectory: Bool
        let isSymbolicLink: Bool
        /// A device, pipe or socket by its Unix mode: neither a file nor a folder.
        let isSpecial: Bool
        let method: UInt16
        let flags: UInt16
        let compressedSize: UInt64
        let uncompressedSize: UInt64
        let crc32: UInt32
        /// Where its local header is, the bytes before the archive allowed for.
        let localHeaderOffset: UInt64

        /// Encrypted the traditional way (bit 0), by strong encryption (bit 6), or by WinZip's AES
        /// (method 99).
        var isEncrypted: Bool { flags & 0x0001 != 0 || flags & 0x0040 != 0 || method == 99 }
    }

    let entries: [Entry]

    private let file: ReadOnlyFile
    /// Every local header's offset and the directory's start, in order: an entry's data must end
    /// at or before the next of these after its own header.
    private let boundaries: [UInt64]

    /// How much is read from the file, and written out, at a time.
    static let chunkSize = 256 * 1024

    private static let localHeaderSignature: UInt32 = 0x0403_4B50
    private static let centralHeaderSignature: UInt32 = 0x0201_4B50
    private static let endSignature: UInt32 = 0x0605_4B50
    private static let zip64LocatorSignature: UInt32 = 0x0706_4B50
    private static let zip64EndSignature: UInt32 = 0x0606_4B50

    /// Reads the directory of the archive `file` holds.
    init(file: ReadOnlyFile) throws {
        self.file = file
        let directory = try Self.findDirectory(in: file)
        var stored: [ZipNames.Stored] = []
        var parsed: [(fields: CentralFields, name: Int)] = []
        let reader = SequentialReader(file: file, from: directory.start, to: directory.end)
        // Entries until the directory's end, or until a record that is not one: the
        // specification lets a digital signature close the directory, and some writers leave
        // padding there.
        while reader.remaining >= 46, try reader.peek(4).littleEndian32(at: 0) == Self.centralHeaderSignature {
            if parsed.count % 4096 == 0 { try Task.checkCancellation() }
            let fields = try Self.readCentralHeader(from: reader, adjustment: directory.adjustment)
            parsed.append((fields, stored.count))
            stored.append(fields.name)
        }
        // As many as the end record says, which without ZIP64 is the count's last 16 bits: old
        // writers wrap it past 65,535 entries. One missing is a directory cut short or garbled.
        let found = UInt64(parsed.count)
        guard directory.isZip64 ? found == directory.count : found % 0x1_0000 == directory.count % 0x1_0000 else {
            throw ComicFileImporter.Failure.damaged
        }
        let names = try ZipNames.decode(stored)
        entries = parsed.map { $0.fields.entry(path: names[$0.name]) }

        try Task.checkCancellation()
        let offsets = entries.map(\.localHeaderOffset).sorted()
        for (first, second) in zip(offsets, offsets.dropFirst()) where first == second {
            throw ComicFileImporter.Failure.damaged
        }
        boundaries = (offsets + [directory.start]).sorted()
    }

    // MARK: Reading entries

    /// Throws why `entry` cannot be read: it needs a password, or is compressed by a method not
    /// read here. A directory or a link is never read and passes.
    func checkReadable(_ entry: Entry) throws {
        guard !entry.isDirectory, !entry.isSymbolicLink else { return }
        if entry.isEncrypted { throw ComicFileImporter.Failure.passwordProtected }
        guard entry.method == 0 || entry.method == 8 else { throw ComicFileImporter.Failure.unsupportedCompression }
    }

    /// Streams `entry`'s contents to `output`, a chunk at a time, and checks that exactly its
    /// declared size came out and that its CRC-32 matches. Looks for the calling task's
    /// cancellation between chunks.
    func extract(_ entry: Entry, to output: StagedFile) throws {
        try read(entry) { try output.write($0) }
    }

    /// `entry`'s contents in memory: for an EPUB's documents. Refused as damaged when its
    /// declared size is over `limit`, so a small archive cannot make the app allocate gigabytes.
    /// Memory is taken as the data comes, never on the declared size's word alone.
    func contents(of entry: Entry, upTo limit: Int) throws -> Data {
        guard entry.uncompressedSize <= UInt64(limit) else { throw ComicFileImporter.Failure.damaged }
        var data = Data()
        data.reserveCapacity(Int(min(entry.uncompressedSize, UInt64(Self.chunkSize))))
        try read(entry) { data.append(contentsOf: $0) }
        return data
    }

    private func read(_ entry: Entry, into sink: (UnsafeRawBufferPointer) throws -> Void) throws {
        try checkReadable(entry)
        let start = try dataStart(of: entry)
        var crc = zlib.crc32(0, nil, 0)
        var produced: UInt64 = 0
        func deliver(_ chunk: UnsafeRawBufferPointer) throws {
            guard !chunk.isEmpty else { return }
            let (total, overflow) = produced.addingReportingOverflow(UInt64(chunk.count))
            // Never past the declared size: what a stream would make beyond it is not written.
            guard !overflow, total <= entry.uncompressedSize else { throw ComicFileImporter.Failure.damaged }
            produced = total
            crc = zlib.crc32(crc, chunk.baseAddress?.assumingMemoryBound(to: Bytef.self), uInt(chunk.count))
            try sink(chunk)
        }
        switch entry.method {
        case 0:
            guard entry.compressedSize == entry.uncompressedSize else { throw ComicFileImporter.Failure.damaged }
            try copyStored(from: start, count: entry.compressedSize, deliver: deliver)
        default:
            // An empty file some writers deflate to no bytes at all, which is no deflate stream.
            if entry.compressedSize > 0 || entry.uncompressedSize > 0 {
                try inflate(from: start, count: entry.compressedSize, deliver: deliver)
            }
        }
        guard produced == entry.uncompressedSize, UInt32(crc) == entry.crc32 else { throw ComicFileImporter.Failure.damaged }
    }

    /// Where `entry`'s data begins, from its local header, after checking that the header is one
    /// and that the data lies wholly before the next entry's header or the directory.
    private func dataStart(of entry: Entry) throws -> UInt64 {
        let header = try file.bytes(at: entry.localHeaderOffset, count: 30)
        guard header.littleEndian32(at: 0) == Self.localHeaderSignature else { throw ComicFileImporter.Failure.damaged }
        let nameLength = UInt64(header.littleEndian16(at: 26)), extraLength = UInt64(header.littleEndian16(at: 28))
        let (start, overflow) = entry.localHeaderOffset.addingReportingOverflow(30 + nameLength + extraLength)
        let (end, endOverflow) = start.addingReportingOverflow(entry.compressedSize)
        guard !overflow, !endOverflow, end <= nextBoundary(after: entry.localHeaderOffset), end <= file.size else {
            throw ComicFileImporter.Failure.damaged
        }
        return start
    }

    /// The first of `boundaries` past `offset`, by binary search; the file's end when none is.
    private func nextBoundary(after offset: UInt64) -> UInt64 {
        var low = 0, high = boundaries.count
        while low < high {
            let middle = (low + high) / 2
            if boundaries[middle] > offset { high = middle } else { low = middle + 1 }
        }
        return low < boundaries.count ? boundaries[low] : file.size
    }

    private func copyStored(from start: UInt64, count: UInt64, deliver: (UnsafeRawBufferPointer) throws -> Void) throws {
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: Self.chunkSize, alignment: 16)
        defer { buffer.deallocate() }
        var done: UInt64 = 0
        while done < count {
            if Task.isCancelled { throw CancellationError() }
            let length = Int(min(UInt64(Self.chunkSize), count - done))
            let chunk = UnsafeMutableRawBufferPointer(rebasing: buffer[0..<length])
            guard try file.read(into: chunk, at: start + done) == length else { throw ComicFileImporter.Failure.damaged }
            try deliver(UnsafeRawBufferPointer(chunk))
            done += UInt64(length)
        }
    }

    /// Raw deflate (RFC 1951), which is what the Compression framework calls `COMPRESSION_ZLIB`,
    /// fed `count` bytes from `start` and drained a chunk at a time.
    private func inflate(from start: UInt64, count: UInt64, deliver: (UnsafeRawBufferPointer) throws -> Void) throws {
        let input = UnsafeMutablePointer<UInt8>.allocate(capacity: Self.chunkSize)
        let output = UnsafeMutablePointer<UInt8>.allocate(capacity: Self.chunkSize)
        defer {
            input.deallocate()
            output.deallocate()
        }
        var stream = compression_stream(dst_ptr: output, dst_size: 0, src_ptr: UnsafePointer(input), src_size: 0, state: nil)
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw POSIXError(.ENOMEM)
        }
        defer { compression_stream_destroy(&stream) }
        var fed: UInt64 = 0
        while true {
            if Task.isCancelled { throw CancellationError() }
            if stream.src_size == 0, fed < count {
                let length = Int(min(UInt64(Self.chunkSize), count - fed))
                guard try file.read(into: UnsafeMutableRawBufferPointer(start: input, count: length), at: start + fed) == length else {
                    throw ComicFileImporter.Failure.damaged
                }
                fed += UInt64(length)
                stream.src_ptr = UnsafePointer(input)
                stream.src_size = length
            }
            let sourceBefore = stream.src_size
            stream.dst_ptr = output
            stream.dst_size = Self.chunkSize
            let status = compression_stream_process(&stream, fed == count ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0)
            let made = Self.chunkSize - stream.dst_size
            try deliver(UnsafeRawBufferPointer(start: output, count: made))
            switch status {
            case COMPRESSION_STATUS_END:
                return
            case COMPRESSION_STATUS_OK:
                // Nothing taken in and nothing given out: with all the data in, the stream ends
                // early; with data waiting, it is stuck. Either way it would never end.
                if made == 0, stream.src_size == sourceBefore { throw ComicFileImporter.Failure.damaged }
            default:
                throw ComicFileImporter.Failure.damaged
            }
        }
    }

    // MARK: The directory

    private struct Directory {
        let start: UInt64
        let end: UInt64
        /// The bytes before the archive, added to every offset the archive states.
        let adjustment: UInt64
        /// How many entries the end record says there are, and whether ZIP64's record said it.
        let count: UInt64
        let isZip64: Bool
    }

    /// Finds the central directory from the end record, and ZIP64's when there is one.
    private static func findDirectory(in file: ReadOnlyFile) throws -> Directory {
        let size = file.size
        guard size >= 22 else { throw ComicFileImporter.Failure.damaged }
        let tailLength = Int(min(size, 22 + 0xFFFF))
        let tailStart = size - UInt64(tailLength)
        let tail = try file.bytes(at: tailStart, count: tailLength)
        // Backwards, since a comment of up to 64 KB may follow. One whose comment ends the file
        // exactly is the archive's; failing that, the last one whose comment fits, for a file with
        // bytes after its archive.
        var exact: Int?, fitting: Int?
        for index in stride(from: tailLength - 22, through: 0, by: -1) where tail.littleEndian32(at: index) == endSignature {
            let end = index + 22 + Int(tail.littleEndian16(at: index + 20))
            if end == tailLength {
                exact = index
                break
            }
            if fitting == nil, end <= tailLength { fitting = index }
        }
        guard let found = exact ?? fitting else { throw ComicFileImporter.Failure.damaged }
        let record = Array(tail[found..<(found + 22)])
        let recordOffset = tailStart + UInt64(found)

        var disk = UInt64(record.littleEndian16(at: 4)), directoryDisk = UInt64(record.littleEndian16(at: 6))
        var count = UInt64(record.littleEndian16(at: 10))
        var directorySize = UInt64(record.littleEndian32(at: 12)), directoryOffset = UInt64(record.littleEndian32(at: 16))
        var directoryEnd = recordOffset
        var isZip64 = false

        if let zip64 = try zip64End(before: recordOffset, in: file) {
            isZip64 = count == 0xFFFF
            if disk == 0xFFFF { disk = zip64.disk }
            if directoryDisk == 0xFFFF { directoryDisk = zip64.directoryDisk }
            if count == 0xFFFF { count = zip64.count }
            if directorySize == 0xFFFF_FFFF { directorySize = zip64.directorySize }
            if directoryOffset == 0xFFFF_FFFF { directoryOffset = zip64.directoryOffset }
            if zip64.disks > 1 { throw ComicFileImporter.Failure.partOfSplitArchive }
            directoryEnd = zip64.offset
        } else if count == 0xFFFF || directorySize == 0xFFFF_FFFF || directoryOffset == 0xFFFF_FFFF {
            // A ZIP64 archive whose ZIP64 records are not there; but a count of exactly 65,535,
            // and a directory that really is where the record says, are possible without them.
            if directorySize == 0xFFFF_FFFF || directoryOffset == 0xFFFF_FFFF { throw ComicFileImporter.Failure.damaged }
        }
        guard disk == 0, directoryDisk == 0 else { throw ComicFileImporter.Failure.partOfSplitArchive }

        // Each directory entry takes at least 46 bytes, so a count the directory cannot hold is
        // refused before anything is allocated for it.
        let (minimum, overflow) = count.multipliedReportingOverflow(by: 46)
        guard !overflow, minimum <= directorySize else { throw ComicFileImporter.Failure.damaged }
        let (statedEnd, endOverflow) = directoryOffset.addingReportingOverflow(directorySize)
        guard !endOverflow, statedEnd <= directoryEnd else { throw ComicFileImporter.Failure.damaged }
        guard directorySize > 0 else {
            return Directory(start: directoryEnd, end: directoryEnd, adjustment: 0, count: count, isZip64: isZip64)
        }
        // Where the directory says it is, or, when bytes were put before the archive, that many
        // bytes later: the directory then still ends where its end record begins.
        let shift = directoryEnd - statedEnd
        for adjustment in shift == 0 ? [0] : [shift, 0] {
            let start = directoryOffset + adjustment
            if try file.bytes(at: start, count: 4).littleEndian32(at: 0) == centralHeaderSignature {
                return Directory(start: start, end: start + directorySize, adjustment: adjustment, count: count, isZip64: isZip64)
            }
        }
        throw ComicFileImporter.Failure.damaged
    }

    private struct Zip64End {
        let offset: UInt64
        let disk: UInt64
        let directoryDisk: UInt64
        let disks: UInt64
        let count: UInt64
        let directorySize: UInt64
        let directoryOffset: UInt64
    }

    /// ZIP64's end record, through the locator just before the end record, or `nil` when there
    /// is no locator. A locator whose record is not where it says, nor right before it (for
    /// bytes put before the archive), is damage.
    private static func zip64End(before recordOffset: UInt64, in file: ReadOnlyFile) throws -> Zip64End? {
        guard recordOffset >= 20 + 56 else { return nil }
        let locator = try file.bytes(at: recordOffset - 20, count: 20)
        guard locator.littleEndian32(at: 0) == zip64LocatorSignature else { return nil }
        let stated = locator.littleEndian64(at: 8)
        let disks = UInt64(locator.littleEndian32(at: 16))
        let besideLocator = recordOffset - 20 - 56
        for offset in (stated == besideLocator ? [stated] : [stated, besideLocator]) where offset <= besideLocator {
            let record = try file.bytes(at: offset, count: 56)
            guard record.littleEndian32(at: 0) == zip64EndSignature else { continue }
            return Zip64End(
                offset: offset, disk: UInt64(record.littleEndian32(at: 16)), directoryDisk: UInt64(record.littleEndian32(at: 20)),
                disks: disks, count: record.littleEndian64(at: 32), directorySize: record.littleEndian64(at: 40),
                directoryOffset: record.littleEndian64(at: 48))
        }
        throw ComicFileImporter.Failure.damaged
    }

    /// What one directory entry says, before its name is decoded.
    private struct CentralFields {
        let name: ZipNames.Stored
        let hostSystem: UInt8
        let flags: UInt16
        let method: UInt16
        let crc32: UInt32
        let compressedSize: UInt64
        let uncompressedSize: UInt64
        let externalAttributes: UInt32
        let localHeaderOffset: UInt64

        func entry(path: String) -> Entry {
            // The Unix mode, where the archive was made on a Unix system (macOS's included).
            let mode = hostSystem == 3 || hostSystem == 19 ? (externalAttributes >> 16) & 0o170000 : 0
            let endsWithSeparator = path.unicodeScalars.last == "/" || path.unicodeScalars.last == "\\"
            // MS-DOS's directory attribute, for archives made on Windows.
            let dosDirectory = (hostSystem == 0 || hostSystem == 10 || hostSystem == 14) && externalAttributes & 0x10 != 0
            let isDirectory = endsWithSeparator || mode == 0o040000 || (dosDirectory && uncompressedSize == 0)
            let isSymbolicLink = mode == 0o120000
            let isSpecial = mode != 0 && mode != 0o100000 && mode != 0o040000 && mode != 0o120000
            return Entry(
                path: path, isDirectory: isDirectory && !isSymbolicLink, isSymbolicLink: isSymbolicLink, isSpecial: isSpecial,
                method: method, flags: flags, compressedSize: compressedSize, uncompressedSize: uncompressedSize, crc32: crc32,
                localHeaderOffset: localHeaderOffset)
        }
    }

    private static func readCentralHeader(from reader: SequentialReader, adjustment: UInt64) throws -> CentralFields {
        let header = try reader.read(46)
        guard header.littleEndian32(at: 0) == centralHeaderSignature else { throw ComicFileImporter.Failure.damaged }
        let flags = header.littleEndian16(at: 8)
        let nameBytes = try reader.read(Int(header.littleEndian16(at: 28)))
        let extra = try reader.read(Int(header.littleEndian16(at: 30)))
        try reader.skip(Int(header.littleEndian16(at: 32)))

        var uncompressed = UInt64(header.littleEndian32(at: 24)), compressed = UInt64(header.littleEndian32(at: 20))
        var offset = UInt64(header.littleEndian32(at: 42)), disk = UInt64(header.littleEndian16(at: 34))
        let needsZip64 = uncompressed == 0xFFFF_FFFF || compressed == 0xFFFF_FFFF || offset == 0xFFFF_FFFF
        var hasZip64 = false
        var unicodePath: String?
        // Extra fields: a 2-byte tag and a 2-byte length each. One that runs past the end is
        // taken as padding, which some writers leave, and ends the list.
        var index = 0
        while index + 4 <= extra.count {
            let tag = extra.littleEndian16(at: index), length = Int(extra.littleEndian16(at: index + 2))
            let body = index + 4
            guard body + length <= extra.count else { break }
            switch tag {
            case 0x0001:
                // ZIP64: 8-byte values for exactly the fields saturated above, in this order.
                var field = body
                func next(_ width: Int) throws -> UInt64 {
                    guard field + width <= body + length else { throw ComicFileImporter.Failure.damaged }
                    defer { field += width }
                    return width == 8 ? extra.littleEndian64(at: field) : UInt64(extra.littleEndian32(at: field))
                }
                guard !hasZip64 else { break }
                hasZip64 = true
                if uncompressed == 0xFFFF_FFFF { uncompressed = try next(8) }
                if compressed == 0xFFFF_FFFF { compressed = try next(8) }
                if offset == 0xFFFF_FFFF { offset = try next(8) }
                if disk == 0xFFFF { disk = try next(4) }
            case 0x7075:
                // Info-ZIP's Unicode Path: version 1, the CRC-32 of the stored name, the name in
                // UTF-8. Used only while that checksum shows it is a copy of this very name.
                guard length >= 5, extra[body] == 1 else { break }
                let checksum = nameBytes.withUnsafeBytes { zlib.crc32(0, $0.baseAddress?.assumingMemoryBound(to: Bytef.self), uInt($0.count)) }
                if UInt32(checksum) == extra.littleEndian32(at: body + 1) {
                    unicodePath = String(bytes: extra[(body + 5)..<(body + length)], encoding: .utf8)
                }
            default:
                break
            }
            index = body + length
        }
        // A field saturated to say "see ZIP64" with no ZIP64 field to see: its value is missing.
        guard !needsZip64 || hasZip64 else { throw ComicFileImporter.Failure.damaged }
        guard disk == 0 || disk == 0xFFFF else { throw ComicFileImporter.Failure.partOfSplitArchive }
        let (localOffset, overflow) = offset.addingReportingOverflow(adjustment)
        guard !overflow else { throw ComicFileImporter.Failure.damaged }
        return CentralFields(
            name: ZipNames.Stored(bytes: nameBytes, isFlaggedUTF8: flags & 0x0800 != 0, unicodePath: unicodePath),
            hostSystem: UInt8(header.littleEndian16(at: 4) >> 8), flags: flags, method: header.littleEndian16(at: 10),
            crc32: header.littleEndian32(at: 16), compressedSize: compressed, uncompressedSize: uncompressed,
            externalAttributes: header.littleEndian32(at: 38), localHeaderOffset: localOffset)
    }
}

/// Reads a range of a file from start to end, through a buffer, for the central directory,
/// which a large archive's thousands of entries make long.
final class SequentialReader {
    private let file: ReadOnlyFile
    private var position: UInt64
    private let end: UInt64
    private var buffer: [UInt8] = []
    private var index = 0

    init(file: ReadOnlyFile, from start: UInt64, to end: UInt64) {
        self.file = file
        position = start
        self.end = max(start, end)
    }

    /// Bytes left in the range, buffered or not.
    var remaining: UInt64 { end - position + UInt64(buffer.count - index) }

    /// The next `count` bytes; `ComicFileImporter.Failure.damaged` if the range ends first.
    func read(_ count: Int) throws -> [UInt8] {
        guard count > 0 else { return [] }
        guard UInt64(count) <= remaining else { throw ComicFileImporter.Failure.damaged }
        if buffer.count - index < count {
            let kept = Array(buffer[index...])
            let length = Int(min(UInt64(max(ZipArchive.chunkSize, count - kept.count)), end - position))
            buffer = kept + (try file.bytes(at: position, count: length))
            position += UInt64(length)
            index = 0
        }
        defer { index += count }
        return Array(buffer[index..<(index + count)])
    }

    func skip(_ count: Int) throws {
        _ = try read(count)
    }

    /// The next `count` bytes, left to be read again.
    func peek(_ count: Int) throws -> [UInt8] {
        let bytes = try read(count)
        index -= count
        return bytes
    }
}
