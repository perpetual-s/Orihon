import CoreGraphics
import Foundation

/// What a PDF page draws, as far as turning it into one image needs to know: every image it
/// draws, where on the page and at what size, and whether anything else on it would show.
///
/// Worked out by running the page's content stream through `CGPDFScanner` with a callback for
/// every operator the PDF specification defines, so nothing that paints can pass unseen: the
/// scanner calls only the operators it is given and skips the rest. The current transformation
/// matrix is followed through `q`, `Q` and `cm`, and into form XObjects, so each image's place
/// is known. Text counts as showing unless its rendering mode is invisible (3), which is how a
/// scanned page carries the words recognised on it, on the page or inside a form; text in a
/// Type 3 font shows whatever its mode, since its glyphs are drawings CoreGraphics runs anyway.
///
/// Each form is scanned once, however often the page draws it, so the scan's work is that of
/// the page's streams themselves: forms that draw each other many times over cost a read each,
/// not the product of their counts. An image inside a form is placed where the form was first
/// drawn, which only the density a drawn page is given can depend on. A form that draws itself,
/// directly or through others, is not followed round again, and makes the page one that is
/// drawn: CoreGraphics cuts such a loop itself and draws the page in a moment (an independent
/// review drew self-drawing forms, patterns, Type 3 glyphs and soft masks, each in 10 ms or
/// less), so refusing it would only lose a book whose producer made that slip.
final class PDFPageContent {
    /// An image the page draws.
    struct PlacedImage {
        /// The image XObject's stream.
        let stream: CGPDFStreamRef
        /// Its size in pixels, as its dictionary gives it.
        let pixelWidth: Int
        let pixelHeight: Int
        /// The matrix that takes the image's unit square onto the page, in the page's default
        /// user space.
        let transform: CGAffineTransform
        /// Whether it was drawn at the page's top level, outside any form XObject.
        let isTopLevel: Bool
        /// Whether a clip that is not one upright rectangle holding the whole crop box was in
        /// force when it was drawn.
        let isClipped: Bool

        /// Where it lies on the page: the bounding box of its transformed unit square.
        var bounds: CGRect { CGRect(x: 0, y: 0, width: 1, height: 1).applying(transform) }

        /// Pixels per point along its own width and height, the larger of the two.
        var density: CGFloat {
            let across = hypot(transform.a, transform.b), down = hypot(transform.c, transform.d)
            guard across > 0, down > 0 else { return 0 }
            return max(CGFloat(pixelWidth) / across, CGFloat(pixelHeight) / down)
        }
    }

    /// Every image drawn, in the order first drawn.
    private(set) var images: [PlacedImage] = []
    /// Whether anything but images was painted where it could show: a path filled or stroked,
    /// a shading, an inline image, a stencil mask, visible text, or a form that could not be
    /// looked into.
    private(set) var paintsOtherThanImages = false
    /// Whether an extended graphics state blended, masked or made transparent anything drawn.
    private(set) var usesTransparency = false
    /// Whether anything was drawn as optional content, which a viewer may show or hide.
    private(set) var drawsOptionalContent = false

    /// How deep form XObjects are looked into. Real pages nest them a level or two; a form
    /// deeper than this counts as painting something, so the page is drawn, which shows it
    /// correctly whatever it holds.
    static let formDepthLimit = 8

    private let cropBox: CGRect
    private var state = GraphicsState()
    private var savedStates: [GraphicsState] = []
    private var path = PathInProgress()
    private var formDepth = 0
    /// Forms already scanned, by their stream and the text state they inherit (`memoKey`), and
    /// those among them with no resources of their own, which find names through whatever draws
    /// them.
    private var formsScanned: Set<Int> = []
    private var formsBorrowingResources: Set<Int> = []
    /// The forms being scanned, by their stream.
    private var streamsInProgress: Set<Int> = []
    /// For each marked-content section open, whether it is optional content (`/OC`).
    private var markedContent: [Bool] = []
    private var optionalContentDepth = 0

    private struct GraphicsState {
        var transform = CGAffineTransform.identity
        var textRenderingMode = 0
        /// Whether the font set is a Type 3 font.
        var fontIsType3 = false
        /// Whether a clip is in force that may cut into the crop box.
        var clipsThePage = false
    }

    /// The path being built for the next painting or clipping operator: whether it is exactly one
    /// upright rectangle, and that rectangle on the page.
    private struct PathInProgress {
        var rectangles = 0
        var otherSegments = false
        var rectangle = CGRect.null
        var clipPending = false
    }

    /// Scans `page`. `cropBox` is the part of the page that is shown.
    init(of page: CGPDFPage, cropBox: CGRect) {
        self.cropBox = cropBox
        let contentStream = CGPDFContentStreamCreateWithPage(page)
        // A page with nothing readable to draw: no image, so it is drawn, blank, as CoreGraphics
        // shows it.
        guard !Self.isNull(contentStream) else { return }
        scan(contentStream)
        CGPDFContentStreamRelease(contentStream)
    }

    /// Whether a content stream CoreGraphics made is none at all. Its makers return NULL for a
    /// page or form whose content is no stream (a damaged file), but Swift sees a pointer that
    /// cannot be nil; kept in an array, such a pointer reads back as `nil` when popped, which made
    /// `popLast` remove twice and trap (found by the fuzz test, 2026-11-28).
    static func isNull(_ stream: CGPDFContentStreamRef) -> Bool {
        unsafeBitCast(stream, to: UInt.self) == 0
    }

    /// Every operator of the PDF specification's content streams (ISO 32000-1, Annex A), but
    /// `ID`, which only separates an inline image's dictionary from its data and which
    /// `CGPDFScanner` does not call.
    static let operators = [
        "b", "B", "b*", "B*", "BDC", "BI", "BMC", "BT", "BX", "c", "cm", "CS", "cs", "d", "d0", "d1", "Do", "DP", "EI", "EMC",
        "ET", "EX", "f", "F", "f*", "G", "g", "gs", "h", "i", "j", "J", "K", "k", "l", "m", "M", "MP", "n", "q", "Q",
        "re", "RG", "rg", "ri", "s", "S", "SC", "sc", "SCN", "scn", "sh", "T*", "Tc", "Td", "TD", "Tf", "Tj", "TJ", "TL", "Tm",
        "Tr", "Ts", "Tw", "Tz", "v", "w", "W", "W*", "y", "'", "\"",
    ]

    /// The content streams being scanned, the page's first, so a name a form does not define is
    /// found where what draws it does: `CGPDFContentStreamGetResource` looks only in the stream it
    /// is given, so a form with no resources of its own found nothing at all (a test found the
    /// scan blind to what such a form draws by the page's names).
    private var streams: [CGPDFContentStreamRef] = []

    /// The resource `name` of `category` ("XObject", "Font", "ExtGState"), from the innermost
    /// stream that has it.
    private func resource(_ category: String, _ name: UnsafePointer<CChar>) -> CGPDFObjectRef? {
        for stream in streams.reversed() {
            if let object = CGPDFContentStreamGetResource(stream, category, name) { return object }
        }
        return nil
    }

    private func scan(_ contentStream: CGPDFContentStreamRef) {
        streams.append(contentStream)
        defer { streams.removeLast() }
        let scanner = CGPDFScannerCreate(contentStream, operatorTable, Unmanaged.passUnretained(self).toOpaque())
        _ = CGPDFScannerScan(scanner)
        CGPDFScannerRelease(scanner)
    }

    // MARK: Operators

    private static func content(_ info: UnsafeMutableRawPointer?) -> PDFPageContent {
        Unmanaged<PDFPageContent>.fromOpaque(info!).takeUnretainedValue()
    }

    /// The table of callbacks, one for every operator. Made once and only read after; the
    /// callbacks find the scan through their info pointer.
    /// This scan's table of callbacks: one for each scan, since nothing says a table may be
    /// shared by scans on several threads at once.
    private let operatorTable = PDFPageContent.makeOperatorTable()

    deinit {
        CGPDFOperatorTableRelease(operatorTable)
    }

    private static func makeOperatorTable() -> CGPDFOperatorTableRef {
        let table = CGPDFOperatorTableCreate()!
        func set(_ names: [String], _ callback: CGPDFOperatorCallback) {
            for name in names { CGPDFOperatorTableSetCallback(table, name, callback) }
        }
        // Every operator first, as changing nothing this needs (colour, line style, text state
        // and position, compatibility sections, Type 3 glyph metrics), so the table names every
        // operator there is; then those that matter, in place of that.
        set(operators) { _, _ in }
        // The graphics state.
        set(["q"]) { _, info in PDFPageContent.content(info).saveState() }
        set(["Q"]) { _, info in PDFPageContent.content(info).restoreState() }
        set(["cm"]) { scanner, info in
            guard let numbers = PDFPageContent.popNumbers(6, from: scanner) else { return }
            let matrix = CGAffineTransform(a: numbers[0], b: numbers[1], c: numbers[2], d: numbers[3], tx: numbers[4], ty: numbers[5])
            let scan = PDFPageContent.content(info)
            scan.state.transform = matrix.concatenating(scan.state.transform)
        }
        set(["Tr"]) { scanner, info in
            var mode: CGPDFInteger = 0
            if CGPDFScannerPopInteger(scanner, &mode) { PDFPageContent.content(info).state.textRenderingMode = Int(mode) }
        }
        set(["gs"]) { scanner, info in
            var name: UnsafePointer<CChar>?
            guard CGPDFScannerPopName(scanner, &name), let name else { return }
            PDFPageContent.content(info).setGraphicsState(named: name)
        }
        // Path construction: only a single upright rectangle is followed, for a clip that holds
        // the page.
        set(["re"]) { scanner, info in
            let scan = PDFPageContent.content(info)
            let transform = scan.state.transform
            guard let numbers = PDFPageContent.popNumbers(4, from: scanner), transform.b == 0, transform.c == 0 else {
                scan.path.otherSegments = true
                return
            }
            scan.path.rectangles += 1
            scan.path.rectangle = CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3]).applying(transform)
        }
        set(["m", "l", "c", "v", "y", "h"]) { _, info in PDFPageContent.content(info).path.otherSegments = true }
        set(["W", "W*"]) { _, info in PDFPageContent.content(info).path.clipPending = true }
        set(["n"]) { _, info in PDFPageContent.content(info).endPath(painted: false) }
        // Painting.
        set(["f", "F", "f*", "B", "B*", "b", "b*", "S", "s"]) { _, info in PDFPageContent.content(info).endPath(painted: true) }
        set(["sh", "BI", "EI"]) { _, info in PDFPageContent.content(info).paintsOtherThanImages = true }
        set(["Tf"]) { scanner, info in
            var size: CGPDFReal = 0
            var name: UnsafePointer<CChar>?
            guard CGPDFScannerPopNumber(scanner, &size), CGPDFScannerPopName(scanner, &name), let name else { return }
            PDFPageContent.content(info).setFont(named: name)
        }
        set(["Tj", "TJ", "'", "\""]) { _, info in
            let scan = PDFPageContent.content(info)
            if scan.state.textRenderingMode != 3 || scan.state.fontIsType3 { scan.paintsOtherThanImages = true }
        }
        set(["Do"]) { scanner, info in
            var name: UnsafePointer<CChar>?
            guard CGPDFScannerPopName(scanner, &name), let name else { return }
            PDFPageContent.content(info).drawXObject(named: name, scanner: scanner)
        }
        // Marked content, for optional content (`/OC`), which a viewer may hide.
        set(["BMC"]) { _, info in PDFPageContent.content(info).beginMarkedContent(optional: false) }
        set(["BDC"]) { scanner, info in
            var properties: CGPDFObjectRef?
            var tag: UnsafePointer<CChar>?
            _ = CGPDFScannerPopObject(scanner, &properties)
            let isOptional = CGPDFScannerPopName(scanner, &tag) && tag.map { String(cString: $0) } == "OC"
            PDFPageContent.content(info).beginMarkedContent(optional: isOptional)
        }
        set(["EMC"]) { _, info in PDFPageContent.content(info).endMarkedContent() }
        return table
    }

    private static func popNumbers(_ count: Int, from scanner: CGPDFScannerRef) -> [CGFloat]? {
        var numbers = [CGFloat](repeating: 0, count: count)
        for index in stride(from: count - 1, through: 0, by: -1) {
            var number: CGPDFReal = 0
            guard CGPDFScannerPopNumber(scanner, &number), number.isFinite else { return nil }
            numbers[index] = number
        }
        return numbers
    }

    private func saveState() {
        savedStates.append(state)
    }

    private func restoreState() {
        // An unbalanced `Q` is ignored, as renderers do.
        if let saved = savedStates.popLast() { state = saved }
    }

    private func beginMarkedContent(optional: Bool) {
        markedContent.append(optional)
        if optional { optionalContentDepth += 1 }
    }

    private func endMarkedContent() {
        // An unbalanced `EMC` is ignored.
        if markedContent.popLast() == true { optionalContentDepth -= 1 }
    }

    /// Ends the path being built: a painting operator shows it; a pending clip becomes part of
    /// the state, harmless only when it is one upright rectangle holding the whole crop box.
    private func endPath(painted: Bool) {
        if painted { paintsOtherThanImages = true }
        if path.clipPending {
            let holdsThePage = path.rectangles == 1 && !path.otherSegments && path.rectangle.insetBy(dx: -0.5, dy: -0.5).contains(cropBox)
            if !holdsThePage { state.clipsThePage = true }
        }
        path = PathInProgress()
    }

    private func drawXObject(named name: UnsafePointer<CChar>, scanner: CGPDFScannerRef) {
        let contentStream = CGPDFScannerGetContentStream(scanner)
        var stream: CGPDFStreamRef?
        guard let object = resource("XObject", name),
              CGPDFObjectGetValue(object, .stream, &stream), let stream,
              let dictionary = CGPDFStreamGetDictionary(stream) else { return }
        var subtype: UnsafePointer<CChar>?
        guard CGPDFDictionaryGetName(dictionary, "Subtype", &subtype), let subtype else { return }
        var optional: CGPDFObjectRef?
        let isOptional = CGPDFDictionaryGetObject(dictionary, "OC", &optional)
        switch String(cString: subtype) {
        case "Image":
            var isMask: CGPDFBoolean = 0
            var width: CGPDFInteger = 0, height: CGPDFInteger = 0
            // A stencil mask paints with the fill colour: it is not an image of its own.
            if CGPDFDictionaryGetBoolean(dictionary, "ImageMask", &isMask), isMask != 0 {
                paintsOtherThanImages = true
                return
            }
            guard CGPDFDictionaryGetInteger(dictionary, "Width", &width), CGPDFDictionaryGetInteger(dictionary, "Height", &height),
                  width > 0, height > 0 else { return }
            if isOptional || optionalContentDepth > 0 { drawsOptionalContent = true }
            images.append(PlacedImage(
                stream: stream, pixelWidth: width, pixelHeight: height, transform: state.transform,
                isTopLevel: formDepth == 0, isClipped: state.clipsThePage))
        case "Form":
            if isOptional { drawsOptionalContent = true }
            follow(stream, dictionary: dictionary, parent: contentStream)
        default:
            // A PostScript XObject, which renderers no longer draw.
            break
        }
    }

    /// Notes whether the font set is a Type 3 font.
    private func setFont(named name: UnsafePointer<CChar>) {
        var dictionary: CGPDFDictionaryRef?
        var subtype: UnsafePointer<CChar>?
        guard let object = resource("Font", name),
              CGPDFObjectGetValue(object, .dictionary, &dictionary), let dictionary,
              CGPDFDictionaryGetName(dictionary, "Subtype", &subtype), let subtype else {
            state.fontIsType3 = false
            return
        }
        state.fontIsType3 = String(cString: subtype) == "Type3"
    }

    /// Scans a form's content stream as drawn from where the scan is.
    private func follow(_ stream: CGPDFStreamRef, dictionary: CGPDFDictionaryRef, parent: CGPDFContentStreamRef) {
        let key = unsafeBitCast(stream, to: Int.self)
        // Text a form shows without setting its own mode or font is visible or not by what it
        // inherits, so a form is judged once for each such state it is drawn in.
        let memoKey = key &* 4 &+ (state.textRenderingMode == 3 ? 1 : 0) &+ (state.fontIsType3 ? 2 : 0)
        var resources: CGPDFDictionaryRef?
        let hasOwnResources = CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources)
        if streamsInProgress.contains(key) {
            // A form inside itself: not followed round again, and the page is drawn.
            paintsOtherThanImages = true
            return
        }
        if formsScanned.contains(memoKey) {
            // Scanned already, where it was first drawn. A form that finds its names through what
            // draws it may hold something else here: what, is not looked into, and the page is
            // drawn.
            if formsBorrowingResources.contains(memoKey) { paintsOtherThanImages = true }
            return
        }
        guard formDepth < Self.formDepthLimit else {
            paintsOtherThanImages = true
            return
        }
        formsScanned.insert(memoKey)
        if !hasOwnResources { formsBorrowingResources.insert(memoKey) }
        var matrix = CGAffineTransform.identity
        var array: CGPDFArrayRef?
        if CGPDFDictionaryGetArray(dictionary, "Matrix", &array), let array, CGPDFArrayGetCount(array) == 6 {
            var numbers = [CGFloat](repeating: 0, count: 6)
            for index in 0..<6 {
                var number: CGPDFReal = 0
                guard CGPDFArrayGetNumber(array, index, &number), number.isFinite else {
                    paintsOtherThanImages = true
                    return
                }
                numbers[index] = number
            }
            matrix = CGAffineTransform(a: numbers[0], b: numbers[1], c: numbers[2], d: numbers[3], tx: numbers[4], ty: numbers[5])
        }
        // A form with no resources of its own uses those of what draws it, which the parent
        // stream finds; its dictionary stands in, holding none of the kinds looked up.
        let formContent = CGPDFContentStreamCreateWithStream(stream, resources ?? dictionary, parent)
        guard !Self.isNull(formContent) else {
            paintsOtherThanImages = true
            return
        }

        // A form is drawn inside a state of its own, which its `Q` cannot climb out of, and
        // neither that state, its path nor its marked content carries out of it.
        let outerState = state, outerStates = savedStates, outerPath = path
        let outerMarked = markedContent, outerOptional = optionalContentDepth
        state.transform = matrix.concatenating(state.transform)
        savedStates = []
        path = PathInProgress()
        markedContent = []
        formDepth += 1
        streamsInProgress.insert(key)
        scan(formContent)
        streamsInProgress.remove(key)
        formDepth -= 1
        state = outerState
        savedStates = outerStates
        path = outerPath
        markedContent = outerMarked
        optionalContentDepth = outerOptional
        CGPDFContentStreamRelease(formContent)
    }

    /// Notes an extended graphics state that blends, makes transparent or masks what follows:
    /// an image drawn under one does not look like its own bytes.
    private func setGraphicsState(named name: UnsafePointer<CChar>) {
        var dictionary: CGPDFDictionaryRef?
        guard let object = resource("ExtGState", name),
              CGPDFObjectGetValue(object, .dictionary, &dictionary), let dictionary else { return }
        var alpha: CGPDFReal = 1
        for key in ["ca", "CA"] where CGPDFDictionaryGetNumber(dictionary, key, &alpha) && alpha < 1 {
            usesTransparency = true
        }
        var maskName: UnsafePointer<CChar>?
        var maskDictionary: CGPDFDictionaryRef?
        if CGPDFDictionaryGetDictionary(dictionary, "SMask", &maskDictionary)
            || (CGPDFDictionaryGetName(dictionary, "SMask", &maskName) && maskName.map { String(cString: $0) } != "None") {
            usesTransparency = true
        }
        var blendName: UnsafePointer<CChar>?
        var blendArray: CGPDFArrayRef?
        if CGPDFDictionaryGetArray(dictionary, "BM", &blendArray)
            || (CGPDFDictionaryGetName(dictionary, "BM", &blendName) && !["Normal", "Compatible"].contains(blendName.map { String(cString: $0) })) {
            usesTransparency = true
        }
    }
}
