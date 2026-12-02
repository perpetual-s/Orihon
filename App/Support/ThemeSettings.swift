import OrihonCore
import SwiftUI
import UIKit

/// The colour theme the owner chose in Settings, or none, which is Automatic (docs/design.md,
/// "Colors"). The one place that knows it: views read it through the environment (`themed()`),
/// and it forces the theme's appearance and tint on the app's windows itself, so sheets, menus,
/// alerts, the keyboard and the pickers the app presents follow it too.
///
/// The choice is an app preference in UserDefaults, under a global `display.` key; it says
/// nothing about any book. A stored theme this build does not offer reads as Automatic.
@MainActor
@Observable
final class ThemeSettings {
    static let shared = ThemeSettings()

    /// `nil` for Automatic.
    private(set) var theme: AppTheme?

    @ObservationIgnored private let defaults: UserDefaults
    /// Every window drawn in the theme: each scene's own, and the privacy cover's.
    @ObservationIgnored private let windows = NSHashTable<UIWindow>.weakObjects()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        theme = AppTheme(storedIdentifier: defaults.string(forKey: DisplayPreferenceKey.theme))
    }

    /// Makes `theme` the app's, `nil` for Automatic, on every screen at once and from the next
    /// launch on.
    func choose(_ theme: AppTheme?) {
        // Stored even when nothing changes on screen: a name this build does not know reads as
        // Automatic, and choosing Automatic must then replace it, or a later build that knows
        // the name would bring that theme back over the owner's choice.
        if let theme {
            defaults.set(theme.storedIdentifier, forKey: DisplayPreferenceKey.theme)
        } else {
            defaults.removeObject(forKey: DisplayPreferenceKey.theme)
        }
        guard theme != self.theme else { return }
        // The windows' appearance changes in the same turn as the colours the views read, so
        // no frame shows the new colours with the old appearance's text.
        self.theme = theme
        for window in windows.allObjects {
            apply(to: window)
        }
    }

    /// Draws `window`, and everything presented in it, in the theme from now on.
    func adopt(_ window: UIWindow) {
        guard !windows.contains(window) else { return }
        windows.add(window)
        // Under Automatic a window is left exactly as the system made it.
        if theme != nil { apply(to: window) }
    }

    /// The tint for SwiftUI: the theme's ink, or `nil` for the app's accent colour, which is
    /// Automatic's ink.
    var tint: Color? {
        theme.map { Color($0.palette.ink) }
    }

    private func apply(to window: UIWindow) {
        window.overrideUserInterfaceStyle = theme?.appearance.userInterfaceStyle ?? .unspecified
        // UIKit's own controls and the system's presentations take the window's tint; `nil`
        // gives back the app's accent colour.
        window.tintColor = theme.map { UIColor($0.palette.ink) }
    }
}

private extension ThemeAppearance {
    var userInterfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .light: .light
        case .dark: .dark
        }
    }
}

extension View {
    /// Draws this window's views in the chosen theme: its colours, its tint, and through the
    /// window its appearance. Applied once at the top of each window.
    func themed(_ settings: ThemeSettings) -> some View {
        modifier(Themed(settings: settings))
    }
}

private struct Themed: ViewModifier {
    let settings: ThemeSettings

    func body(content: Content) -> some View {
        // Read here, in a view's body, so a new choice redraws everything below at once.
        content
            .environment(\.appTheme, settings.theme)
            .tint(settings.tint)
            .background(WindowThemeAdopter(settings: settings))
    }
}

/// Hands the window it lands in to `ThemeSettings`.
private struct WindowThemeAdopter: UIViewRepresentable {
    let settings: ThemeSettings

    func makeUIView(context: Context) -> AdopterView {
        AdopterView(settings: settings)
    }

    func updateUIView(_ view: AdopterView, context: Context) {}

    final class AdopterView: UIView {
        private let settings: ThemeSettings

        init(settings: ThemeSettings) {
            self.settings = settings
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) is not supported")
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let window { settings.adopt(window) }
        }
    }
}
