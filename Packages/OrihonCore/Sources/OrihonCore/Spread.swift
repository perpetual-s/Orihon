/// The direction a book is read in. Manga is right to left, so that is the app's default.
public enum ReadingDirection: String, Codable, Sendable, CaseIterable {
    /// Pages advance toward the left; a spread's first page is on the right.
    case rightToLeft
    /// Pages advance toward the right; a spread's first page is on the left.
    case leftToRight
}

/// Whether the reader shows one page per screen or two-page spreads.
public enum SpreadMode: String, Codable, Sendable {
    /// One page per screen (phone closed, or a tall window).
    case single
    /// Two halves per screen with the hinge as the gutter (phone open).
    case double
}

/// Which part of a page image a slot shows. Halves exist so a wide page, which is an
/// already-joined spread, can be shown as two pages.
public enum PageCrop: String, Codable, Sendable, Hashable {
    case full
    /// The left half of the image as displayed (after EXIF orientation).
    case leftHalf
    /// The right half of the image as displayed (after EXIF orientation).
    case rightHalf
}

/// One page image, or one half of it, placed on a screen.
public struct PageSlot: Hashable, Sendable {
    /// Index of the page in the book's reading order.
    public let pageIndex: Int
    public let crop: PageCrop

    public init(pageIndex: Int, crop: PageCrop) {
        self.pageIndex = pageIndex
        self.crop = crop
    }
}

/// What one screen of the reader shows.
public struct Spread: Hashable, Sendable {
    public enum Content: Hashable, Sendable {
        /// One slot fills the screen. Single mode produces only this case.
        case single(PageSlot)
        /// The two halves of an open book, by screen side; `nil` is a blank half.
        /// Double mode produces only this case, and never with both halves blank.
        case double(left: PageSlot?, right: PageSlot?)
    }

    public let content: Content

    /// The pages this spread shows, in reading order, without duplicates. Never empty.
    /// A wide page shown as two halves appears once.
    public let pageIndices: [Int]

    /// The first page in reading order. The reader stores this to keep its place when the
    /// mode or a layout option changes, because it identifies the same spot in any layout.
    public var firstPageIndex: Int { pageIndices[0] }

    /// Builds a spread; `content` must show at least one page.
    init(content: Content) {
        let slots: [PageSlot?] = switch content {
        case .single(let slot): [slot]
        case .double(let left, let right): [left, right]
        }
        // Page indices grow in reading order, so ascending order is reading order in
        // either direction.
        let indices = Set(slots.compactMap { $0?.pageIndex }).sorted()
        precondition(!indices.isEmpty, "A spread must show at least one page")
        self.content = content
        self.pageIndices = indices
    }
}
