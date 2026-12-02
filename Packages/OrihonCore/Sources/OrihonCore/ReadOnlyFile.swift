import Foundation

/// A file opened only for reading, and read at explicit offsets (`pread`), so nothing is ever
/// mapped or read whole and two readers never share a position. What an import picks is read
/// through this and never written.
final class ReadOnlyFile {
    /// Its size in bytes when it was opened.
    let size: UInt64
    private let descriptor: Int32

    /// Opens the regular file at `path`, not a link standing there.
    init(path: String) throws {
        let descriptor = path.withCString { open($0, O_RDONLY | O_NOFOLLOW | O_CLOEXEC) }
        guard descriptor >= 0 else { throw POSIXError.current() }
        var status = stat()
        guard fstat(descriptor, &status) == 0 else {
            let error = POSIXError.current()
            Darwin.close(descriptor)
            throw error
        }
        guard status.st_mode & S_IFMT == S_IFREG, status.st_size >= 0 else {
            Darwin.close(descriptor)
            throw ComicFileImporter.Failure.sourceNotAFile
        }
        self.descriptor = descriptor
        size = UInt64(status.st_size)
    }

    deinit {
        Darwin.close(descriptor)
    }

    /// Reads into `buffer` from `offset`, as much as fits or as the file holds, and returns how
    /// many bytes came: fewer than asked only at the end of the file.
    func read(into buffer: UnsafeMutableRawBufferPointer, at offset: UInt64) throws -> Int {
        guard let base = buffer.baseAddress else { return 0 }
        var filled = 0
        while filled < buffer.count {
            let (position, overflow) = offset.addingReportingOverflow(UInt64(filled))
            guard !overflow, position <= UInt64(Int64.max) else { break }
            let count = pread(descriptor, base + filled, buffer.count - filled, off_t(position))
            if count < 0 {
                if errno == EINTR { continue }
                throw POSIXError.current()
            }
            if count == 0 { break }
            filled += count
        }
        return filled
    }

    /// Exactly `count` bytes from `offset`; `ComicFileImporter.Failure.damaged` if the file ends
    /// first, since a reader asks only for what the file's own structure says is there.
    func bytes(at offset: UInt64, count: Int) throws -> [UInt8] {
        guard count > 0 else { return [] }
        var bytes = [UInt8](repeating: 0, count: count)
        let read = try bytes.withUnsafeMutableBytes { try self.read(into: $0, at: offset) }
        guard read == count else { throw ComicFileImporter.Failure.damaged }
        return bytes
    }

    /// Up to `count` bytes from the start, fewer if the file is shorter.
    func head(_ count: Int) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: count)
        let read = try bytes.withUnsafeMutableBytes { try self.read(into: $0, at: 0) }
        return Array(bytes.prefix(read))
    }
}

/// Little-endian integers out of bytes a reader has already checked are there.
extension Array where Element == UInt8 {
    func littleEndian16(at index: Int) -> UInt16 {
        UInt16(self[index]) | UInt16(self[index + 1]) << 8
    }

    func littleEndian32(at index: Int) -> UInt32 {
        UInt32(self[index]) | UInt32(self[index + 1]) << 8 | UInt32(self[index + 2]) << 16 | UInt32(self[index + 3]) << 24
    }

    func littleEndian64(at index: Int) -> UInt64 {
        UInt64(littleEndian32(at: index)) | UInt64(littleEndian32(at: index + 4)) << 32
    }
}
