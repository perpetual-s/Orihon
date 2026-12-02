@testable import OrihonCore

// The brief's notation for layouts: "p3" is page 3 in full, "3L" / "3R" its left / right
// half, "-" a blank half. A double spread reads "left right"; a single spread is one slot.

func notation(_ slot: PageSlot?) -> String {
    guard let slot else { return "-" }
    switch slot.crop {
    case .full: return "p\(slot.pageIndex)"
    case .leftHalf: return "\(slot.pageIndex)L"
    case .rightHalf: return "\(slot.pageIndex)R"
    }
}

func notation(_ spread: Spread) -> String {
    switch spread.content {
    case .single(let slot): notation(slot)
    case .double(let left, let right): "\(notation(left)) \(notation(right))"
    }
}

func notation(_ layout: SpreadLayout) -> [String] {
    layout.spreads.map(notation)
}

func makeLayout(
    pages: Int,
    wide: Set<Int> = [],
    mode: SpreadMode,
    direction: ReadingDirection = .rightToLeft,
    coverStandsAlone: Bool = true,
    splitsWidePages: Bool = true
) -> SpreadLayout {
    SpreadLayout(
        pageCount: pages,
        widePages: wide,
        options: SpreadLayoutOptions(
            mode: mode,
            direction: direction,
            coverStandsAlone: coverStandsAlone,
            splitsWidePagesInSingleMode: splitsWidePages
        )
    )
}

/// Every layout for up to `maxPages` pages: every subset of wide pages and every option.
/// Small enough to enumerate (about 16,000 layouts at 9 pages) and large enough to reach
/// every combination of cover, wide neighbours and odd endings.
func allLayouts(maxPages: Int) -> [(layout: SpreadLayout, wide: Set<Int>)] {
    var layouts: [(layout: SpreadLayout, wide: Set<Int>)] = []
    for pages in 0...maxPages {
        for mask in 0..<(1 << pages) {
            let wide = Set((0..<pages).filter { mask & (1 << $0) != 0 })
            for mode in [SpreadMode.single, .double] {
                for direction in ReadingDirection.allCases {
                    for cover in [true, false] {
                        for split in [true, false] {
                            let layout = makeLayout(
                                pages: pages, wide: wide, mode: mode, direction: direction,
                                coverStandsAlone: cover, splitsWidePages: split
                            )
                            layouts.append((layout, wide))
                        }
                    }
                }
            }
        }
    }
    return layouts
}

func describe(_ layout: SpreadLayout) -> String {
    let o = layout.options
    return "\(layout.pageCount) pages, \(o.mode), \(o.direction), cover \(o.coverStandsAlone), "
        + "split \(o.splitsWidePagesInSingleMode): \(notation(layout))"
}
