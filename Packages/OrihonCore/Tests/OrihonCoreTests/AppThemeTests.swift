import Foundation
import Testing
@testable import OrihonCore

@Suite("Colour themes: contrast")
struct AppThemeContrastTests {
    @Test("Contrast follows WCAG 2: black on white is 21:1, a colour on itself 1:1, in either order")
    func contrastRatio() {
        #expect(abs(SRGBColor.black.contrastRatio(with: .white) - 21) < 0.0001)
        #expect(abs(SRGBColor.white.contrastRatio(with: .black) - 21) < 0.0001)
        let paper = SRGBColor(hex: 0xFDF7ED)
        #expect(abs(paper.contrastRatio(with: paper) - 1) < 0.0001)
        // Worked by hand from the WCAG formulas: #777777 has a luminance of 0.1845, 4.48:1 on white.
        let grey = SRGBColor(hex: 0x777777)
        #expect(abs(grey.relativeLuminance - 0.1845) < 0.0001)
        #expect(abs(grey.contrastRatio(with: .white) - 4.48) < 0.01)
    }

    @Test("Secondary text is at least 4.5:1 on a theme's background and on its raised rows", arguments: AppTheme.allCases)
    func secondaryText(theme: AppTheme) {
        let palette = theme.palette
        #expect(palette.secondaryText.contrastRatio(with: palette.background) >= ThemeContrastRule.secondaryText)
        #expect(palette.secondaryText.contrastRatio(with: palette.raisedBackground) >= ThemeContrastRule.secondaryText)
    }

    @Test("Ink is at least 11:1 on a theme's background", arguments: AppTheme.allCases)
    func ink(theme: AppTheme) {
        #expect(theme.palette.ink.contrastRatio(with: theme.palette.background) >= ThemeContrastRule.ink)
    }

    @Test("The system's text for a theme's appearance is at least 7:1 on its background", arguments: AppTheme.allCases)
    func label(theme: AppTheme) {
        #expect(theme.appearance.labelColor.contrastRatio(with: theme.palette.background) >= ThemeContrastRule.label)
    }

    @Test("A red sentence is at least 4.5:1 on a theme's background and on its raised rows and cards", arguments: AppTheme.allCases)
    func warningText(theme: AppTheme) {
        let red = theme.appearance.warningText
        #expect(red.contrastRatio(with: theme.palette.background) >= ThemeContrastRule.warningText)
        #expect(red.contrastRatio(with: theme.palette.raisedBackground) >= ThemeContrastRule.warningText)
    }

    @Test("A theme's raised rows are told apart from its background", arguments: AppTheme.allCases)
    func raisedIsDistinct(theme: AppTheme) {
        #expect(theme.palette.raisedBackground != theme.palette.background)
    }

    @Test("A light theme's background is lighter than its ink, a dark theme's darker", arguments: AppTheme.allCases)
    func appearanceMatchesBackground(theme: AppTheme) {
        let background = theme.palette.background.relativeLuminance
        let ink = theme.palette.ink.relativeLuminance
        #expect(theme.appearance == .light ? background > ink : background < ink)
    }

    @Test("The rule is the design's")
    func ruleValues() {
        #expect(ThemeContrastRule.secondaryText == 4.5)
        #expect(ThemeContrastRule.ink == 11)
        #expect(ThemeContrastRule.label == 7)
    }
}

@Suite("Colour themes: identity")
struct AppThemeIdentityTests {
    /// What each theme is stored as. These strings are in owners' UserDefaults once shipped: a
    /// theme may be added, but none of these may change.
    private static let storedIdentifiers: [AppTheme: String] = [
        .white: "white", .paper: "paper", .sepia: "sepia", .rose: "rose", .sage: "sage", .sky: "sky",
        .graphite: "graphite", .ink: "ink", .black: "black", .indigo: "indigo", .forest: "forest",
    ]

    @Test("Every theme keeps the identifier it is stored under")
    func identifiersAreStable() {
        #expect(Set(AppTheme.allCases) == Set(Self.storedIdentifiers.keys))
        for theme in AppTheme.allCases {
            #expect(theme.storedIdentifier == Self.storedIdentifiers[theme])
            #expect(AppTheme(storedIdentifier: theme.storedIdentifier) == theme)
        }
    }

    @Test("Identifiers are unique")
    func identifiersAreUnique() {
        let identifiers = AppTheme.allCases.map(\.storedIdentifier)
        #expect(Set(identifiers).count == identifiers.count)
    }

    @Test("Nothing stored, or a theme this build does not offer, is Automatic")
    func unknownIsAutomatic() {
        #expect(AppTheme(storedIdentifier: nil) == nil)
        #expect(AppTheme(storedIdentifier: "") == nil)
        #expect(AppTheme(storedIdentifier: "automatic") == nil)
        #expect(AppTheme(storedIdentifier: "Paper") == nil)
        #expect(AppTheme(storedIdentifier: "lavender") == nil)
    }

    @Test("Settings shows the design's eleven themes in the design's order")
    func order() {
        #expect(AppTheme.allCases == [.white, .paper, .sepia, .rose, .sage, .sky, .graphite, .ink, .black, .indigo, .forest])
    }

    @Test("Six light themes and five dark ones")
    func appearances() {
        #expect(AppTheme.allCases.filter { $0.appearance == .light } == [.white, .paper, .sepia, .rose, .sage, .sky])
        #expect(AppTheme.allCases.filter { $0.appearance == .dark } == [.graphite, .ink, .black, .indigo, .forest])
    }

    @Test("Automatic is Paper in light appearance and Ink in dark")
    func automatic() {
        #expect(AppTheme.automatic(in: .light) == .paper)
        #expect(AppTheme.automatic(in: .dark) == .ink)
    }

    @Test("Colours are written as #RRGGBB")
    func hexDescription() {
        #expect(SRGBColor(hex: 0x0B0A09).description == "#0B0A09")
        #expect(SRGBColor(hex: 0xFDF7ED).description == "#FDF7ED")
        #expect(SRGBColor(red: 1, green: 0xA0, blue: 0xFF).description == "#01A0FF")
    }
}

@Suite("Colour themes: the asset catalog")
struct AppThemeAssetCatalogTests {
    /// Automatic draws with the asset catalog's colours (and the launch screen is AppBackground), so
    /// Paper and Ink must be the catalog's light and dark values or choosing one would not look
    /// like Automatic.
    @Test("Paper is the asset catalog's light appearance and Ink its dark one")
    func paperAndInkAreTheCatalog() throws {
        let sets: [(name: String, colour: KeyPath<ThemePalette, SRGBColor>)] = [
            ("AppBackground", \.background),
            ("RaisedBackground", \.raisedBackground),
            ("SecondaryText", \.secondaryText),
            ("AccentColor", \.ink),
        ]
        for set in sets {
            let colours = try Self.colourSet(named: set.name)
            #expect(colours.light == AppTheme.paper.palette[keyPath: set.colour], "\(set.name), light")
            #expect(colours.dark == AppTheme.ink.palette[keyPath: set.colour], "\(set.name), dark")
        }
        // The red of a sentence is the appearance's, not a theme's own, and Automatic takes it
        // from the catalog like the rest.
        let warning = try Self.colourSet(named: "WarningText")
        #expect(warning.light == ThemeAppearance.light.warningText)
        #expect(warning.dark == ThemeAppearance.dark.warningText)
    }

    /// The asset catalog of the app, read from the repository this file is in.
    private static let catalog = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // OrihonCoreTests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // OrihonCore
        .deletingLastPathComponent()  // Packages
        .deletingLastPathComponent()
        .appendingPathComponent("App/Assets.xcassets", isDirectory: true)

    private struct ColourSet: Decodable {
        struct Entry: Decodable {
            struct Appearance: Decodable {
                let appearance: String
                let value: String
            }
            struct Colour: Decodable {
                let colorSpace: String
                let components: [String: String]

                enum CodingKeys: String, CodingKey {
                    case colorSpace = "color-space"
                    case components
                }
            }
            let appearances: [Appearance]?
            let color: Colour
        }
        let colors: [Entry]
    }

    private enum CatalogError: Error {
        case unexpected(String)
    }

    /// The colour set's sRGB values for any appearance and for dark appearance. Each must be the
    /// only one of its kind, so a high-contrast variant added later is noticed here.
    private static func colourSet(named name: String) throws -> (light: SRGBColor, dark: SRGBColor) {
        let url = catalog.appendingPathComponent("\(name).colorset/Contents.json")
        let set = try JSONDecoder().decode(ColourSet.self, from: Data(contentsOf: url))
        guard set.colors.count == 2 else { throw CatalogError.unexpected("\(name) has \(set.colors.count) colours") }
        var light: SRGBColor?
        var dark: SRGBColor?
        for entry in set.colors {
            guard entry.color.colorSpace == "srgb" else { throw CatalogError.unexpected("\(name) is not sRGB") }
            let colour = try SRGBColor(
                red: channel(entry.color.components["red"]), green: channel(entry.color.components["green"]),
                blue: channel(entry.color.components["blue"]))
            switch entry.appearances.map({ $0.map { "\($0.appearance)=\($0.value)" } }) {
            case nil: light = colour
            case ["luminosity=dark"]: dark = colour
            default: throw CatalogError.unexpected("\(name) has an appearance this test does not know")
            }
        }
        guard let light, let dark else { throw CatalogError.unexpected("\(name) lacks a light or a dark colour") }
        return (light, dark)
    }

    /// A component as Xcode writes it: `0xFD`, `253`, or `0.992` for a share of 1.
    private static func channel(_ text: String?) throws -> UInt8 {
        guard let text else { throw CatalogError.unexpected("missing component") }
        if text.hasPrefix("0x"), let value = UInt8(text.dropFirst(2), radix: 16) { return value }
        if let value = UInt8(text) { return value }
        if let share = Double(text), (0...1).contains(share) { return UInt8((share * 255).rounded()) }
        throw CatalogError.unexpected("component \(text)")
    }
}
