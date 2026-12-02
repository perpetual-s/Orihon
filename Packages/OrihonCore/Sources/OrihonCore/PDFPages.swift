import CoreGraphics
import Foundation
import ImageIO
#if os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
import os
#endif

/// A PDF's pages as page images, one JPEG a page, for importing the PDF as a folder (see the
/// design, "Importing comic files"). CoreGraphics reads the PDF and ImageIO writes the images,
/// so nothing beyond the system is needed.
///
/// A page that is one JPEG image filling the page, and nothing else that shows, is written as
/// that image's own bytes, so a scanned volume comes out as it went in, with no loss and no time
/// spent decoding and encoding. Every other page is drawn: at the pixel density of the image
/// covering the most of it, so a scan's pixels map one to one, but never with more pixels than
/// all its images hold together and never under 300 dots per inch, so a small picture cannot
/// blow a page up and vector art comes out sharp; on white, as paper; and saved as a JPEG at
/// quality 0.92. Pages are made one at a time, and each page's memory is let go before the next.
///
/// Each page, and each opening of the document, is done on a thread of its own while the caller
/// waits, watching for its task's cancellation (`PageWork`). CoreGraphics' drawing cannot be
/// stopped once begun, and a few kilobytes of forms that each draw the next many times over make
/// a page it would draw for hours: no count of such work done beforehand was complete (an
/// independent review got past each attempt), and a budget would refuse a slow page that is
/// real. So instead nothing about a page can keep an import from being cancelled. A cancelled
/// page's thread is left to finish on its own, holding that one page's memory and a core
/// meanwhile; it only ever makes bytes in memory, which the caller writes, so it writes nothing.
/// While one such thread is still running, no further PDF is started (`PageWorkers`), so at most
/// one runs on. What remains: a file built to hang CoreGraphics costs one core and that page's
/// memory until the app is closed.
///
/// The document is only read. CoreGraphics opens it as a file, reading the parts a page needs.
final class PDFPages {
    /// How a page came out.
    enum Route: Equatable, Sendable {
        /// The page's own JPEG, byte for byte.
        case passedThrough
        /// Drawn and encoded, at this size in pixels.
        case drawn(width: Int, height: Int)
    }

    /// The density a page is drawn at when it has no image, and the least any page is drawn at:
    /// 300 dots per inch, in pixels per point.
    static let densityWithoutImages: CGFloat = 300.0 / 72.0
    /// The JPEG quality a drawn page is saved at.
    static let drawnQuality: CGFloat = 0.92
    /// How far an image may fall short of the page, or reach past it, on each side, and how far
    /// its shape may differ from the page's, for its bytes to stand for the page: about 1%, so a
    /// scan placed by a producer that rounds to whole points still counts.
    static let coverTolerance: CGFloat = 0.01
    /// The longest side a JPEG can have, in pixels: the format stores it in 16 bits.
    static let jpegSideLimit = 65_535

    private let url: URL
    private let workers: PageWorkers
    /// The document pages are read from, `nil` when the next page opens it afresh. CoreGraphics
    /// keeps what it has read of a document while it is open, the image data of every page it
    /// draws included: over 300 drawn pages of 3 MB scans, one document held open grew the
    /// footprint by 4.4 MB a page, to 1.4 GB (measured on a Mac, 2026-11-28), where the phone
    /// would have ended the app. So it is let go after each drawn page. Pages passed through keep
    /// it, since opening reads the cross-reference table, which for a file whose table is damaged
    /// means reading the whole file again.
    private(set) var document: CGPDFDocument?

    /// The number of pages.
    let count: Int

    /// Opens the PDF at `url`. Throws `ComicFileImporter.Failure.previousPDFStillStopping`, without
    /// opening it, while a page of a PDF whose import was cancelled is still being made.
    init(url: URL, workers: PageWorkers = .shared) throws {
        guard !workers.isStopping else { throw ComicFileImporter.Failure.previousPDFStillStopping }
        // Not even an opening is started for a task already cancelled: it would be left running,
        // and keep the next PDF waiting until it ended.
        try Task.checkCancellation()
        self.url = url
        self.workers = workers
        let document = try PageWork.run(workers: workers) { try Self.open(url) }
        self.document = document
        count = document.numberOfPages
    }

    /// The document at `url`. One that needs a password is tried with the empty one, which opens
    /// the many that are encrypted only to restrict printing or copying.
    private static func open(_ url: URL) throws -> CGPDFDocument {
        guard let document = CGPDFDocument(url as CFURL) else { throw ComicFileImporter.Failure.damaged }
        if document.isEncrypted, !document.isUnlocked, !document.unlockWithPassword("") {
            throw ComicFileImporter.Failure.passwordProtected
        }
        return document
    }

    /// The JPEG for page `number`, counted from 1, and how it was made. Throws
    /// `ComicFileImporter.Failure.damaged` for a page that cannot be read, and
    /// `CancellationError` as soon as the calling task is cancelled, whatever the page is doing.
    func page(_ number: Int) throws -> (jpeg: Data, route: Route) {
        try Task.checkCancellation()
        let (made, used) = try PageWork.run(workers: workers) { [document, url] in
            let used = try document ?? Self.open(url)
            return (try Self.make(number, of: used), used)
        }
        if case .drawn = made.route { document = nil } else { document = used }
        return made
    }

    /// Makes page `number` of `document`, on the calling thread.
    static func make(_ number: Int, of document: CGPDFDocument) throws -> (jpeg: Data, route: Route) {
        try withExtendedLifetime(document) {
            // Whatever drawing or decoding the page made autoreleased objects of goes with them.
            try autoreleasepool {
                guard let page = document.page(at: number) else { throw ComicFileImporter.Failure.damaged }
                let cropBox = page.getBoxRect(.cropBox).standardized
                guard !cropBox.isNull, !cropBox.isInfinite, cropBox.width >= 1, cropBox.height >= 1,
                      cropBox.width.isFinite, cropBox.height.isFinite else { throw ComicFileImporter.Failure.damaged }
                let rotation = rotation(of: page)
                let content = PDFPageContent(of: page, cropBox: cropBox)
                if rotation == 0, let jpeg = ownJPEG(of: content, cropBox: cropBox) {
                    return (jpeg, .passedThrough)
                }
                return try drawn(page, cropBox: cropBox, rotation: rotation, density: density(of: content, cropBox: cropBox))
            }
        }
    }

    /// The page's `/Rotate`, the clockwise quarter turns it is shown with, as 0, 90, 180 or 270.
    static func rotation(of page: CGPDFPage) -> Int {
        let degrees = ((Int(page.rotationAngle) % 360) + 360) % 360
        return (degrees + 45) / 90 % 4 * 90
    }

    // MARK: The page's own JPEG

    /// The bytes of the one image the page shows, when they are a JPEG that shows as the page
    /// does: the page draws that image and nothing else that shows, upright and unflipped,
    /// covering the crop box within `coverTolerance` with the crop box's shape, with no mask, no
    /// transparency, no optional content and no colour remapping; and ImageIO reads the bytes as
    /// one whole JPEG of that size, with as many colour components as the page's colour space,
    /// no orientation of its own, and no colour profile that would show it otherwise than the
    /// page does. Anything else is drawn, so a CMYK scan or one tagged oddly comes out as the
    /// page shows it.
    static func ownJPEG(of content: PDFPageContent, cropBox: CGRect) -> Data? {
        guard !content.paintsOtherThanImages, !content.usesTransparency, !content.drawsOptionalContent, content.images.count == 1,
              let image = content.images.first, image.isTopLevel, !image.isClipped else { return nil }
        let transform = image.transform
        guard transform.b == 0, transform.c == 0, transform.a > 0, transform.d > 0 else { return nil }
        let bounds = image.bounds
        let slackX = cropBox.width * coverTolerance, slackY = cropBox.height * coverTolerance
        guard abs(bounds.minX - cropBox.minX) <= slackX, abs(bounds.maxX - cropBox.maxX) <= slackX,
              abs(bounds.minY - cropBox.minY) <= slackY, abs(bounds.maxY - cropBox.maxY) <= slackY else { return nil }
        let pixelShape = CGFloat(image.pixelWidth) / CGFloat(image.pixelHeight)
        guard abs(pixelShape / (cropBox.width / cropBox.height) - 1) <= coverTolerance,
              let dictionary = CGPDFStreamGetDictionary(image.stream), let space = plainColorSpace(of: dictionary) else { return nil }
        var format = CGPDFDataFormat.raw
        guard let data = CGPDFStreamCopyData(image.stream, &format) as Data?, format == .jpegEncoded,
              isWholeJPEG(data, width: image.pixelWidth, height: image.pixelHeight, in: space) else { return nil }
        return data
    }

    /// The colour space a page draws an image's samples in, as far as passing its JPEG through
    /// goes.
    enum SampleSpace: Equatable {
        /// `DeviceGray` or `CalGray`, which CoreGraphics draws as grey of gamma 2.2.
        case gray
        /// `DeviceRGB` or `CalRGB`, which CoreGraphics draws as sRGB.
        case rgb
        /// An ICC profile of one or three components, its bytes.
        case profile(components: Int, data: Data)
    }

    /// The space an image dictionary's samples are drawn in, when they are drawn as they are: no
    /// soft mask or colour-key mask, the default decode ranges, eight bits a sample, no JPEG
    /// colour transform switched off, in grey or RGB. `nil` otherwise. (An image that is optional
    /// content is `PDFPageContent`'s to see.)
    static func plainColorSpace(of dictionary: CGPDFDictionaryRef) -> SampleSpace? {
        var object: CGPDFObjectRef?
        for key in ["SMask", "Mask"] where CGPDFDictionaryGetObject(dictionary, key, &object) {
            return nil
        }
        var bits: CGPDFInteger = 8
        if CGPDFDictionaryGetInteger(dictionary, "BitsPerComponent", &bits), bits != 8 { return nil }
        var decode: CGPDFArrayRef?
        if CGPDFDictionaryGetArray(dictionary, "Decode", &decode), let decode {
            for index in 0..<CGPDFArrayGetCount(decode) {
                var value: CGPDFReal = 0
                guard CGPDFArrayGetNumber(decode, index, &value), value == (index % 2 == 0 ? 0 : 1) else { return nil }
            }
        }
        // Decode parameters as one dictionary, or one for each filter in a chain.
        var parameters: [CGPDFDictionaryRef] = []
        var single: CGPDFDictionaryRef?
        var chain: CGPDFArrayRef?
        if CGPDFDictionaryGetDictionary(dictionary, "DecodeParms", &single), let single {
            parameters.append(single)
        } else if CGPDFDictionaryGetArray(dictionary, "DecodeParms", &chain), let chain {
            for index in 0..<CGPDFArrayGetCount(chain) {
                var element: CGPDFDictionaryRef?
                if CGPDFArrayGetDictionary(chain, index, &element), let element { parameters.append(element) }
            }
        }
        for parameter in parameters {
            var colorTransform: CGPDFInteger = 1
            if CGPDFDictionaryGetInteger(parameter, "ColorTransform", &colorTransform), colorTransform != 1 { return nil }
        }
        return sampleSpace(of: dictionary)
    }

    private static func sampleSpace(of dictionary: CGPDFDictionaryRef) -> SampleSpace? {
        var name: UnsafePointer<CChar>?
        if CGPDFDictionaryGetName(dictionary, "ColorSpace", &name), let name {
            switch String(cString: name) {
            case "DeviceRGB": return .rgb
            case "DeviceGray": return .gray
            default: return nil
            }
        }
        var array: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dictionary, "ColorSpace", &array), let array,
              CGPDFArrayGetCount(array) == 2, CGPDFArrayGetName(array, 0, &name), let name else { return nil }
        switch String(cString: name) {
        case "CalRGB": return .rgb
        case "CalGray": return .gray
        case "ICCBased":
            var profile: CGPDFStreamRef?
            var components: CGPDFInteger = 0
            var format = CGPDFDataFormat.raw
            guard CGPDFArrayGetStream(array, 1, &profile), let profile, let profileDictionary = CGPDFStreamGetDictionary(profile),
                  CGPDFDictionaryGetInteger(profileDictionary, "N", &components), components == 1 || components == 3,
                  let data = CGPDFStreamCopyData(profile, &format) as Data?, format == .raw else { return nil }
            return .profile(components: components, data: data)
        default:
            return nil
        }
    }

    /// Whether ImageIO reads `data` as one complete JPEG of `width` x `height` pixels that shows
    /// as a page drawing it in `space` does: as many components (grey for one, RGB for three),
    /// no orientation that would turn it, a colour profile that is the page's own or none (or,
    /// for grey and RGB, the one CoreGraphics draws those spaces in), and data that decodes.
    static func isWholeJPEG(_ data: Data, width: Int, height: Int, in space: SampleSpace) -> Bool {
        guard data.count > 4, data.prefix(2) == Data([0xFF, 0xD8]),
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetType(source) as String? == "public.jpeg", CGImageSourceGetCount(source) == 1,
              CGImageSourceGetStatus(source) == .statusComplete,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              properties[kCGImagePropertyPixelWidth] as? Int == width, properties[kCGImagePropertyPixelHeight] as? Int == height,
              let model = properties[kCGImagePropertyColorModel] as? String,
              (properties[kCGImagePropertyOrientation] as? Int ?? 1) == 1 else { return false }
        let isGray = model == (kCGImagePropertyColorModelGray as String), isRGB = model == (kCGImagePropertyColorModelRGB as String)
        let isTagged = properties[kCGImagePropertyProfileName] != nil
        // The space ImageIO shows the image in, which a profile in the JPEG sets: made, not
        // decoded.
        let shownSpace = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)?.colorSpace
        func shows(as page: CGColorSpace?) -> Bool {
            guard let shownSpace, let page else { return false }
            return showsTheSame(shownSpace, as: page)
        }
        let matches = switch space {
        case .gray: isGray && (!isTagged || shows(as: CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)))
        case .rgb: isRGB && (!isTagged || shows(as: CGColorSpace(name: CGColorSpace.sRGB)))
        case .profile(let components, let profile):
            (components == 1 ? isGray : isRGB) && shows(as: CGColorSpace(iccData: profile as CFData))
        }
        guard matches else { return false }
        // A small decode, which a JPEG's own scaling makes cheap, to see that the data decodes.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 64,
            kCGImageSourceShouldCache: false,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) != nil
    }

    /// Whether colours in `space` come out as in `page`, within one level in 255: the same
    /// space by name, or a profile written otherwise for the same colours (the sRGB profile in
    /// most Photoshop, Windows and camera JPEGs is not Apple's, byte for byte). Measured by
    /// drawing a grid of colours made in `space` into a bitmap in `page`'s space.
    static func showsTheSame(_ space: CGColorSpace, as page: CGColorSpace) -> Bool {
        if let name = space.name, name == page.name { return true }
        let components = space.numberOfComponents
        guard components == page.numberOfComponents, components == 1 || components == 3 else { return false }
        let levels: [UInt8] = [0, 16, 48, 80, 112, 144, 176, 208, 240, 255]
        var samples: [UInt8] = []
        if components == 1 {
            samples = levels
        } else {
            for red in levels { for green in levels { for blue in levels { samples += [red, green, blue] } } }
        }
        let count = samples.count / components
        let bytesPerPixel = components == 1 ? 1 : 4
        guard let provider = CGDataProvider(data: Data(samples) as CFData),
              let image = CGImage(
                width: count, height: 1, bitsPerComponent: 8, bitsPerPixel: 8 * components, bytesPerRow: components * count,
                space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider,
                decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let context = CGContext(
                data: nil, width: count, height: 1, bitsPerComponent: 8, bytesPerRow: bytesPerPixel * count, space: page,
                bitmapInfo: components == 1 ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return false }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: count, height: 1))
        guard let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        for pixel in 0..<count {
            for component in 0..<components {
                let drawn = Int(pixels[pixel * bytesPerPixel + component]), made = Int(samples[pixel * components + component])
                if abs(drawn - made) > 1 { return false }
            }
        }
        return true
    }

    // MARK: Drawing

    /// Pixels per point to draw a page at. A page that is mostly one image, which covers at
    /// least half the crop box, is drawn at that image's density, so a scan keeps every pixel it
    /// has, no more and no fewer. Any other page is drawn at 300 dots per inch, the density
    /// without images, so its vector content is sharp, or finer for an image on it of finer
    /// density, but never with more pixels than all its images hold together: a photograph of
    /// 4,000 pixels placed an inch wide would otherwise make an A4 page 33,000 pixels across.
    static func density(of content: PDFPageContent, cropBox: CGRect) -> CGFloat {
        func coveredArea(_ image: PDFPageContent.PlacedImage) -> CGFloat {
            let covered = image.bounds.intersection(cropBox)
            return covered.isNull ? 0 : covered.width * covered.height
        }
        let pageArea = cropBox.width * cropBox.height
        guard let largest = content.images.max(by: { coveredArea($0) < coveredArea($1) }), coveredArea(largest) > 0,
              largest.density.isFinite, largest.density > 0 else { return densityWithoutImages }
        if coveredArea(largest) >= pageArea / 2 { return largest.density }
        let pixels = content.images.reduce(0.0) { $0 + Double($1.pixelWidth) * Double($1.pixelHeight) }
        let held = CGFloat((pixels / Double(pageArea)).squareRoot())
        return max(densityWithoutImages, min(largest.density, held))
    }

    /// Draws the page's crop box, turned by its rotation, at `density`, on white.
    static func drawn(_ page: CGPDFPage, cropBox: CGRect, rotation: Int, density: CGFloat) throws -> (jpeg: Data, route: Route) {
        let turned = rotation % 180 != 0
        let shownWidth = turned ? cropBox.height : cropBox.width, shownHeight = turned ? cropBox.width : cropBox.height
        let (width, height) = try pixelSize(width: shownWidth * density, height: shownHeight * density)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw POSIXError(.ENOMEM) }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        context.concatenate(drawingTransform(cropBox: cropBox, rotation: rotation, width: width, height: height))
        context.clip(to: cropBox)
        context.drawPDFPage(page)
        guard let image = context.makeImage(), let jpeg = encodeJPEG(image) else { throw POSIXError(.ENOMEM) }
        return (jpeg, .drawn(width: width, height: height))
    }

    /// The transform from the page's default user space onto a bitmap of `width` x `height`
    /// pixels: the crop box's corner to the origin, the page's clockwise turn, and the scale that
    /// fills the bitmap. (`CGPDFPage.getDrawingTransform` would do the first two, but it never
    /// scales a page up, and a page drawn at a scan's density is nearly always larger than its
    /// size in points.)
    static func drawingTransform(cropBox: CGRect, rotation: Int, width: Int, height: Int) -> CGAffineTransform {
        let w = cropBox.width, h = cropBox.height
        // (u, v), a point measured from the crop box's corner, as it lies once turned.
        let turn: CGAffineTransform = switch rotation {
        case 90: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: w)
        case 180: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: w, ty: h)
        case 270: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: h, ty: 0)
        default: .identity
        }
        let turned = rotation % 180 != 0
        let scale = CGAffineTransform(scaleX: CGFloat(width) / (turned ? h : w), y: CGFloat(height) / (turned ? w : h))
        return CGAffineTransform(translationX: -cropBox.minX, y: -cropBox.minY).concatenating(turn).concatenating(scale)
    }

    /// Whole pixels for a page drawn `width` x `height`, at least one each way, made smaller to
    /// fit what can really be made: no side over `jpegSideLimit`, which a JPEG cannot store, and
    /// a bitmap of no more than a quarter of the memory the app can still use, since drawing it
    /// holds the bitmap, the images decoded on the way (for a scan, about as large) and the JPEG
    /// being written, about three times the bitmap in all (measured). Only a page far larger
    /// than any printed one comes near either.
    static func pixelSize(width: CGFloat, height: CGFloat) throws -> (Int, Int) {
        guard width.isFinite, height.isFinite, width > 0, height > 0 else { throw ComicFileImporter.Failure.damaged }
        let budget = Double(availableMemory()) / 4
        let bytes = Double(width) * Double(height) * 4
        let side = Double(jpegSideLimit)
        let fit = min(1, (budget / bytes).squareRoot(), side / Double(width), side / Double(height))
        let fittedWidth = min(side, (Double(width) * fit).rounded()), fittedHeight = min(side, (Double(height) * fit).rounded())
        return (max(1, Int(fittedWidth)), max(1, Int(fittedHeight)))
    }

    /// The memory the app can still allocate: what the system says it may on iOS, where an app
    /// that takes more is ended; the Mac's memory on a Mac, where the tests run.
    static func availableMemory() -> UInt64 {
        #if os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
        let available = UInt64(os_proc_available_memory())
        // Zero means the system does not say, as in a process it does not limit.
        return available > 0 ? available : ProcessInfo.processInfo.physicalMemory
        #else
        return ProcessInfo.processInfo.physicalMemory
        #endif
    }

    static func encodeJPEG(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: drawnQuality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}

/// The page workers (`PageWork`) whose import stopped waiting for them, and which are still
/// running. Process-wide by default (`shared`): such a thread runs on whatever started it, and a
/// PDF import is not started while one does, so at most one is ever left running as long as one
/// import runs at a time, which the app sees to (an import is its one long operation). Whether
/// one is still stopping is looked at when a PDF is opened, not reserved: two imports started
/// together and both cancelled in the middle of a page that never ends would each leave one.
/// The state is guarded by a lock, and the transitions of a worker (running, given up on,
/// finished) are made under it, so a worker that finishes just as it is given up on is counted
/// once or not at all.
final class PageWorkers: @unchecked Sendable {
    /// The workers of every import that does not bring its own.
    static let shared = PageWorkers()

    private let lock = NSLock()
    private var abandoned = 0

    init() {}

    /// Whether a worker given up on is still running.
    var isStopping: Bool {
        lock.withLock { abandoned > 0 }
    }

    /// Marks `job` given up on, if it is still running; whether it was.
    func abandon(_ job: PageWorkState) -> Bool {
        lock.withLock {
            guard job.phase == .running else { return false }
            job.phase = .abandoned
            abandoned += 1
            return true
        }
    }

    /// Marks `job` finished, no longer counted if it had been given up on.
    func finish(_ job: PageWorkState) {
        lock.withLock {
            if job.phase == .abandoned { abandoned -= 1 }
            job.phase = .finished
        }
    }
}

/// Where a worker is, changed only under its `PageWorkers`' lock.
class PageWorkState: @unchecked Sendable {
    enum Phase { case running, abandoned, finished }
    var phase = Phase.running
}

/// One piece of a PDF's work (opening it, or making a page), done on a thread of its own while
/// the caller waits and watches for its task's cancellation (see `PDFPages`). The work makes
/// values in memory only; the caller does all writing.
///
/// Unchecked Sendable: the work's inputs and its result are touched by one thread at a time. The
/// worker runs the work and stores the result before it signals; the caller reads the result
/// only after the signal, and once it has stopped waiting, never touches either again.
final class PageWork<Value>: PageWorkState, @unchecked Sendable {
    private let work: () throws -> Value
    private let workers: PageWorkers
    private let finished = DispatchSemaphore(value: 0)
    private var result: Result<Value, any Error>?

    private init(_ work: @escaping () throws -> Value, workers: PageWorkers) {
        self.work = work
        self.workers = workers
    }

    /// Runs `work` on a new thread and returns what it gives. Throws `CancellationError` within a
    /// twentieth of a second of the calling task's cancellation while the work still runs, which
    /// is then left to end by itself, counted by `workers` until it does.
    static func run(workers: PageWorkers, _ work: @escaping () throws -> Value) throws -> Value {
        let job = PageWork(work, workers: workers)
        let thread = Thread { job.perform() }
        thread.qualityOfService = .userInitiated
        thread.start()
        while job.finished.wait(timeout: .now() + .milliseconds(50)) == .timedOut {
            if Task.isCancelled, workers.abandon(job) { throw CancellationError() }
        }
        return try job.result!.get()
    }

    private func perform() {
        result = Result { try work() }
        workers.finish(self)
        finished.signal()
    }
}
