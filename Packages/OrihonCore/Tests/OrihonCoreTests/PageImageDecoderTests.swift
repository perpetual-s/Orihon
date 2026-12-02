import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import OrihonCore

@Suite("Page image decoder")
struct PageImageDecoderTests {
    // Orientation 6 means the stored image is shown turned a quarter clockwise, so the
    // stored quadrants red, green / blue, white display as blue, red / white, green.
    private let rotatedClockwise = Quadrants(topLeft: .blue, topRight: .red, bottomLeft: .white, bottomRight: .green)

    @Test("Pixel size is read from the header")
    func pixelSize() {
        let source = imageSource(encode(makeQuadrantImage(width: 300, height: 200), as: .png))
        #expect(PageImageDecoder.pixelSize(of: source) == CGSize(width: 300, height: 200))
    }

    @Test("Pixel size is the displayed size after EXIF orientation")
    func pixelSizeHonorsOrientation() {
        let image = makeQuadrantImage(width: 40, height: 20)
        let quarterTurn = imageSource(encode(image, as: .jpeg, orientation: 6))
        let halfTurn = imageSource(encode(image, as: .jpeg, orientation: 3))
        #expect(PageImageDecoder.pixelSize(of: quarterTurn) == CGSize(width: 20, height: 40))
        #expect(PageImageDecoder.pixelSize(of: halfTurn) == CGSize(width: 40, height: 20))
    }

    @Test("Data that is not an image has no size and does not decode")
    func unreadableData() throws {
        let source = try #require(CGImageSourceCreateWithData(Data("not an image".utf8) as CFData, nil))
        #expect(PageImageDecoder.pixelSize(of: source) == nil)
        #expect(PageImageDecoder.decode(source, crop: .full, maxPixelDimension: 100) == nil)
    }

    @Test("A full page is downsampled so its longest side is the bound")
    func fullPageBound() throws {
        let wide = imageSource(encode(makeQuadrantImage(width: 1000, height: 600), as: .png))
        let wideImage = try #require(PageImageDecoder.decode(wide, crop: .full, maxPixelDimension: 250))
        #expect((wideImage.width, wideImage.height) == (250, 150))
        #expect(quadrants(of: wideImage) == Quadrants())

        let tall = imageSource(encode(makeQuadrantImage(width: 600, height: 1000), as: .jpeg))
        let tallImage = try #require(PageImageDecoder.decode(tall, crop: .full, maxPixelDimension: 250))
        #expect((tallImage.width, tallImage.height) == (150, 250))
    }

    @Test("A page smaller than the bound is not upscaled")
    func neverUpscales() throws {
        let source = imageSource(encode(makeQuadrantImage(width: 100, height: 50), as: .png))
        let full = try #require(PageImageDecoder.decode(source, crop: .full, maxPixelDimension: 1_000))
        #expect((full.width, full.height) == (100, 50))
        let half = try #require(PageImageDecoder.decode(source, crop: .rightHalf, maxPixelDimension: 1_000))
        #expect((half.width, half.height) == (50, 50))
    }

    @Test("Half crops show the left and right halves of the page")
    func halfCrops() throws {
        let source = imageSource(encode(makeQuadrantImage(width: 200, height: 100), as: .png))
        let left = try #require(PageImageDecoder.decode(source, crop: .leftHalf, maxPixelDimension: 1_000))
        let right = try #require(PageImageDecoder.decode(source, crop: .rightHalf, maxPixelDimension: 1_000))
        #expect((left.width, left.height) == (100, 100))
        #expect((right.width, right.height) == (100, 100))
        #expect(halves(of: left).map { [$0.top, $0.bottom] } == [.red, .blue])
        #expect(halves(of: right).map { [$0.top, $0.bottom] } == [.green, .white])
    }

    @Test("The halves of an odd-width page cover every column once")
    func oddWidthHalves() throws {
        let source = imageSource(encode(makeQuadrantImage(width: 201, height: 100), as: .png))
        let left = try #require(PageImageDecoder.decode(source, crop: .leftHalf, maxPixelDimension: 1_000))
        let right = try #require(PageImageDecoder.decode(source, crop: .rightHalf, maxPixelDimension: 1_000))
        #expect(left.width == 100)
        #expect(right.width == 101)
    }

    @Test(
        "The bound applies to the half, so the page is decoded up to twice as wide",
        arguments: [(1000, 600, 250), (1000, 200, 250), (3000, 2000, 1000), (1001, 333, 77), (5000, 1000, 400)]
    )
    func halfCropBound(width: Int, height: Int, bound: Int) throws {
        let source = imageSource(encode(makeQuadrantImage(width: width, height: height), as: .png))
        for crop in [PageCrop.leftHalf, .rightHalf] {
            let image = try #require(PageImageDecoder.decode(source, crop: crop, maxPixelDimension: bound))
            let longestSide = max(image.width, image.height)
            // At most the bound, and no more than a rounding pixel or two below it.
            #expect(longestSide <= bound && longestSide >= bound - 2, "\(crop): \(image.width) x \(image.height)")
        }
    }

    @Test("A non-positive bound decodes nothing")
    func nonPositiveBound() {
        let source = imageSource(encode(makeQuadrantImage(width: 100, height: 50), as: .png))
        #expect(PageImageDecoder.decode(source, crop: .full, maxPixelDimension: 0) == nil)
        #expect(PageImageDecoder.decode(source, crop: .leftHalf, maxPixelDimension: -5) == nil)
    }

    @Test("EXIF orientation is applied before downsampling and cropping")
    func exifOrientation() throws {
        // Stored 80 x 40, displayed 40 x 80.
        let tall = imageSource(encode(makeQuadrantImage(width: 80, height: 40), as: .jpeg, orientation: 6))
        let tallImage = try #require(PageImageDecoder.decode(tall, crop: .full, maxPixelDimension: 1_000))
        #expect((tallImage.width, tallImage.height) == (40, 80))
        #expect(quadrants(of: tallImage) == rotatedClockwise)

        // Stored 40 x 80, displayed 80 x 40: wide, and its halves are the displayed halves.
        let wide = imageSource(encode(makeQuadrantImage(width: 40, height: 80), as: .jpeg, orientation: 6))
        #expect(PageImageDecoder.pixelSize(of: wide) == CGSize(width: 80, height: 40))
        let left = try #require(PageImageDecoder.decode(wide, crop: .leftHalf, maxPixelDimension: 20))
        let right = try #require(PageImageDecoder.decode(wide, crop: .rightHalf, maxPixelDimension: 20))
        #expect((left.width, left.height) == (20, 20))
        #expect(halves(of: left).map { [$0.top, $0.bottom] } == [.blue, .white])
        #expect(halves(of: right).map { [$0.top, $0.bottom] } == [.red, .green])
    }

    @Test("WebP pages decode")
    func webP() throws {
        let source = try #require(CGImageSourceCreateWithURL(try webPFixtureURL() as CFURL, nil))
        #expect(PageImageDecoder.pixelSize(of: source) == CGSize(width: 16, height: 8))
        let full = try #require(PageImageDecoder.decode(source, crop: .full, maxPixelDimension: 100))
        #expect((full.width, full.height) == (16, 8))
        #expect(quadrants(of: full) == Quadrants())
        let right = try #require(PageImageDecoder.decode(source, crop: .rightHalf, maxPixelDimension: 100))
        #expect((right.width, right.height) == (8, 8))
        #expect(halves(of: right).map { [$0.top, $0.bottom] } == [.green, .white])
    }
}
