import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Colours used by the test images, checked loosely so JPEG compression does not matter.
enum TestColor: Equatable {
    case red, green, blue, white

    var components: (red: CGFloat, green: CGFloat, blue: CGFloat) {
        switch self {
        case .red: (1, 0, 0)
        case .green: (0, 1, 0)
        case .blue: (0, 0, 1)
        case .white: (1, 1, 1)
        }
    }

    /// The test colour nearest to an 8-bit RGB pixel, or nil if none is close.
    init?(red: UInt8, green: UInt8, blue: UInt8) {
        func level(_ value: UInt8) -> CGFloat? {
            value > 200 ? 1 : value < 55 ? 0 : nil
        }
        guard let r = level(red), let g = level(green), let b = level(blue) else { return nil }
        let match = [TestColor.red, .green, .blue, .white].first { $0.components == (r, g, b) }
        guard let match else { return nil }
        self = match
    }
}

/// The colours of an image's four quadrants.
struct Quadrants: Equatable {
    var topLeft = TestColor.red
    var topRight = TestColor.green
    var bottomLeft = TestColor.blue
    var bottomRight = TestColor.white
}

/// An sRGB image of `width` x `height` pixels split into four coloured quadrants.
func makeQuadrantImage(width: Int, height: Int, quadrants: Quadrants = Quadrants()) -> CGImage {
    let context = makeRGBContext(width: width, height: height)
    let halfWidth = width / 2, halfHeight = height / 2
    // CoreGraphics puts y = 0 at the bottom.
    let rects: [(CGRect, TestColor)] = [
        (CGRect(x: 0, y: halfHeight, width: halfWidth, height: height - halfHeight), quadrants.topLeft),
        (CGRect(x: halfWidth, y: halfHeight, width: width - halfWidth, height: height - halfHeight), quadrants.topRight),
        (CGRect(x: 0, y: 0, width: halfWidth, height: halfHeight), quadrants.bottomLeft),
        (CGRect(x: halfWidth, y: 0, width: width - halfWidth, height: halfHeight), quadrants.bottomRight),
    ]
    for (rect, color) in rects {
        let c = color.components
        context.setFillColor(red: c.red, green: c.green, blue: c.blue, alpha: 1)
        context.fill(rect)
    }
    return context.makeImage()!
}

/// Encodes an image, optionally tagging an EXIF orientation without rotating the pixels.
func encode(_ image: CGImage, as type: UTType, orientation: Int? = nil) -> Data {
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
    let properties: [CFString: Any] = orientation.map { [kCGImagePropertyOrientation: $0] } ?? [:]
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    precondition(CGImageDestinationFinalize(destination), "could not encode the test image")
    return data as Data
}

func imageSource(_ data: Data) -> CGImageSource {
    CGImageSourceCreateWithData(data as CFData, nil)!
}

/// The colours at the centres of an image's four quadrants, as displayed.
func quadrants(of image: CGImage) -> Quadrants? {
    let width = image.width, height = image.height
    let context = makeRGBContext(width: width, height: height)
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
    // The context's memory starts at the top row.
    func color(x: Int, y: Int) -> TestColor? {
        let offset = y * context.bytesPerRow + x * 4
        return TestColor(red: pixels[offset], green: pixels[offset + 1], blue: pixels[offset + 2])
    }
    let left = width / 4, right = width * 3 / 4, top = height / 4, bottom = height * 3 / 4
    guard let topLeft = color(x: left, y: top), let topRight = color(x: right, y: top),
          let bottomLeft = color(x: left, y: bottom), let bottomRight = color(x: right, y: bottom) else { return nil }
    return Quadrants(topLeft: topLeft, topRight: topRight, bottomLeft: bottomLeft, bottomRight: bottomRight)
}

/// The colour of a whole image that is expected to be two colours, top and bottom.
func halves(of image: CGImage) -> (top: TestColor, bottom: TestColor)? {
    guard let quadrants = quadrants(of: image),
          quadrants.topLeft == quadrants.topRight, quadrants.bottomLeft == quadrants.bottomRight else { return nil }
    return (quadrants.topLeft, quadrants.bottomLeft)
}

private func makeRGBContext(width: Int, height: Int) -> CGContext {
    CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    )!
}

/// The committed WebP test image: 16 x 8 pixels, quadrants red, green / blue, white (the
/// `Quadrants` default). Made with `cwebp -lossless -exact -metadata none` from a PNG drawn
/// by `makeQuadrantImage(width: 16, height: 8)`, so its colours are exact.
func webPFixtureURL() throws -> URL {
    guard let url = Bundle.module.url(forResource: "quadrants-16x8", withExtension: "webp", subdirectory: "Fixtures") else {
        throw CocoaError(.fileNoSuchFile)
    }
    return url
}
