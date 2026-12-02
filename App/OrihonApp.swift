import SwiftUI

@main
struct OrihonApp: App {
    @State private var appModel = AppModel()
    private let themeSettings = ThemeSettings.shared

    init() {
        PrivacyCover.shared.install()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(appModel)
                .environment(themeSettings)
                // Outside everything RootView presents, so the reader, sheets and cards follow.
                .themed(themeSettings)
        }
    }
}
