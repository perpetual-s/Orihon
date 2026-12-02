/// The settings that decide how a book's pages become screens.
public struct SpreadLayoutOptions: Hashable, Sendable {
    public var mode: SpreadMode
    public var direction: ReadingDirection

    /// Double mode only. When on, the first page sits alone in the second position as if a
    /// blank page preceded it, like the first page inside a printed cover. Turning it off
    /// shifts every later pair by one, which fixes books whose spreads come out misaligned.
    public var coverStandsAlone: Bool

    /// Single mode only. When on, a wide page is shown as two screens, one half each.
    public var splitsWidePagesInSingleMode: Bool

    public init(
        mode: SpreadMode,
        direction: ReadingDirection = .rightToLeft,
        coverStandsAlone: Bool = true,
        splitsWidePagesInSingleMode: Bool = true
    ) {
        self.mode = mode
        self.direction = direction
        self.coverStandsAlone = coverStandsAlone
        self.splitsWidePagesInSingleMode = splitsWidePagesInSingleMode
    }
}

/// A book's pages arranged into screens, following the reading model in `docs/design.md`.
///
/// Double mode pairs pages as a physical book does: a pair's first page goes in the first
/// position (the right half in a right-to-left book), its second page in the other half.
/// A wide page fills a spread by itself, its own left half on the left whatever the
/// direction, and pairing restarts after it. A page left without a partner, because the
/// next page is wide or there is no next page, sits alone in the first position.
///
/// Single mode shows one page per screen and, when the option is on, splits a wide page
/// into two screens in reading order.
public struct SpreadLayout: Sendable {
    public let options: SpreadLayoutOptions

    /// The number of pages laid out. A negative count given to `init` is treated as 0.
    public let pageCount: Int

    /// The screens, in reading order. Empty for an empty book.
    public let spreads: [Spread]

    /// For each page, the index of the first spread that shows it.
    private let firstSpreadOfPage: [Int]

    /// - Parameter widePages: Indices of pages wider than tall (see `PageSource.widePages()`).
    ///   Indices outside `0..<pageCount` are ignored.
    public init(pageCount: Int, widePages: Set<Int>, options: SpreadLayoutOptions) {
        let pageCount = max(0, pageCount)
        let spreads = switch options.mode {
        case .single: Self.singleSpreads(pageCount: pageCount, widePages: widePages, options: options)
        case .double: Self.doubleSpreads(pageCount: pageCount, widePages: widePages, options: options)
        }

        var firstSpreadOfPage = [Int](repeating: 0, count: pageCount)
        for (spreadIndex, spread) in spreads.enumerated().reversed() {
            for page in spread.pageIndices { firstSpreadOfPage[page] = spreadIndex }
        }

        self.options = options
        self.pageCount = pageCount
        self.spreads = spreads
        self.firstSpreadOfPage = firstSpreadOfPage
    }

    /// The first spread that shows `pageIndex`; for a split wide page, its first half.
    ///
    /// A page index outside the book is clamped to the nearest page, so a saved place in a
    /// book that has since lost pages opens at the end instead of failing. Returns 0 for an
    /// empty book, which has no spreads.
    public func spreadIndex(forPage pageIndex: Int) -> Int {
        guard pageCount > 0 else { return 0 }
        return firstSpreadOfPage[min(max(pageIndex, 0), pageCount - 1)]
    }

    private static func singleSpreads(pageCount: Int, widePages: Set<Int>, options: SpreadLayoutOptions) -> [Spread] {
        let halvesInReadingOrder: [PageCrop] = switch options.direction {
        case .rightToLeft: [.rightHalf, .leftHalf]
        case .leftToRight: [.leftHalf, .rightHalf]
        }
        var spreads: [Spread] = []
        for page in 0..<pageCount {
            let crops = widePages.contains(page) && options.splitsWidePagesInSingleMode ? halvesInReadingOrder : [.full]
            for crop in crops {
                spreads.append(Spread(content: .single(PageSlot(pageIndex: page, crop: crop))))
            }
        }
        return spreads
    }

    private static func doubleSpreads(pageCount: Int, widePages: Set<Int>, options: SpreadLayoutOptions) -> [Spread] {
        func full(_ page: Int) -> PageSlot { PageSlot(pageIndex: page, crop: .full) }

        // Places a pair by reading position, so the direction is decided in one place.
        func pair(first: PageSlot?, second: PageSlot?) -> Spread {
            switch options.direction {
            case .rightToLeft: Spread(content: .double(left: second, right: first))
            case .leftToRight: Spread(content: .double(left: first, right: second))
            }
        }

        var spreads: [Spread] = []
        var page = 0
        if options.coverStandsAlone, pageCount > 0, !widePages.contains(0) {
            spreads.append(pair(first: nil, second: full(0)))
            page = 1
        }
        while page < pageCount {
            if widePages.contains(page) {
                spreads.append(Spread(content: .double(
                    left: PageSlot(pageIndex: page, crop: .leftHalf),
                    right: PageSlot(pageIndex: page, crop: .rightHalf)
                )))
                page += 1
            } else if page + 1 < pageCount, !widePages.contains(page + 1) {
                spreads.append(pair(first: full(page), second: full(page + 1)))
                page += 2
            } else {
                spreads.append(pair(first: full(page), second: nil))
                page += 1
            }
        }
        return spreads
    }
}
