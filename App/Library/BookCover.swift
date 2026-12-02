import OrihonCore
import SwiftUI

/// A cover drawn as a printed volume rather than a card: small corners, a hairline edge, a
/// soft contact shadow, and the spine on the side the book is bound. A book in progress has a
/// ribbon at the top. A shelf is a short stack of volumes: its first book in front and, peeking
/// out behind it, the covers of the next few (`coversBehind`), so a glance tells some of what it
/// holds without a cover for everything in it.
struct BookCover: View {
    enum Style: Equatable {
        case book(binding: ReadingDirection, isInProgress: Bool)
        case shelf
        /// Not read yet: a blank board the size of a cover, so nothing moves when it is.
        case pending
    }

    let style: Style
    let cover: CoverImage?
    /// For a shelf, the covers of the books after its first, nearest first; at most two show.
    var coversBehind: [CoverImage] = []
    var isFavorite = false
    var isLocked = false
    /// A list row's small cover: a shallower stack and a smaller ribbon, and no corner badges,
    /// which the row shows beside the title instead.
    var isCompact = false
    /// While a listing is selecting, whether this item is selected; `nil` otherwise.
    var selection: SelectionMark?

    /// Manga pages are about 0.7 wide for 1 tall.
    static let aspectRatio: CGFloat = 0.7
    static let cornerRadius: CGFloat = 3

    var body: some View {
        Color.clear
            .aspectRatio(Self.aspectRatio, contentMode: .fit)
            .overlay {
                switch style {
                case .book(let binding, let isInProgress):
                    Volume(cover: cover, spine: binding.spineEdge, hasRibbon: isInProgress, metrics: metrics)
                case .shelf:
                    stack
                case .pending:
                    Volume(cover: nil, spine: nil, hasRibbon: false, metrics: metrics, isBlank: true)
                }
            }
            .overlay(alignment: foreEdge == .leading ? .bottomLeading : .bottomTrailing) {
                if !isCompact { badges }
            }
            // At the bottom of the spine's side, the one corner no badge or ribbon uses: the
            // right for most manga and every shelf.
            .overlay(alignment: foreEdge == .leading ? .bottomTrailing : .bottomLeading) {
                if let selection {
                    SelectionCheck(mark: selection, isOnCover: true).padding(6)
                }
            }
            // Left and right here are the printed book's, whatever the interface's direction.
            .environment(\.layoutDirection, .leftToRight)
    }

    private var metrics: CoverMetrics {
        isCompact ? .compact : .regular
    }

    /// The open side, away from the spine, where a mark covers nothing of the binding.
    private var foreEdge: HorizontalEdge {
        if case .book(.leftToRight, _) = style { return .trailing }
        return .leading
    }

    /// Volumes stepping up and to the right, each a fixed share of the cover's width behind the
    /// one before, so the covers behind show the same strip at any size. There is always a
    /// second volume, a plain board if the shelf has no second cover, so a shelf never looks like
    /// one book; a third only when there is a cover to put on it. The front volume keeps its
    /// place and size either way, so shelves line up in a grid.
    private var stack: some View {
        GeometryReader { proxy in
            let offset = proxy.size.width * Self.stackStep
            ZStack {
                if coversBehind.count > 1 {
                    Volume(cover: coversBehind[1], spine: nil, hasRibbon: false, metrics: metrics, dimming: 0.2)
                        .padding(.leading, 2 * offset)
                        .padding(.bottom, 2 * offset)
                }
                Volume(
                    cover: coversBehind.first, spine: nil, hasRibbon: false, metrics: metrics,
                    isBlank: coversBehind.isEmpty, dimming: 0.1
                )
                .padding(offset)
                Volume(cover: cover, spine: nil, hasRibbon: false, metrics: metrics)
                    .padding(.trailing, 2 * offset)
                    .padding(.top, 2 * offset)
            }
        }
    }

    /// How far each volume of a stack steps out from the one in front of it, as a share of the
    /// cover's width: enough of the covers behind to tell them apart, while the front one keeps
    /// most of the frame.
    private static let stackStep: CGFloat = 0.08


    @ViewBuilder
    private var badges: some View {
        if isFavorite || isLocked {
            VStack(spacing: 4) {
                if isLocked {
                    CoverBadge(systemImage: "lock.fill").accessibilityLabel(Self.lockedLabel)
                }
                if isFavorite {
                    CoverBadge(systemImage: "star.fill").accessibilityLabel(Self.favoriteLabel)
                }
            }
            .padding(6)
        }
    }

    /// What the lock badge reads out, on a cover or at the end of a row.
    static var lockedLabel: Text {
        Text("Locked", comment: "Accessibility label of the lock badge on a book or folder: it is locked.")
    }

    /// What the star badge reads out, on a cover or at the end of a row.
    static var favoriteLabel: Text {
        Text("Favorite", comment: "Accessibility label of the star badge on a book or folder: it is a favorite.")
    }
}

private extension ReadingDirection {
    /// A right-to-left book, such as most manga, is bound on its right edge.
    var spineEdge: HorizontalEdge {
        self == .rightToLeft ? .trailing : .leading
    }
}

/// The sizes of a cover's details: a grid cover's, or a list row's about half as large.
private struct CoverMetrics {
    var ribbonSize: CGSize
    var ribbonInset: CGFloat
    var spineShadingWidth: CGFloat
    /// The soft shadow under the volume; the hairline contact shadow is the same at any size.
    var shadowRadius: CGFloat
    var shadowDrop: CGFloat

    static let regular = CoverMetrics(
        ribbonSize: CGSize(width: 10, height: 22), ribbonInset: 10, spineShadingWidth: 9,
        shadowRadius: 6, shadowDrop: 4)
    static let compact = CoverMetrics(
        ribbonSize: CGSize(width: 6, height: 13), ribbonInset: 5, spineShadingWidth: 5,
        shadowRadius: 3, shadowDrop: 2)
}

/// One printed volume.
private struct Volume: View {
    let cover: CoverImage?
    let spine: HorizontalEdge?
    let hasRibbon: Bool
    let metrics: CoverMetrics
    /// A plain board behind a shelf's front volume, or a cover not read yet.
    var isBlank = false
    /// How much a volume behind a shelf's front one is darkened, so the front one stands
    /// forward; 0 for none. A plain board is not darkened. A darkened volume is one mostly
    /// hidden, so its cover is decoded at half size, a quarter of the memory.
    var dimming: Double = 0

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: BookCover.cornerRadius, style: .continuous)
        Group {
            if isBlank {
                shape.fill(.raisedBackground)
            } else {
                CoverThumbnailView(cover: cover, decodeScale: dimming > 0 ? 0.5 : 1)
                    .overlay(alignment: spine == .trailing ? .trailing : .leading) {
                        if let spine { SpineShading(edge: spine, width: metrics.spineShadingWidth) }
                    }
                    .overlay { if dimming > 0 { Color.black.opacity(dimming) } }
                    .clipShape(shape)
            }
        }
        .overlay(shape.strokeBorder(.primary.opacity(0.14), lineWidth: 0.5))
        .overlay(alignment: spine == .leading ? .topTrailing : .topLeading) {
            if hasRibbon {
                Ribbon(size: metrics.ribbonSize).padding(.horizontal, metrics.ribbonInset)
            }
        }
        // On a shape behind the cover, so the shadow is not worked out from the image.
        .background {
            shape
                .fill(.raisedBackground)
                .shadow(color: .black.opacity(0.18), radius: 1, y: 1)
                .shadow(color: .black.opacity(0.08), radius: metrics.shadowRadius, y: metrics.shadowDrop)
        }
    }
}

/// The crease where a paperback's cover folds round its spine: darker at the very edge,
/// fading out within a few points.
private struct SpineShading: View {
    let edge: HorizontalEdge
    let width: CGFloat

    var body: some View {
        LinearGradient(
            stops: [
                .init(color: .black.opacity(0.30), location: 0),
                .init(color: .black.opacity(0.06), location: 0.45),
                .init(color: .clear, location: 1),
            ],
            startPoint: edge == .trailing ? .trailing : .leading,
            endPoint: edge == .trailing ? .leading : .trailing
        )
        .frame(width: width)
        .allowsHitTesting(false)
    }
}

/// The bookmark ribbon of a book in progress, in the theme's ink with an edge of its background,
/// so it reads on a light or a dark cover.
private struct Ribbon: View {
    let size: CGSize

    var body: some View {
        RibbonShape()
            .fill(.ink)
            .overlay(RibbonShape().stroke(.appBackground, lineWidth: 1))
            .frame(width: size.width, height: size.height)
            .offset(y: -2)
            .accessibilityHidden(true)
    }
}

private struct RibbonShape: Shape {
    func path(in rect: CGRect) -> Path {
        let notch = rect.width * 0.6
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY - notch))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// A small mark in a cover's corner: a star for a favorite, a lock for a locked book. It carries
/// its own disc of the theme's background, so it reads on any cover.
struct CoverBadge: View {
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .font(.caption2.weight(.semibold))
            .imageScale(.small)
            .foregroundStyle(.ink)
            .frame(width: 22, height: 22)
            .background(.appBackground, in: Circle())
            .overlay(Circle().strokeBorder(.primary.opacity(0.14), lineWidth: 0.5))
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}
