import CoreGraphics
import Foundation
import ImageIO

/// A book's page images, wherever they are stored: a folder in Documents, or the
/// encrypted vault through an adapter in the app.
///
/// A conforming type needs only `pageCount` and `data(forPage:)`; every other member has a
/// default built on those two. Override `pixelSize(ofPage:)` when sizes are known without
/// reading the image (the vault keeps them in its manifest), and `imageSource(forPage:)` when
/// ImageIO can read the page more cheaply than from a `Data` (a file URL).
///
/// Members other than `pageCount` read or decode images; call them off the main thread.
public protocol PageSource: Sendable {
    var pageCount: Int { get }

    /// The page's displayed size in pixels, after EXIF orientation, without decoding the
    /// image. `nil` if the page cannot be read or `index` is outside the book.
    /// The default parses the header from `imageSource(forPage:)`.
    func pixelSize(ofPage index: Int) -> CGSize?

    /// The page's encoded image bytes.
    /// - Throws: `PageSourceError.pageOutOfRange` for an index outside the book, or the
    ///   underlying read error.
    func data(forPage index: Int) throws -> Data

    /// An ImageIO source for the page, or `nil` if the page cannot be read or `index` is
    /// outside the book. The default wraps `data(forPage:)`.
    func imageSource(forPage index: Int) -> CGImageSource?
}

/// Errors thrown by `PageSource` conformances in this module.
public enum PageSourceError: Error, Equatable {
    case pageOutOfRange(index: Int, pageCount: Int)
}

extension PageSource {
    public func imageSource(forPage index: Int) -> CGImageSource? {
        guard (0..<pageCount).contains(index), let data = try? data(forPage: index) else { return nil }
        return CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
    }

    public func pixelSize(ofPage index: Int) -> CGSize? {
        imageSource(forPage: index).flatMap(PageImageDecoder.pixelSize(of:))
    }

    /// The pages wider than tall (as displayed), which the layout treats as already-joined
    /// spreads. A square or unreadable page is not wide. Calls `pixelSize(ofPage:)` for every
    /// page, so with the default implementation it reads every page's bytes in full.
    public func widePages() -> Set<Int> {
        Set((0..<pageCount).filter { index in
            guard let size = pixelSize(ofPage: index) else { return false }
            return size.width > size.height
        })
    }

    /// The page, or one half of it, decoded and downsampled; see
    /// `PageImageDecoder.decode(_:crop:maxPixelDimension:)` for what the bound means.
    /// `nil` if the page cannot be read or decoded, or `index` is outside the book.
    public func image(forPage index: Int, crop: PageCrop, maxPixelDimension: Int) -> CGImage? {
        imageSource(forPage: index).flatMap {
            PageImageDecoder.decode($0, crop: crop, maxPixelDimension: maxPixelDimension)
        }
    }
}

/// The pages of a book folder in Documents.
///
/// ImageIO reads each page straight from its file, so measuring a page reads only its
/// header and decoding never holds the whole encoded file in a `Data` first.
public struct FolderPageSource: PageSource {
    /// The page files, in reading order.
    public let pageURLs: [URL]

    /// The pages of the book folder at `directory`, as `LibraryScanner.pageURLs(inBook:)`
    /// lists them. Throws when the folder cannot be listed.
    public init(directory: URL, scanner: LibraryScanner = LibraryScanner()) throws {
        self.init(pageURLs: try scanner.pageURLs(inBook: directory))
    }

    /// Pages in the order given.
    public init(pageURLs: [URL]) {
        self.pageURLs = pageURLs
    }

    public var pageCount: Int { pageURLs.count }

    public func data(forPage index: Int) throws -> Data {
        guard pageURLs.indices.contains(index) else {
            throw PageSourceError.pageOutOfRange(index: index, pageCount: pageCount)
        }
        return try Data(contentsOf: pageURLs[index])
    }

    public func imageSource(forPage index: Int) -> CGImageSource? {
        guard pageURLs.indices.contains(index) else { return nil }
        return CGImageSourceCreateWithURL(pageURLs[index] as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
    }
}
