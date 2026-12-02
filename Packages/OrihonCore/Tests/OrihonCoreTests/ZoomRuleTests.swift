import CoreGraphics
import Testing
@testable import OrihonCore

@Suite("Zoom rule: scales")
struct ZoomScaleTests {
    @Test("Zoom runs from fit to 4x, and a double tap goes to 2.5x")
    func limits() {
        #expect(ZoomRule.fitScale == 1)
        #expect(ZoomRule.maximumScale == 4)
        #expect(ZoomRule.doubleTapScale == 2.5)
    }

    @Test("Fit and scales within a hair of it are not zoomed")
    func fitIsNotZoomed() {
        #expect(!ZoomRule.isZoomed(scale: 1))
        #expect(!ZoomRule.isZoomed(scale: 1.005))
        #expect(!ZoomRule.isZoomed(scale: 0.8))
        #expect(ZoomRule.isZoomed(scale: 1.02))
        #expect(ZoomRule.isZoomed(scale: 4))
    }

    @Test("A zoom ending below fit, or barely above it, settles at fit")
    func smallZoomsSettleAtFit() {
        for scale in [0.5, 0.99, 1, 1.05, 1.099] as [CGFloat] {
            #expect(ZoomRule.settledScale(afterZoomEndingAt: scale) == 1)
        }
    }

    @Test("A zoom ending from 1.1x up stays where it ended, at most 4x")
    func largerZoomsStay() {
        #expect(ZoomRule.settledScale(afterZoomEndingAt: 1.1) == 1.1)
        #expect(ZoomRule.settledScale(afterZoomEndingAt: 2.5) == 2.5)
        #expect(ZoomRule.settledScale(afterZoomEndingAt: 4) == 4)
        #expect(ZoomRule.settledScale(afterZoomEndingAt: 4.6) == 4)
    }

    @Test("Every settled scale counts as fit or zoomed, never in between")
    func settledScalesAreUnambiguous() {
        for scale in stride(from: 0.5, through: 5, by: 0.01) as StrideThrough<CGFloat> {
            let settled = ZoomRule.settledScale(afterZoomEndingAt: scale)
            #expect(settled == 1 || ZoomRule.isZoomed(scale: settled))
        }
    }
}

@Suite("Zoom rule: double tap")
struct ZoomDoubleTapTests {
    private let innerScreen = CGSize(width: 951, height: 669)

    @Test("Only the middle zone, where a tap toggles the controls, zooms on a double tap")
    func middleZoneZooms() {
        for x in [0.3, 0.4, 0.5, 0.6, 0.7] as [CGFloat] {
            #expect(ZoomRule.doubleTapZooms(atFraction: x))
        }
        for x in [0, 0.1, 0.299, 0.701, 0.9, 1] as [CGFloat] {
            #expect(!ZoomRule.doubleTapZooms(atFraction: x))
        }
    }

    @Test("The zoom zone is exactly where a single tap does not turn, in both directions", arguments: ReadingDirection.allCases)
    func zoneMatchesTapRule(direction: ReadingDirection) {
        for x in stride(from: 0, through: 1, by: 0.001) as StrideThrough<CGFloat> {
            let togglesControls = PageTurnRule.tapAction(atFraction: x, direction: direction) == .toggleControls
            #expect(ZoomRule.doubleTapZooms(atFraction: x) == togglesControls)
        }
    }

    @Test("At fit, a double tap zooms to 2.5x centred on the tapped point")
    func zoomsCentredOnPoint() {
        let action = ZoomRule.doubleTapAction(at: CGPoint(x: 475, y: 300), fitSize: innerScreen, currentScale: 1)
        let size = CGSize(width: 951 / 2.5, height: 669 / 2.5)
        #expect(action == .zoom(to: CGRect(x: 475 - size.width / 2, y: 300 - size.height / 2, width: size.width, height: size.height)))
        guard case .zoom(let rect) = action else { return }
        // The rect has the reader's shape, so filling the reader with it is exactly 2.5x.
        #expect(abs(innerScreen.width / rect.width - 2.5) < 1e-9)
        #expect(abs(innerScreen.height / rect.height - 2.5) < 1e-9)
    }

    @Test("Near an edge the zoomed view moves only as far as needed to stay on the pages")
    func staysInsidePages() {
        let size = CGSize(width: 951 / 2.5, height: 669 / 2.5)
        let corners: [(CGPoint, CGPoint)] = [
            (CGPoint(x: 300, y: 5), CGPoint(x: 300 - size.width / 2, y: 0)),
            (CGPoint(x: 640, y: 660), CGPoint(x: 640 - size.width / 2, y: 669 - size.height)),
            (CGPoint(x: 10, y: 334.5), CGPoint(x: 0, y: 334.5 - size.height / 2)),
            (CGPoint(x: 951, y: 669), CGPoint(x: 951 - size.width, y: 669 - size.height)),
        ]
        for (point, origin) in corners {
            let action = ZoomRule.doubleTapAction(at: point, fitSize: innerScreen, currentScale: 1)
            #expect(action == .zoom(to: CGRect(origin: origin, size: size)))
        }
    }

    @Test("Zoomed in, a double tap returns to fit wherever it lands")
    func zoomedReturnsToFit() {
        for scale in [1.1, 2.5, 4] as [CGFloat] {
            #expect(ZoomRule.doubleTapAction(at: CGPoint(x: 400, y: 300), fitSize: innerScreen, currentScale: scale) == .fit)
        }
    }
}

@Suite("Zoom rule: zoomed decode size")
struct ZoomedDecodeSizeTests {
    /// What a page fills at fit on the iPhone Duo's open screen, one half of a spread,
    /// at 3 pixels a point: about 1405 x 2007 pixels.
    private let fitSide = 2007

    private func side(_ width: CGFloat, _ height: CGFloat, _ crop: PageCrop = .full, fit: Int? = nil) -> Int? {
        ZoomRule.zoomedDecodeLongestSide(
            pagePixelSize: CGSize(width: width, height: height), crop: crop, fitLongestSide: fit ?? fitSide)
    }

    /// The whole page buffer a decode at `side` holds, as `PageImageDecoder` scales it.
    private func bufferPixels(_ width: CGFloat, _ height: CGFloat, _ crop: PageCrop, side: Int) -> Double {
        let partWidth = crop == .full ? Double(width) : (Double(width) / 2).rounded(.up)
        let fraction = Double(side) / max(partWidth, Double(height))
        return Double(width) * fraction * Double(height) * fraction
    }

    @Test("A page no larger than fit shows it gets no larger decode")
    func smallPageNeedsNone() {
        // The sample library's pages: the fit decode already holds every pixel.
        #expect(side(900, 1280) == nil)
        #expect(side(1405, 2007) == nil)
    }

    @Test("A page a little larger than fit is decoded whole, never upscaled")
    func moderatePageAtFileSize() {
        #expect(side(1600, 2300) == 2300)
        #expect(side(2400, 3410) == 3410)
        // Just over the fit decode is still worth a larger one.
        #expect(side(1408, 2008) == 2008)
    }

    @Test("A page over the limit is decoded to hold at most 12 megapixels")
    func largePageCapped() throws {
        let capped = try #require(side(4000, 5680))
        #expect(capped < 5680)
        #expect(bufferPixels(4000, 5680, .full, side: capped) <= Double(ZoomRule.zoomedDecodePixelLimit))
        // As large as the limit allows: one pixel more would pass it.
        #expect(bufferPixels(4000, 5680, .full, side: capped + 1) > Double(ZoomRule.zoomedDecodePixelLimit))
    }

    @Test("A half of a wide page counts the whole page's buffer, which it shares")
    func halfCountsWholeBuffer() throws {
        for crop in [PageCrop.leftHalf, .rightHalf] {
            let capped = try #require(side(6000, 4260, crop))
            #expect(capped < 4260)
            #expect(bufferPixels(6000, 4260, crop, side: capped) <= Double(ZoomRule.zoomedDecodePixelLimit))
        }
        // A wide page within the limit: each half at the file's size, or none when the
        // fit decode already holds the whole half.
        #expect(side(3600, 2560, .rightHalf) == 2560)
        #expect(side(2400, 1700, .leftHalf) == nil)
    }

    @Test("Never more than 4x the fit decode, which is all the largest zoom shows")
    func boundedByMaximumZoom() {
        #expect(side(3000, 4000, fit: 500) == 2000)
        #expect(side(3000, 4000, fit: 999) == 3996)
    }

    @Test("Decoded at that size, a page over the limit holds at most 12 megapixels, its half too")
    func decoderStaysWithinLimit() throws {
        // 4200 x 3000 is 12.6 megapixels: wide, so the open phone shows it as two halves.
        let source = imageSource(encode(makeQuadrantImage(width: 4200, height: 3000), as: .png))
        let pageSize = CGSize(width: 4200, height: 3000)

        let fullSide = try #require(ZoomRule.zoomedDecodeLongestSide(pagePixelSize: pageSize, crop: .full, fitLongestSide: fitSide))
        let full = try #require(PageImageDecoder.decode(source, crop: .full, maxPixelDimension: fullSide))
        #expect(full.width * full.height <= ZoomRule.zoomedDecodePixelLimit)
        #expect(full.width < 4200)

        let halfSide = try #require(ZoomRule.zoomedDecodeLongestSide(pagePixelSize: pageSize, crop: .rightHalf, fitLongestSide: fitSide))
        let half = try #require(PageImageDecoder.decode(source, crop: .rightHalf, maxPixelDimension: halfSide))
        // The half's buffer is the whole decoded page, at most twice the half's width.
        #expect(2 * half.width * half.height <= ZoomRule.zoomedDecodePixelLimit)
        #expect(quadrants(of: half) == Quadrants(topLeft: .green, topRight: .green, bottomLeft: .white, bottomRight: .white))
    }

    @Test("Nothing for an empty page or an empty slot")
    func degenerateInputs() {
        #expect(side(0, 1000) == nil)
        #expect(side(1000, 0) == nil)
        #expect(side(1000, 1000, fit: 0) == nil)
    }
}
