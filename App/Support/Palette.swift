import OrihonCore
import SwiftUI
import UIKit

// The colours of the chosen theme (docs/design.md, "Colors"). A view names one of the four,
// `.appBackground`, `.raisedBackground`, `.secondaryText` or `.ink`, and it is resolved where it
// is drawn, from the theme in the environment (`ThemeSettings`). Automatic, no theme, draws with
// the asset catalog's colours, paper or ink by appearance, as the app always did. A fifth,
// `.warningText`, is the red of a sentence, one for light themes and one for dark. Covers, pages,
// the red of destructive buttons and the system's materials stay the system's; the reader keeps
// its own black.

extension EnvironmentValues {
    /// The theme the owner chose, `nil` for Automatic. Set once at the top of each window.
    @Entry var appTheme: AppTheme? = nil
}

/// One of the theme's four colours, resolved from the environment wherever it is drawn, so a
/// change of theme reaches every screen at once.
struct ThemeColor: ShapeStyle {
    fileprivate enum Role {
        case background, raisedBackground, secondaryText, ink, warningText
    }

    fileprivate let role: Role

    func resolve(in environment: EnvironmentValues) -> Color {
        guard let theme = environment.appTheme else {
            // The asset catalog, which follows the appearance: the same values as Paper and Ink
            // (held equal by AppThemeTests).
            return switch role {
            case .background: Color(.appBackground)
            case .raisedBackground: Color(.raisedBackground)
            case .secondaryText: Color(.secondaryText)
            case .ink: Color(.accent)
            case .warningText: Color(.warningText)
            }
        }
        let palette = theme.palette
        return switch role {
        case .background: Color(palette.background)
        case .raisedBackground: Color(palette.raisedBackground)
        case .secondaryText: Color(palette.secondaryText)
        case .ink: Color(palette.ink)
        case .warningText: Color(theme.appearance.warningText)
        }
    }
}

extension ShapeStyle where Self == ThemeColor {
    /// What the library, Favorites, Recent and Settings are drawn on.
    static var appBackground: ThemeColor { ThemeColor(role: .background) }
    /// Raised rows and cover placeholders.
    static var raisedBackground: ThemeColor { ThemeColor(role: .raisedBackground) }
    /// Secondary text, 4.5:1 or better on both surfaces of every theme. The system's secondary
    /// grey is 3.35:1 on paper, under the 4.5:1 small text needs.
    static var secondaryText: ThemeColor { ThemeColor(role: .secondaryText) }
    /// The wordmark, marks and ribbons, and the fill of confirming buttons; the tint is the same
    /// colour (`ThemeSettings.tint`).
    static var ink: ThemeColor { ThemeColor(role: .ink) }
    /// A sentence saying that something went wrong, 4.5:1 or better on both surfaces of every
    /// theme. The system's red, which stays on destructive buttons, is under 3:1 as text on the
    /// tinted light themes.
    static var warningText: ThemeColor { ThemeColor(role: .warningText) }
}

extension View {
    /// The background of the library, Favorites, Recent, Settings and the app's own sheets.
    /// The reader keeps its own black.
    func paperBackground() -> some View {
        background(Rectangle().fill(.appBackground).ignoresSafeArea())
    }

    /// The background of a row in a form or list: a step off the page.
    func raisedRowBackground() -> some View {
        listRowBackground(Rectangle().fill(.raisedBackground))
    }
}

extension Color {
    init(_ colour: SRGBColor) {
        let components = colour.components
        self.init(.sRGB, red: components.red, green: components.green, blue: components.blue)
    }
}

extension UIColor {
    convenience init(_ colour: SRGBColor) {
        let components = colour.components
        self.init(red: components.red, green: components.green, blue: components.blue, alpha: 1)
    }
}
