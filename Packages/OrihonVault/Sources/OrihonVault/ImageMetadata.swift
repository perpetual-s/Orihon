import Foundation
import ImageIO

/// Display size of an image, orientation applied.
struct PixelSize: Equatable {
    let width: Int
    let height: Int
}

enum ImageMetadata {
    /// Reads the primary image's size from its header without decoding pixels. Returns nil when
    /// ImageIO does not recognize `data` as an image. EXIF orientations 5–8 rotate by a quarter
    /// turn, so width and height swap.
    static func pixelSize(of data: Data) -> PixelSize? {
        CGImageSourceCreateWithData(data as CFData, options).flatMap(pixelSize(of:))
    }

    /// The same for a file on disk, read from its header: for a file too large to load whole.
    static func pixelSize(ofFileAt url: URL) -> PixelSize? {
        CGImageSourceCreateWithURL(url as CFURL, options).flatMap(pixelSize(of:))
    }

    private static var options: CFDictionary { [kCGImageSourceShouldCache: false] as CFDictionary }

    private static func pixelSize(of source: CGImageSource) -> PixelSize? {
        guard CGImageSourceGetType(source) != nil,
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(
                  source, CGImageSourceGetPrimaryImageIndex(source), options) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0
        else { return nil }
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        return (5...8).contains(orientation)
            ? PixelSize(width: height, height: width)
            : PixelSize(width: width, height: height)
    }
}
