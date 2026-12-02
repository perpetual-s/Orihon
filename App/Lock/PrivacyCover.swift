import SwiftUI
import UIKit

/// Covers each scene with the app name whenever it is not active, always, so the app-switcher
/// snapshot (taken after the scene leaves the foreground) never shows a page, a cover or a
/// title.
///
/// It is a window of its own above alert level because sheets, alerts and the full-screen
/// reader are presented above anything inside the app's main view. It is shown when the scene
/// is about to deactivate, the earliest notice, and again when it enters the background, before
/// the snapshot. It is hidden once the scene is active again.
///
/// One exception: Orihon's own Face ID or Touch ID prompt also makes the scene inactive, and
/// covering the passcode card for as long as the prompt is up would blank the screen behind it.
/// While that prompt is up the vault is locked, so the screen holds nothing locked, and the cover
/// waits. If the prompt unlocks the vault and the scene is still not active a second later, it
/// goes up then.
@MainActor
final class PrivacyCover: NSObject {
    static let shared = PrivacyCover()

    private var windows: [ObjectIdentifier: UIWindow] = [:]
    private var isInstalled = false
    private var isSystemPromptUp = false

    func install() {
        guard !isInstalled else { return }
        isInstalled = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(sceneWillDeactivate(_:)), name: UIScene.willDeactivateNotification, object: nil)
        center.addObserver(self, selector: #selector(sceneDidEnterBackground(_:)), name: UIScene.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(sceneDidActivate(_:)), name: UIScene.didActivateNotification, object: nil)
        center.addObserver(self, selector: #selector(sceneDidDisconnect(_:)), name: UIScene.didDisconnectNotification, object: nil)
    }

    /// Call just before asking for a face or finger while the vault is locked.
    func systemPromptWillAppear() {
        isSystemPromptUp = true
    }

    /// Call when that request returns. `unlockedVault` says whether it unlocked the vault.
    ///
    /// The answer arrives a moment before the scene is active again (about 30 ms in the
    /// simulator), so covering then would flash the cover on every unlock. A scene that is
    /// still not active a second later stopped being active for another reason while locked
    /// content is about to show, and gets the cover it skipped.
    func systemPromptDidEnd(unlockedVault: Bool) {
        isSystemPromptUp = false
        guard unlockedVault else { return }
        Task {
            try? await Task.sleep(for: .seconds(1))
            for case let scene as UIWindowScene in UIApplication.shared.connectedScenes
            where scene.activationState != .foregroundActive {
                cover(scene)
            }
        }
    }

    @objc private func sceneWillDeactivate(_ notification: Notification) {
        guard !isSystemPromptUp, let scene = notification.object as? UIWindowScene else { return }
        cover(scene)
    }

    /// Whatever the prompt state: the app-switcher snapshot is taken after this.
    @objc private func sceneDidEnterBackground(_ notification: Notification) {
        guard let scene = notification.object as? UIWindowScene else { return }
        cover(scene)
    }

    private func cover(_ scene: UIWindowScene) {
        let key = ObjectIdentifier(scene)
        let window = windows[key] ?? makeWindow(for: scene)
        windows[key] = window
        window.isHidden = false
    }

    @objc private func sceneDidActivate(_ notification: Notification) {
        guard let scene = notification.object as? UIWindowScene else { return }
        windows[ObjectIdentifier(scene)]?.isHidden = true
    }

    @objc private func sceneDidDisconnect(_ notification: Notification) {
        guard let scene = notification.object as? UIWindowScene else { return }
        windows[ObjectIdentifier(scene)] = nil
    }

    private func makeWindow(for scene: UIWindowScene) -> UIWindow {
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.rootViewController = UIHostingController(rootView: PrivacyCoverView(themeSettings: .shared))
        // In the theme's appearance, like the app's own window.
        ThemeSettings.shared.adopt(window)
        return window
    }
}

/// Static brand artwork only: the wordmark in the theme's ink on its background (paper, or ink in
/// dark appearance, under Automatic). Nothing on it depends on what the app was showing.
private struct PrivacyCoverView: View {
    let themeSettings: ThemeSettings

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.appBackground)
                .ignoresSafeArea()
            Wordmark()
                .frame(width: 168)
        }
        // The window was handed to the settings when it was made, so only the colours are set.
        .environment(\.appTheme, themeSettings.theme)
    }
}
