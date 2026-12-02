import CoreGraphics
import ImageIO

/// Decodes page images with ImageIO, which reads every supported format (WebP, PNG, JPEG,
/// AVIF, HEIC, GIF) with no dependencies.
///
/// Sizes and crops refer to the image as displayed: EXIF orientation is applied first, so a
/// phone photo stored sideways is measured and halved the way it looks. Only the primary
/// image is read, which for an animated GIF is its first frame.
public enum PageImageDecoder {
    /// The displayed size of the image in pixels, read from its header without decoding
    /// it. `nil` if the source holds no readable image.
    public static func pixelSize(of source: CGImageSource) -> CGSize? {
        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return nil }
        // Orientations 5 to 8 include a quarter turn, which swaps the displayed sides.
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        return (5...8).contains(orientation)
            ? CGSize(width: height, height: width)
            : CGSize(width: width, height: height)
    }

    /// Decodes the image, or one half of it, downsampling while decoding so a large page
    /// never exists in memory at full resolution.
    ///
    /// The decode happens in this call, not later when the image is drawn, so call it off
    /// the main thread. A half shares the decoded page's pixel buffer, so it holds about
    /// twice its own size in memory.
    ///
    /// - Parameters:
    ///   - crop: The part of the displayed image to return. A half of an odd-width image
    ///     splits it so the two halves cover every column once; the right half is the wider.
    ///   - maxPixelDimension: The longest side, in pixels, of the returned image. For a half
    ///     the bound applies to the half, so the full page is decoded up to twice that wide.
    ///     The image is never upscaled, so a page already within the bound keeps its size.
    /// - Returns: `nil` if the source holds no readable image or `maxPixelDimension` is not
    ///   positive.
    public static func decode(_ source: CGImageSource, crop: PageCrop, maxPixelDimension: Int) -> CGImage? {
        guard maxPixelDimension > 0, let size = pixelSize(of: source) else { return nil }
        let thumbnailSide = thumbnailLongestSide(
            width: Int(size.width), height: Int(size.height), crop: crop, maxPixelDimension: maxPixelDimension
        )
        let options: [CFString: Any] = [
            // Decode the image itself, never an embedded EXIF thumbnail, which is tiny.
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: thumbnailSide,
        ]
        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) else { return nil }

        let leftWidth = image.width / 2
        switch crop {
        case .full:
            return image
        case .leftHalf:
            return image.cropping(to: CGRect(x: 0, y: 0, width: leftWidth, height: image.height))
        case .rightHalf:
            return image.cropping(to: CGRect(x: leftWidth, y: 0, width: image.width - leftWidth, height: image.height))
        }
    }

    /// The longest side to decode the whole page at so the requested part fits within
    /// `maxPixelDimension`.
    ///
    /// ImageIO scales the longest side to exactly the value asked for and rounds the other
    /// side; each limit below keeps the unrounded side within the bound, so any rounding
    /// does too. Integer arithmetic avoids a floating-point result landing just under a
    /// whole number and losing a pixel.
    private static func thumbnailLongestSide(width: Int, height: Int, crop: PageCrop, maxPixelDimension bound: Int) -> Int {
        let longestSide = max(width, height)
        // Decoded height <= bound, and decoded width <= bound for a full page or 2 * bound
        // for a half, whose wider part is at most half the width rounded up.
        let widthLimit = crop == .full ? bound : 2 * bound
        return max(1, min(longestSide, bound * longestSide / height, widthLimit * longestSide / width))
    }
}
