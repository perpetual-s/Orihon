// The app's colour themes, as data: see "Colors" in docs/design.md.
import Foundation

/// A colour in sRGB with 8 bits a channel, as the design and the asset catalog write it.
public struct SRGBColor: Hashable, Sendable, CustomStringConvertible {
    public let red: UInt8
    public let green: UInt8
    public let blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// `0xRRGGBB`, as written in the design's table.
    public init(hex: UInt32) {
        self.init(red: UInt8((hex >> 16) & 0xFF), green: UInt8((hex >> 8) & 0xFF), blue: UInt8(hex & 0xFF))
    }

    public static let white = SRGBColor(hex: 0xFFFFFF)
    public static let black = SRGBColor(hex: 0x000000)

    /// `#RRGGBB`.
    public var description: String {
        "#" + [red, green, blue].map { byte in
            let digits = String(byte, radix: 16, uppercase: true)
            return digits.count == 1 ? "0" + digits : digits
        }.joined()
    }

    /// The channels from 0 to 1, for drawing.
    public var components: (red: Double, green: Double, blue: Double) {
        (Double(red) / 255, Double(green) / 255, Double(blue) / 255)
    }

    /// Relative luminance as WCAG 2 defines it: 0 for black, 1 for white.
    public var relativeLuminance: Double {
        func linear(_ channel: UInt8) -> Double {
            let value = Double(channel) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// The WCAG 2 contrast ratio between this colour and `other`, from 1 (the same) to 21 (black
    /// and white). The order does not matter.
    public func contrastRatio(with other: SRGBColor) -> Double {
        let lighter = max(relativeLuminance, other.relativeLuminance)
        let darker = min(relativeLuminance, other.relativeLuminance)
        return (lighter + 0.05) / (darker + 0.05)
    }
}

/// Whether the system's own text and controls are drawn for a light or a dark surface.
public enum ThemeAppearance: String, Sendable {
    case light
    case dark

    /// The colour of the system's primary text in this appearance: black on light, white on
    /// dark.
    public var labelColor: SRGBColor {
        self == .light ? .black : .white
    }

    /// Red for a sentence that says something went wrong, readable on both surfaces of every
    /// theme of this appearance. The system's red is a colour for controls: as text it is under
    /// 3:1 on the tinted light themes (found in review, 2026-11-28), so sentences get a deeper
    /// red on light and a paler one on dark. Destructive buttons keep the system's red.
    public var warningText: SRGBColor {
        self == .light ? SRGBColor(hex: 0xB3261E) : SRGBColor(hex: 0xFF8278)
    }
}

/// The four colours a theme sets.
public struct ThemePalette: Hashable, Sendable {
    /// What the library, Favorites, Recent, Settings and the app's own sheets are drawn on.
    public let background: SRGBColor
    /// Raised rows and cover placeholders, a step off the background.
    public let raisedBackground: SRGBColor
    /// Secondary text, on the background and on raised rows.
    public let secondaryText: SRGBColor
    /// The wordmark, the tint and the fill of the confirming buttons, whose label then takes the
    /// background.
    public let ink: SRGBColor

    public init(background: SRGBColor, raisedBackground: SRGBColor, secondaryText: SRGBColor, ink: SRGBColor) {
        self.background = background
        self.raisedBackground = raisedBackground
        self.secondaryText = secondaryText
        self.ink = ink
    }
}

/// A colour theme the owner can choose in Settings: a fixed set, named for paper and ink. Choosing
/// one fixes both its colours and its appearance, whatever the iPhone is set to.
///
/// Automatic, the default, is no theme at all (`nil` wherever a choice is kept): Paper in light
/// appearance and Ink in dark, following the iPhone (``automatic(in:)``).
///
/// The raw value is what is stored, so it never changes once shipped; a stored value this build
/// does not know reads as Automatic (``init(storedIdentifier:)``). The order of the cases is the
/// order Settings shows them in.
public enum AppTheme: String, Sendable, CaseIterable {
    case white
    case paper
    case sepia
    case rose
    case sage
    case sky
    case graphite
    case ink
    case black
    case indigo
    case forest

    /// The theme stored under `identifier`, or `nil`, Automatic, when nothing is stored or the
    /// stored theme is not one this build offers.
    public init?(storedIdentifier identifier: String?) {
        guard let identifier, let theme = AppTheme(rawValue: identifier) else { return nil }
        self = theme
    }

    /// The identifier to store for this theme.
    public var storedIdentifier: String { rawValue }

    /// What Automatic shows in `appearance`: the brand's own two, Paper and Ink.
    public static func automatic(in appearance: ThemeAppearance) -> AppTheme {
        appearance == .light ? .paper : .ink
    }

    public var appearance: ThemeAppearance {
        switch self {
        case .white, .paper, .sepia, .rose, .sage, .sky: .light
        case .graphite, .ink, .black, .indigo, .forest: .dark
        }
    }

    public var palette: ThemePalette {
        switch self {
        case .white: Self.palette(0xFFFFFF, 0xF4F3F1, 0x66625C, 0x0B0A09)
        case .paper: Self.palette(0xFDF7ED, 0xFFFFFF, 0x6B655C, 0x0B0A09)
        case .sepia: Self.palette(0xF3E7D0, 0xFBF3E3, 0x6A5D49, 0x2B1F12)
        case .rose: Self.palette(0xF8E6E4, 0xFDF3F1, 0x73595A, 0x3F1A20)
        case .sage: Self.palette(0xE4ECDC, 0xF2F6EC, 0x586453, 0x1C2E1F)
        case .sky: Self.palette(0xE0E9F2, 0xF0F5FA, 0x55616F, 0x14243A)
        case .graphite: Self.palette(0x2A2927, 0x383634, 0xB5AFA6, 0xFDF7ED)
        case .ink: Self.palette(0x0B0A09, 0x1C1A17, 0xA39D94, 0xFDF7ED)
        case .black: Self.palette(0x000000, 0x161514, 0xA39D94, 0xFDF7ED)
        case .indigo: Self.palette(0x101828, 0x1C2639, 0xA3ABBA, 0xFDF7ED)
        case .forest: Self.palette(0x10201A, 0x1B2E26, 0xA2AEA6, 0xFDF7ED)
        }
    }

    private static func palette(_ background: UInt32, _ raised: UInt32, _ secondary: UInt32, _ ink: UInt32) -> ThemePalette {
        ThemePalette(
            background: SRGBColor(hex: background), raisedBackground: SRGBColor(hex: raised),
            secondaryText: SRGBColor(hex: secondary), ink: SRGBColor(hex: ink))
    }
}

/// The contrast every theme keeps (design, "Colors"), held by a test over every theme so one added
/// later cannot slip under.
public enum ThemeContrastRule {
    /// Secondary text on the background and on raised rows: WCAG AA for text of any size.
    public static let secondaryText = 4.5
    /// The ink on the background: the wordmark, tinted controls, and the background-coloured label
    /// of a button filled with ink.
    public static let ink = 11.0
    /// The system's primary text, black on light or white on dark, on the background: WCAG AAA.
    public static let label = 7.0
    /// A sentence in red on the background and on raised rows and cards: WCAG AA.
    public static let warningText = 4.5
}
