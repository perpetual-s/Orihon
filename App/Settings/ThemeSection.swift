import OrihonCore
import SwiftUI

/// The colour the app is drawn in (docs/design.md, "Colors"): Automatic first, then the themes,
/// each a small page of its paper with "Aa" in its ink, so light and dark choices are told apart
/// at a glance and a white page still shows on a white row. A tap takes effect at once.
struct ThemeSection: View {
    @Environment(ThemeSettings.self) private var themeSettings

    var body: some View {
        Section {
            ThemeSwatches(chosen: themeSettings.theme, choose: themeSettings.choose)
                .padding(.vertical, 8)
                .raisedRowBackground()
        } header: {
            Text("Color", comment: "Settings section heading: the colour theme the app is drawn in.")
                .foregroundStyle(.secondaryText)
        } footer: {
            Text(
                "Automatic follows your iPhone: \(AppTheme.automatic(in: .light).name) in Light Mode, \(AppTheme.automatic(in: .dark).name) in Dark Mode.",
                comment: "Settings footer under the colour themes. The placeholders are the names of two of them, Paper and Ink; Light Mode and Dark Mode are the iPhone's appearance settings, named as iOS names them in this language.")
                .foregroundStyle(.secondaryText)
        }
    }
}

extension AppTheme {
    /// The name Settings gives the theme, on screen and to VoiceOver: named for paper and ink.
    var name: String {
        switch self {
        case .white: String(localized: "theme.white", defaultValue: "White", comment: "Colour theme: white paper with black ink.")
        case .paper: String(localized: "theme.paper", defaultValue: "Paper", comment: "Colour theme: the brand's cream paper with black ink, the light half of Automatic. Name the colour of cream or ivory paper.")
        case .sepia: String(localized: "theme.sepia", defaultValue: "Sepia", comment: "Colour theme: warm tan paper with dark brown ink.")
        case .rose: String(localized: "theme.rose", defaultValue: "Rose", comment: "Colour theme: pale pink paper, as some manga magazines are printed on, with dark red-brown ink.")
        case .sage: String(localized: "theme.sage", defaultValue: "Sage", comment: "Colour theme: pale grey-green paper, as some manga magazines are printed on, with dark green ink.")
        case .sky: String(localized: "theme.sky", defaultValue: "Sky", comment: "Colour theme: pale blue paper, as some manga magazines are printed on, with dark blue ink.")
        case .graphite: String(localized: "theme.graphite", defaultValue: "Graphite", comment: "Colour theme: dark grey, the colour of pencil lead, with cream text.")
        case .ink: String(localized: "theme.ink", defaultValue: "Ink", comment: "Colour theme: the brand's near-black of printing ink with cream text, the dark half of Automatic.")
        case .black: String(localized: "theme.black", defaultValue: "Black", comment: "Colour theme: pure black with cream text.")
        case .indigo: String(localized: "theme.indigo", defaultValue: "Indigo", comment: "Colour theme: very dark blue, like indigo-dyed cloth, with cream text.")
        case .forest: String(localized: "theme.forest", defaultValue: "Forest", comment: "Colour theme: very dark green with cream text.")
        }
    }

    /// The name of no theme, which follows the iPhone's appearance.
    static var automaticName: String {
        String(localized: "theme.automatic", defaultValue: "Automatic", comment: "Colour theme choice that follows the iPhone's Light or Dark Mode.")
    }
}

/// Automatic and the themes, in whole rows.
private struct ThemeSwatches: View {
    let chosen: AppTheme?
    let choose: (AppTheme?) -> Void

    /// Grows with the text, and stays a sample.
    @ScaledMetric(relativeTo: .caption) private var swatchWidth: CGFloat = 36

    private static let spacing: CGFloat = 8

    var body: some View {
        let width = min(swatchWidth, 64)
        BalancedRows(minimumCellWidth: width + 10, spacing: Self.spacing) {
            ForEach(ThemeChoice.all) { choice in
                ThemeSwatchButton(choice: choice, isChosen: choice.theme == chosen, swatchWidth: width) {
                    choose(choice.theme)
                }
            }
        }
    }
}

/// Automatic, or one theme.
private struct ThemeChoice: Identifiable {
    /// `nil` for Automatic.
    let theme: AppTheme?

    static let all = [ThemeChoice(theme: nil)] + AppTheme.allCases.map(ThemeChoice.init)

    var id: String { theme?.storedIdentifier ?? "automatic" }

    var name: String { theme?.name ?? AppTheme.automaticName }
}

private struct ThemeSwatchButton: View {
    let choice: ThemeChoice
    let isChosen: Bool
    let swatchWidth: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ThemeSwatch(theme: choice.theme)
                    .frame(width: swatchWidth)
                    .padding(4)
                    .overlay {
                        if isChosen {
                            RoundedRectangle(cornerRadius: ThemeSwatch.cornerRadius + 4, style: .continuous)
                                .strokeBorder(.ink, lineWidth: 2)
                        }
                    }
                Text(choice.name)
                    .font(.caption2.weight(isChosen ? .semibold : .regular))
                    .foregroundStyle(isChosen ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondaryText))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    // The swatch stops growing, so the name stops too, short of the largest
                    // sizes, where a name would be cut off; VoiceOver reads it whole.
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The name alone, not the sample's "Aa".
        .accessibilityLabel(Text(choice.name))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// A theme as a small page of its paper with "Aa" in its ink, drawn as the library draws a cover:
/// small corners, a hairline edge and a soft contact shadow. Automatic is Paper with its lower
/// half turned to Ink across the diagonal.
private struct ThemeSwatch: View {
    /// `nil` for Automatic.
    let theme: AppTheme?

    static let cornerRadius: CGFloat = 4

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
        Color.clear
            .aspectRatio(BookCover.aspectRatio, contentMode: .fit)
            .overlay {
                if let theme {
                    page(theme.palette)
                } else {
                    ZStack {
                        page(AppTheme.automatic(in: .light).palette)
                        page(AppTheme.automatic(in: .dark).palette)
                            .clipShape(LowerTriangle())
                    }
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(.primary.opacity(0.18), lineWidth: 0.5))
            .background {
                shape
                    .fill(.raisedBackground)
                    .shadow(color: .black.opacity(0.18), radius: 1, y: 1)
            }
    }

    private func page(_ palette: ThemePalette) -> some View {
        GeometryReader { proxy in
            Text(verbatim: "Aa")
                .font(.system(size: proxy.size.width * 0.4, weight: .medium))
                .foregroundStyle(Color(palette.ink))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(palette.background))
        }
    }
}

/// The half of a rectangle below the diagonal from its lower left to its upper right corner.
private struct LowerTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// Cells of one width in rows as even as the width allows (`EvenRows`): twelve cells are 12 to a
/// row, or 6, 4, 3, 2 or 1, so the last row is never short.
private struct BalancedRows: Layout {
    let minimumCellWidth: CGFloat
    let spacing: CGFloat

    /// How many cells go in a row at `width`.
    private func columns(count: Int, width: CGFloat) -> Int {
        let across = ((width + spacing) / (minimumCellWidth + spacing)).rounded(.down)
        // Clamped before it becomes an Int, which a huge or infinite width would overflow.
        let fitting = across.isFinite ? Int(min(max(across, 1), CGFloat(max(count, 1)))) : count
        return EvenRows.columns(count: count, fitting: fitting)
    }

    private func grid(_ subviews: Subviews, width: CGFloat) -> (columns: Int, cellWidth: CGFloat, rowHeights: [CGFloat]) {
        let columns = columns(count: subviews.count, width: width)
        let cellWidth = max(0, (width - spacing * CGFloat(columns - 1)) / CGFloat(columns))
        var rowHeights: [CGFloat] = []
        for (index, subview) in subviews.enumerated() {
            let height = subview.sizeThatFits(ProposedViewSize(width: cellWidth, height: nil)).height
            if index % columns == 0 {
                rowHeights.append(height)
            } else {
                rowHeights[rowHeights.count - 1] = max(rowHeights[rowHeights.count - 1], height)
            }
        }
        return (columns, cellWidth, rowHeights)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        // One row of the narrowest cells when the width is left open.
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil }
            ?? (minimumCellWidth + spacing) * CGFloat(subviews.count) - spacing
        let rowHeights = grid(subviews, width: width).rowHeights
        let height = rowHeights.reduce(0, +) + spacing * CGFloat(max(0, rowHeights.count - 1))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (columns, cellWidth, rowHeights) = grid(subviews, width: bounds.width)
        var y = bounds.minY
        for (row, rowHeight) in rowHeights.enumerated() {
            for column in 0..<columns {
                let index = row * columns + column
                guard index < subviews.count else { break }
                let x = bounds.minX + CGFloat(column) * (cellWidth + spacing)
                subviews[index].place(
                    at: CGPoint(x: x, y: y), anchor: .topLeading,
                    proposal: ProposedViewSize(width: cellWidth, height: rowHeight))
            }
            y += rowHeight + spacing
        }
    }
}
